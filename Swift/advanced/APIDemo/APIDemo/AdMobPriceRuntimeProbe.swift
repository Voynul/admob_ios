import Foundation
import GoogleMobileAds
import ObjectiveC
import UIKit

/// 对象图扫描到的价格候选。
struct AdMobProbePriceCandidate {
  let path: String
  let object: AnyObject
  let objectAddress: String
  let runtimeClass: String
  let publicAdValue: AdValue?
  let value: String
  let currencyCode: String
  let precision: String
  let ivarDescriptions: [String]

  var lines: [String] {
    var output = [
      "value.candidate path=\(path) class=\(runtimeClass) address=\(objectAddress) "
        + "publicAdValue=\(publicAdValue != nil) value=\(value) "
        + "currency=\(currencyCode) precision=\(precision)"
    ]
    output.append("value.candidate.ivars path=\(path) \(ivarDescriptions.joined(separator: " | "))")
    return output
  }
}

/// 对象图扫描到的计费监控器候选。
struct AdMobProbeMonitorCandidate {
  let path: String
  let objectAddress: String
  let runtimeClass: String
  let ivarDescriptions: [String]
  let estimatedValuePath: String?
  let estimatedValueAddress: String?
  let estimatedValueClass: String?

  var lines: [String] {
    var output = [
      "monitor path=\(path) class=\(runtimeClass) address=\(objectAddress) "
        + "estimatedPath=\(estimatedValuePath ?? "nil") "
        + "estimatedAddress=\(estimatedValueAddress ?? "nil") "
        + "estimatedClass=\(estimatedValueClass ?? "nil")",
      "monitor.ivars path=\(path) \(ivarDescriptions.joined(separator: " | "))",
    ]
    if let estimatedValuePath {
      output.append(
        "monitor.estimated path=\(estimatedValuePath) "
          + "address=\(estimatedValueAddress ?? "nil") "
          + "class=\(estimatedValueClass ?? "nil")")
    }
    return output
  }
}

struct AdMobProbeScanReport {
  let rootClass: String
  let rootAddress: String
  let rootIvarDescriptions: [String]
  let scannedNodes: Int
  let reachedDepth: Int
  let candidates: [AdMobProbePriceCandidate]
  let monitors: [AdMobProbeMonitorCandidate]

  var lines: [String] {
    var output = [
      "probe.root class=\(rootClass) address=\(rootAddress)",
      "probe.root.ivars \(rootIvarDescriptions.joined(separator: " | "))",
      "probe.scan nodes=\(scannedNodes) maxDepth=\(reachedDepth) "
        + "priceCandidates=\(candidates.count) monitors=\(monitors.count)",
    ]
    for candidate in candidates {
      output.append(contentsOf: candidate.lines)
    }
    for monitor in monitors {
      output.append(contentsOf: monitor.lines)
    }
    if candidates.isEmpty {
      output.append("probe.result no_price_candidate_found")
    }
    return output
  }
}

struct AdMobProbeMutationResult {
  let path: String
  let objectAddress: String
  let requestedValue: String
  let beforeValue: String
  let afterValue: String
  let beforeRawValue: String
  let afterRawValue: String
  let changed: Bool

  var lines: [String] {
    [
      "mutation path=\(path) address=\(objectAddress) requested=\(requestedValue) "
        + "before=\(beforeValue) after=\(afterValue) changed=\(changed)",
      "mutation.raw path=\(path) before=\(beforeRawValue) after=\(afterRawValue)",
    ]
  }
}

enum AdMobPriceRuntimeProbe {
  /// 保活替换后的 NSDecimalNumber，避免底层 ivar 使用非强引用语义时出现悬空指针。
  private static var retainedAdValues: [NSDecimalNumber] = []

  private struct Node {
    let object: AnyObject
    let path: String
    let depth: Int
  }

  private struct IvarValue {
    let name: String
    let value: AnyObject
  }

