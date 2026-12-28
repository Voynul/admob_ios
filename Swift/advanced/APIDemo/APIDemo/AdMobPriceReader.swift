import Foundation
import GoogleMobileAds
import ObjectiveC

/// AdMob 加载完成后保存在内部计费监控器中的广告价值。
struct LoadedAdPrice: CustomStringConvertible {
  /// 广告价值。iOS 使用标准货币单位，例如 0.005 表示 0.005 货币单位。
  let value: NSDecimalNumber

  /// ISO 4217 币种代码，例如 USD。
  let currencyCode: String

  /// SDK 返回的价格精度原始值。0 为 unknown，1 为 estimated，2 为
  /// publisherProvided，3 为 precise。
  let precision: Int

  /// 读取到价格对象的内部定位信息，只用于日志和排障。
  let reflectedPath: String

  var description: String {
    "\(value) \(currencyCode), precision=\(precision)"
  }
}

/// 读取失败时保留明确原因，调用方可以按非致命错误处理。
enum AdMobPriceReadError: Error, LocalizedError {
  case priceNotFound
  case missingPaidEventMonitor
  case missingEstimatedValue
  case unexpectedAdValueType

  var errorDescription: String? {
    switch self {
    case .priceNotFound:
      return "未找到 AdMob 计费监控器，请传入广告加载成功回调中的实际广告实例，不要传入 ResponseInfo 或广告位 ID"
    case .missingPaidEventMonitor:
      return "广告对象的 _monitors 中未找到 GADPaidEventMonitor"
    case .missingEstimatedValue:
      return "GADPaidEventMonitor 中未找到 _estimatedValue"
    case .unexpectedAdValueType:
      return "_estimatedValue 不是公开的 AdValue 类型"
    }
  }
}

/**
 统一读取任意 AdMob 已加载广告实例的填充价格。

 唯一对外入口：

    AdMobPriceReader.read(from: ad)

 `AnyObject` 是 Swift 的通用对象引用，作用类似 Java 的 `Object`，因此
 BannerView、InterstitialAd、NativeAd 以及 Preloader 返回的广告对象都可以
 直接传入，不需要为每种广告类型提供不同接口。

 读取只发生在广告加载完成之后、展示之前。找到 `GADPaidEventMonitor` 后，
 金额、币种和精度通过 Google Mobile Ads 的公开 `AdValue` 属性读取。
 这里只读取已加载对象，不修改广告或计费数据。
 */
enum AdMobPriceReader {
  /// 唯一的对外统一入口。
  static func read(from ad: AnyObject) -> Result<LoadedAdPrice, AdMobPriceReadError> {
    if let result = findPrice(in: ad, path: "", depth: 0, visited: []) {
      return result
    }
    return .failure(.priceNotFound)
  }

  /// 已验证的广告对象到计费监控器之间的桥接字段。
  /// 只沿这些字段查找，避免遍历 UIView 或整个对象图。
  private static let bridgeIvarNames = [
    "_bannerAd",
    "_fullScreenAd",
    "_fullScreenAdContent",
    "_internalNativeAd",
    "_nativeAd",
  ]

  /// 防御性深度限制。当前 13.11.0 的路径不超过 4 层。
  private static let maxSearchDepth = 8
}

private extension AdMobPriceReader {
  /**
   从广告实例中查找 GADPaidEventMonitor。

   已知路径会在内部自动适配：

   - Banner、Collapsible、Swipeable、PiP：`_bannerAd._monitors`
   - Interstitial、Rewarded、AppOpen、RewardedInterstitial：
     `_fullScreenAd._fullScreenAdContent._monitors`
   - Native：`_internalNativeAd._monitors`
   - Squeezeback：`_nativeAd._internalNativeAd._monitors`
   */
  static func findPrice(
    in object: AnyObject,
    path: String,
    depth: Int,
    visited: Set<ObjectIdentifier>
  ) -> Result<LoadedAdPrice, AdMobPriceReadError>? {
    var visited = visited
    let objectID = ObjectIdentifier(object)
    guard visited.insert(objectID).inserted else { return nil }

    if let monitors = objectIvar(named: "_monitors", on: object) as? NSArray {
      for index in 0..<monitors.count {
        guard
          let monitor = monitors.object(at: index) as? NSObject,
          runtimeClassName(of: monitor) == "GADPaidEventMonitor"
        else {
          continue
        }

        let monitorsPath = path.isEmpty ? "_monitors" : "\(path)._monitors"
        let monitorPath = "\(monitorsPath)[\(index)]"
        guard
          let estimatedValue = objectIvar(
            named: "_estimatedValue", on: monitor)
        else {
          return .failure(.missingEstimatedValue)
        }
        guard let adValue = estimatedValue as? AdValue else {
          return .failure(.unexpectedAdValueType)
        }

        return .success(
          LoadedAdPrice(
            value: adValue.value,
            currencyCode: adValue.currencyCode,
            precision: adValue.precision.rawValue,
            reflectedPath: "\(monitorPath)._estimatedValue"
          ))
      }

      return .failure(.missingPaidEventMonitor)
    }

    guard depth < maxSearchDepth else { return nil }

    for name in bridgeIvarNames {
      guard let child = objectIvar(named: name, on: object) else { continue }
      let childPath = path.isEmpty ? name : "\(path).\(name)"
      if let result = findPrice(
        in: child,
        path: childPath,
        depth: depth + 1,
        visited: visited)
      {
        return result
      }
    }

    return nil
  }

  /**
   沿 Objective-C 类继承链查找对象型 ivar，并通过 object_getIvar 读取当前值。

   该辅助函数不调用属性 getter，只读取已存在的实例变量，避免触发额外的惰性
   初始化或其他副作用。
   */
  static func objectIvar(named name: String, on object: AnyObject) -> AnyObject? {
    var currentClass: AnyClass? = object_getClass(object)

    while let cls = currentClass, cls != NSObject.self {
      var count: UInt32 = 0
      guard let ivars = class_copyIvarList(cls, &count) else {
        currentClass = class_getSuperclass(cls)
        continue
      }
      defer { free(ivars) }

      for index in 0..<Int(count) {
        let ivar = ivars[index]
        guard
          let namePointer = ivar_getName(ivar),
          String(cString: namePointer) == name
        else {
          continue
        }

        // '@' 表示 Objective-C 对象类型，其他标量类型不能传给 object_getIvar。
        guard
          let encoding = ivar_getTypeEncoding(ivar),
          encoding.pointee == 64
        else {
          return nil
        }
        return object_getIvar(object, ivar) as AnyObject?
      }

      currentClass = class_getSuperclass(cls)
    }

    return nil
  }

  /// 返回对象真实的 Objective-C 运行时类名，避免 Swift 类型名与内部类名不同。
  static func runtimeClassName(of object: AnyObject) -> String? {
    guard let cls = object_getClass(object) else { return nil }
    return String(cString: class_getName(cls))
  }
}
