import Foundation
import GoogleMobileAds
import ObjectiveC

/// AdMob 加载完成后保存在内部计费监视器中的广告价值。
struct LoadedAdPrice: CustomStringConvertible {
  /// 广告价值。iOS 使用标准货币单位，例如 0.005 表示 0.005 货币单位。
  let value: NSDecimalNumber

  /// ISO 4217 币种代码，例如 USD。
  let currencyCode: String

  /// SDK 返回的价格精度原始值。0 为 unknown，1 为 estimated，2 为
  /// publisherProvided，3 为 precise。
  let precision: Int

  /// 读取到价格对象的实际反射路径，便于 SDK 升级后排查。
  let reflectedPath: String

  var description: String {
    "\(value) \(currencyCode), precision=\(precision)"
  }
}

/// 读取失败时保留明确原因，调用方可以决定是否降级。
enum AdMobPriceReadError: Error, LocalizedError {
  case missingInternalFullScreenAd
  case missingInternalAdContent
  case missingMonitorCollection
  case missingPaidEventMonitor
  case missingEstimatedValue
  case unexpectedAdValueType

  var errorDescription: String? {
    switch self {
    case .missingInternalFullScreenAd:
      return "未找到 InterstitialAd._fullScreenAd"
    case .missingInternalAdContent:
      return "未找到 GADFullScreenAd._fullScreenAdContent"
    case .missingMonitorCollection:
      return "未找到 GADFullScreenAdContent._monitors"
    case .missingPaidEventMonitor:
      return "未在 _monitors 中找到 GADPaidEventMonitor"
    case .missingEstimatedValue:
      return "未找到 GADPaidEventMonitor._estimatedValue"
    case .unexpectedAdValueType:
      return "_estimatedValue 不是公开的 AdValue 类型"
    }
  }
}

/**
 读取 AdMob 插屏广告加载完成时的内部价格。

 已在 Google Mobile Ads 13.13.0 / iOS 16 真机验证的反射路径：

   ```
   InterstitialAd
   -> _fullScreenAd: GADFullScreenAd
   -> _fullScreenAdContent: GADFullScreenAdContent
   -> _monitors: NSArray
   -> GADPaidEventMonitor
   -> _estimatedValue: GADAdValue
   ```

  找到 `GADAdValue` 后，金额、币种和精度通过 SDK 的公开 `AdValue`
  属性读取。这里只执行读取，不修改广告对象和计费数据。

   调用时机：`InterstitialAd.load` 返回广告对象之后、展示广告之前。
 */
enum AdMobPriceReader {
  /// 读取指定插屏广告的加载时估值。
  static func read(fromInterstitialAd ad: InterstitialAd)
    -> Result<LoadedAdPrice, AdMobPriceReadError>
  {
    guard let fullScreenAd = objectIvar(named: "_fullScreenAd", on: ad as AnyObject) else {
      return .failure(.missingInternalFullScreenAd)
    }

    guard
      let adContent = objectIvar(
        named: "_fullScreenAdContent", on: fullScreenAd)
    else {
      return .failure(.missingInternalAdContent)
    }

    guard
      let monitors = objectIvar(named: "_monitors", on: adContent) as? NSArray
    else {
      return .failure(.missingMonitorCollection)
    }

    for index in 0..<monitors.count {
      guard let monitor = monitors.object(at: index) as? NSObject else { continue }
      guard runtimeClassName(of: monitor) == "GADPaidEventMonitor" else { continue }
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
          reflectedPath:
            "_fullScreenAd._fullScreenAdContent._monitors[\(index)]._estimatedValue"
        ))
    }

    return .failure(.missingPaidEventMonitor)
  }
}

/*
 以下辅助函数使用 Objective-C Runtime 读取加载广告中已存在的内部对象。
 这里不构造、不修改价格，只解除 Swift 类型的访问限制并沿对象层级读取。
 */
private extension AdMobPriceReader {
  /// 沿类继承链查找对象型 ivar，并通过 object_getIvar 读取其当前值。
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

        // 只有 Objective-C 对象类型（类型编码以 @ 开头）才使用 object_getIvar。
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