  static func scan(
    _ root: AnyObject,
    rootLabel: String,
    maxDepth: Int = 10,
    maxNodes: Int = 5000
  ) -> AdMobProbeScanReport {
    var queue: [Node] = [Node(object: root, path: rootLabel, depth: 0)]
    var index = 0
    var visited = Set<ObjectIdentifier>()
    var candidates: [AdMobProbePriceCandidate] = []
    var monitors: [AdMobProbeMonitorCandidate] = []
    var scannedNodes = 0
    var reachedDepth = 0
    let rootIvarDescriptions = describeIvars(of: root)

    while index < queue.count && scannedNodes < maxNodes, let node = queue[safe: index] {
      index += 1
      let object = node.object
      let identifier = ObjectIdentifier(object)
      guard visited.insert(identifier).inserted else { continue }

      scannedNodes += 1
      reachedDepth = max(reachedDepth, node.depth)
      let className = runtimeClassName(of: object)
      let ivarDescriptions = describeIvars(of: object)
      let publicAdValue = object as? AdValue
      let ivarNames = Set(allIvars(of: object).map { $0.name })
      let looksLikeAdValue = ivarNames.contains("_value")
        && ivarNames.contains("_currencyCode")

      if let publicAdValue {
        candidates.append(
          AdMobProbePriceCandidate(
            path: node.path,
            object: object,
            objectAddress: address(of: object),
            runtimeClass: className,
            publicAdValue: publicAdValue,
            value: "\(publicAdValue.value)",
            currencyCode: publicAdValue.currencyCode,
            precision: "\(publicAdValue.precision.rawValue)",
            ivarDescriptions: ivarDescriptions))
        continue
      }

      if looksLikeAdValue {
        candidates.append(
          AdMobProbePriceCandidate(
            path: node.path,
            object: object,
            objectAddress: address(of: object),
            runtimeClass: className,
            publicAdValue: nil,
            value: rawIvarDescription(named: "_value", on: object),
            currencyCode: rawIvarDescription(named: "_currencyCode", on: object),
            precision: rawIvarDescription(named: "_precision", on: object),
            ivarDescriptions: ivarDescriptions))
        continue
      }

      if className.contains("PaidEventMonitor") || className.contains("PaidMonitor") {
        let estimatedValue = objectIvar(named: "_estimatedValue", on: object)
        monitors.append(
          AdMobProbeMonitorCandidate(
            path: node.path,
            objectAddress: address(of: object),
            runtimeClass: className,
            ivarDescriptions: ivarDescriptions,
            estimatedValuePath: estimatedValue == nil ? nil : "\(node.path)._estimatedValue",
            estimatedValueAddress: estimatedValue.map { address(of: $0) },
            estimatedValueClass: estimatedValue.map { runtimeClassName(of: $0) }))
      }

      guard node.depth < maxDepth else { continue }

      if let array = object as? NSArray {
        for elementIndex in 0..<min(array.count, maxNodes) {
          guard let child = array.object(at: elementIndex) as AnyObject? else { continue }
          if shouldSkip(child) { continue }
          queue.append(
            Node(
              object: child,
              path: "\(node.path)[\(elementIndex)]",
              depth: node.depth + 1))
        }
        continue
      }

      if let dictionary = object as? NSDictionary {
        for rawKey in dictionary.allKeys {
          guard let rawValue = dictionary.object(forKey: rawKey),
            let child = rawValue as AnyObject?
          else { continue }
          if shouldSkip(child) { continue }
          let key = String(describing: rawKey).prefix(48)
          queue.append(
            Node(
              object: child,
              path: "\(node.path){\(key)}",
              depth: node.depth + 1))
        }
        continue
      }

      if let set = object as? NSSet {
        var elementIndex = 0
        for rawElement in set.allObjects {
          defer { elementIndex += 1 }
          guard let child = rawElement as AnyObject? else { continue }
          if shouldSkip(child) { continue }
          queue.append(
            Node(
              object: child,
              path: "\(node.path)#\(elementIndex)",
              depth: node.depth + 1))
        }
        continue
      }

      guard shouldTraverse(object, isRoot: node.depth == 0) else { continue }
      for child in objectIvarValues(of: object) {
        if shouldSkipIvarName(child.name) || shouldSkip(child.value) { continue }
        queue.append(
          Node(
            object: child.value,
            path: "\(node.path).\(child.name)",
            depth: node.depth + 1))
      }
    }

    return AdMobProbeScanReport(
      rootClass: runtimeClassName(of: root),
      rootAddress: address(of: root),
      rootIvarDescriptions: rootIvarDescriptions,
      scannedNodes: scannedNodes,
      reachedDepth: reachedDepth,
      candidates: candidates,
      monitors: monitors)
  }

  static func mutateAllAdValues(
    in report: AdMobProbeScanReport,
    to decimalString: String
  ) -> [AdMobProbeMutationResult] {
    let replacement = NSDecimalNumber(string: decimalString)
    var mutations: [AdMobProbeMutationResult] = []
    if !report.candidates.isEmpty {
      retainedAdValues.append(replacement)
    }

    for candidate in report.candidates {
      let object = candidate.object
      guard let valueIvar = ivar(named: "_value", on: object) else { continue }
      let beforePublic = (object as? AdValue)?.value.description
        ?? rawIvarDescription(named: "_value", on: object)
      let beforeRaw = rawIvarDescription(named: "_value", on: object)
      object_setIvarWithStrongDefault(object, valueIvar, replacement)
      let afterPublic = (object as? AdValue)?.value.description
        ?? rawIvarDescription(named: "_value", on: object)
      let afterRaw = rawIvarDescription(named: "_value", on: object)

      mutations.append(
        AdMobProbeMutationResult(
          path: candidate.path,
          objectAddress: candidate.objectAddress,
          requestedValue: decimalString,
          beforeValue: beforePublic,
          afterValue: afterPublic,
          beforeRawValue: beforeRaw,
          afterRawValue: afterRaw,
          changed: beforePublic != afterPublic || beforeRaw != afterRaw))
    }
    return mutations
  }

  static func describeOfficialValue(
    stage: String,
    owner: AnyObject,
    value: AdValue,
    mutatedAddresses: Set<String>
  ) -> [String] {
    let valueObject = value as AnyObject
    let valueAddress = address(of: valueObject)
    return [
      "official.\(stage) ownerClass=\(runtimeClassName(of: owner)) "
        + "ownerAddress=\(address(of: owner)) valueClass=\(runtimeClassName(of: valueObject)) "
        + "valueAddress=\(valueAddress) value=\(value.value) "
        + "currency=\(value.currencyCode) precision=\(value.precision.rawValue) "
        + "sameObject=\(mutatedAddresses.contains(valueAddress))",
      "official.\(stage).raw \(describeIvars(of: valueObject).joined(separator: " | "))",
    ]
  }

  static func address(of object: AnyObject) -> String {
    String(describing: Unmanaged.passUnretained(object).toOpaque())
  }

  static func runtimeClassName(of object: AnyObject) -> String {
    guard let cls = object_getClass(object) else {
      return String(describing: type(of: object))
    }
    return String(cString: class_getName(cls))
  }

  private static func shouldSkipIvarName(_ name: String) -> Bool {
    let lower = name.lowercased()
    return lower.contains("delegate")
      || lower.contains("viewcontroller")
      || lower.contains("application")
      || lower.contains("window")
      || lower == "view"
  }

  private static func shouldSkip(_ object: AnyObject) -> Bool {
    object is NSString
      || object is NSNumber
      || object is NSDecimalNumber
      || object is NSData
      || object is NSDate
      || object is NSURL
      || object is NSError
      || object is UIResponder
      || object is UIView
      || object is UIScreen
      || object is Bundle
      || object is NotificationCenter
      || object is NSLock
  }

  private static func shouldTraverse(_ object: AnyObject, isRoot: Bool) -> Bool {
    if object is NSString || object is NSNumber || object is NSDecimalNumber
      || object is NSData || object is NSDate || object is NSURL || object is NSError
      || object is Bundle || object is NotificationCenter || object is NSLock
    {
      return false
    }
    // GADBannerView 继承 UIView。作为根对象时必须允许展开其 GADBannerView ivar；
    // 其子视图仍在 shouldSkip 中被排除，避免遍历整棵 UIKit 视图树。
    if object is UIView {
      return isRoot && runtimeClassName(of: object) == "GADBannerView"
    }
    if object is UIResponder || object is UIViewController || object is UIApplication
      || object is UIWindow || object is UIScreen {
      return false
    }
    let className = runtimeClassName(of: object)
    if className.contains("AdMobPriceProbe")
      || className.contains("AdMobPriceRuntimeProbe")
    {
      return false
    }
    if className.hasPrefix("UI") || className.hasPrefix("CA")
      || className.hasPrefix("OS_") || className.hasPrefix("_NS")
      || className.hasPrefix("NS") || className.hasPrefix("__NS")
    {
      return false
    }
    return true
  }

  private static func objectIvarValues(of object: AnyObject) -> [IvarValue] {
    var values: [IvarValue] = []
    var currentClass = object_getClass(object)
    while let cls = currentClass, cls != NSObject.self {
      var count: UInt32 = 0
      guard let ivars = class_copyIvarList(cls, &count) else {
        currentClass = class_getSuperclass(cls)
        continue
      }
      defer { free(ivars) }
      for index in 0..<Int(count) {
        let ivar = ivars[index]
        guard let namePointer = ivar_getName(ivar),
          let encoding = ivar_getTypeEncoding(ivar),
          encoding.pointee == 64
        else { continue }
        let name = String(cString: namePointer)
        if let value = object_getIvar(object, ivar) as AnyObject? {
          values.append(IvarValue(name: name, value: value))
        }
      }
      currentClass = class_getSuperclass(cls)
    }
    return values
  }

  private static func allIvars(of object: AnyObject) -> [(name: String, encoding: String)] {
    var result: [(name: String, encoding: String)] = []
    var currentClass = object_getClass(object)
    while let cls = currentClass, cls != NSObject.self {
      var count: UInt32 = 0
      guard let ivars = class_copyIvarList(cls, &count) else {
        currentClass = class_getSuperclass(cls)
        continue
      }
      defer { free(ivars) }
      for index in 0..<Int(count) {
        let ivar = ivars[index]
        guard let namePointer = ivar_getName(ivar) else { continue }
        let name = String(cString: namePointer)
        let encoding: String
        if let encodingPointer = ivar_getTypeEncoding(ivar) {
          encoding = String(cString: encodingPointer)
        } else {
          encoding = "?"
        }
        result.append((name, encoding))
      }
      currentClass = class_getSuperclass(cls)
    }
    return result
  }

  private static func describeIvars(of object: AnyObject) -> [String] {
    allIvars(of: object).map { ivarInfo in
      guard ivarInfo.encoding.hasPrefix("@"),
        let ivar = ivar(named: ivarInfo.name, on: object),
        let value = object_getIvar(object, ivar) as AnyObject?
      else {
        return "\(ivarInfo.name):\(ivarInfo.encoding)"
      }
      return "\(ivarInfo.name):\(ivarInfo.encoding)=\(runtimeClassName(of: value))@\(address(of: value))"
    }
  }

  private static func rawIvarDescription(named name: String, on object: AnyObject) -> String {
    guard let ivar = ivar(named: name, on: object) else { return "nil" }
    let encoding: String
    if let encodingPointer = ivar_getTypeEncoding(ivar) {
      encoding = String(cString: encodingPointer)
    } else {
      encoding = "?"
    }
    guard encoding.hasPrefix("@"), let value = object_getIvar(object, ivar) as AnyObject? else {
      return "nonObject(\(encoding))"
    }
    return "\(runtimeClassName(of: value))@\(address(of: value))=\(value)"
  }

  private static func ivar(named name: String, on object: AnyObject) -> Ivar? {
    var currentClass = object_getClass(object)
    while let cls = currentClass, cls != NSObject.self {
      var count: UInt32 = 0
      guard let ivars = class_copyIvarList(cls, &count) else {
        currentClass = class_getSuperclass(cls)
        continue
      }
      defer { free(ivars) }
      for index in 0..<Int(count) {
        let ivar = ivars[index]
        guard let namePointer = ivar_getName(ivar),
          String(cString: namePointer) == name
        else { continue }
        return ivar
      }
      currentClass = class_getSuperclass(cls)
    }
    return nil
  }

  private static func objectIvar(named name: String, on object: AnyObject) -> AnyObject? {
    guard let ivar = ivar(named: name, on: object) else { return nil }
    return object_getIvar(object, ivar) as AnyObject?
  }
}

private extension Array {
  subscript(safe index: Index) -> Element? {
    indices.contains(index) ? self[index] : nil
  }
}
