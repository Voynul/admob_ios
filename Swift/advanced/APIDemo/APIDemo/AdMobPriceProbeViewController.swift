import GoogleMobileAds
import ObjectiveC
import UIKit

/// Runtime-only proof of concept for reading AdMob's load-time internal ad value.
final class AdMobPriceProbeViewController: UIViewController {
  private let interstitialAdUnitID = "ca-app-pub-3940256099942544/4411468910"
  private let rewardedAdUnitID = "ca-app-pub-3940256099942544/1712485313"

  private let outputTextView = UITextView()
  private let interstitialButton = UIButton(type: .system)
  private let rewardedButton = UIButton(type: .system)
  private let presentButton = UIButton(type: .system)

  private var loadedInterstitialAd: InterstitialAd?
  private var loadedRewardedAd: RewardedAd?
  private var loadedAdKind: String?

  override func viewDidLoad() {
    super.viewDidLoad()
    title = "Price Reflection Probe"
    view.backgroundColor = .systemBackground
    configureViews()
  }

  private func configureViews() {
    interstitialButton.setTitle("Load Interstitial + Probe", for: .normal)
    interstitialButton.addTarget(self, action: #selector(loadInterstitial), for: .touchUpInside)

    rewardedButton.setTitle("Load Rewarded + Probe", for: .normal)
    rewardedButton.addTarget(self, action: #selector(loadRewarded), for: .touchUpInside)

    presentButton.setTitle("Present Loaded Ad", for: .normal)
    presentButton.addTarget(self, action: #selector(presentLoadedAd), for: .touchUpInside)
    presentButton.isEnabled = false

    let buttonStack = UIStackView(arrangedSubviews: [
      interstitialButton, rewardedButton, presentButton,
    ])
    buttonStack.axis = .vertical
    buttonStack.spacing = 12
    buttonStack.translatesAutoresizingMaskIntoConstraints = false

    outputTextView.isEditable = false
    outputTextView.font = .monospacedSystemFont(ofSize: 12, weight: .regular)
    outputTextView.textContainerInset = UIEdgeInsets(top: 12, left: 12, bottom: 12, right: 12)
    outputTextView.translatesAutoresizingMaskIntoConstraints = false
    outputTextView.text = "Tap a load button. The probe runs immediately after onAdLoaded returns."

    view.addSubview(buttonStack)
    view.addSubview(outputTextView)

    NSLayoutConstraint.activate([
      buttonStack.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: 16),
      buttonStack.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 20),
      buttonStack.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -20),
      outputTextView.topAnchor.constraint(equalTo: buttonStack.bottomAnchor, constant: 16),
      outputTextView.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 20),
      outputTextView.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -20),
      outputTextView.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor, constant: -16),
    ])
  }

  @objc private func loadInterstitial() {
    appendOutput("\nLoading interstitial...")
    Task { [weak self] in
      do {
        let ad = try await InterstitialAd.load(
          with: interstitialAdUnitID, request: Request())
        await MainActor.run {
          self?.handleLoadedInterstitial(ad)
        }
      } catch {
        await MainActor.run {
          self?.appendOutput("Interstitial load failed: \(error.localizedDescription)")
        }
      }
    }
  }

  @objc private func loadRewarded() {
    appendOutput("\nLoading rewarded ad...")
    Task { [weak self] in
      do {
        let ad = try await RewardedAd.load(
          with: rewardedAdUnitID, request: Request())
        await MainActor.run {
          self?.handleLoadedRewarded(ad)
        }
      } catch {
        await MainActor.run {
          self?.appendOutput("Rewarded load failed: \(error.localizedDescription)")
        }
      }
    }
  }

  private func handleLoadedInterstitial(_ ad: InterstitialAd) {
    loadedInterstitialAd = ad
    loadedRewardedAd = nil
    loadedAdKind = "Interstitial"
    presentButton.isEnabled = true

    ad.paidEventHandler = { [weak self] value in
      self?.logPaidEvent("Interstitial", value: value)
    }

    let result = AdMobPriceReflection.probe(ad, stage: "onAdLoaded")
    appendOutput(result.summary)
  }

  private func handleLoadedRewarded(_ ad: RewardedAd) {
    loadedRewardedAd = ad
    loadedInterstitialAd = nil
    loadedAdKind = "Rewarded"
    presentButton.isEnabled = true

    ad.paidEventHandler = { [weak self] value in
      self?.logPaidEvent("Rewarded", value: value)
    }

    let result = AdMobPriceReflection.probe(ad, stage: "onAdLoaded")
    appendOutput(result.summary)
  }

  @objc private func presentLoadedAd() {
    if let interstitialAd = loadedInterstitialAd {
      interstitialAd.present(from: self)
      return
    }

    if let rewardedAd = loadedRewardedAd {
      rewardedAd.present(from: self) { [weak self] in
        let reward = rewardedAd.adReward
        self?.appendOutput(
          "\nReward received: \(reward.amount) \(reward.type)")
      }
      return
    }

    appendOutput("\nNo loaded ad to present.")
  }

  private func logPaidEvent(_ kind: String, value: AdValue) {
    let message =
      "[onAdPaid][\(kind)] value=\(value.value), currency=\(value.currencyCode), "
      + "precision=\(value.precision.rawValue)"
    NSLog("[AdMobPriceProbe] %@", message)
    appendOutput("\n\(message)")
  }

  private func appendOutput(_ text: String) {
    DispatchQueue.main.async { [weak self] in
      guard let self else { return }
      self.outputTextView.text += text + "\n"
      self.outputTextView.scrollRangeToVisible(
        NSRange(location: self.outputTextView.text.utf16.count, length: 0))
    }
  }
}

/// Reads `GADPaidEventMonitor._estimatedValue` from an already-loaded public ad object.
///
/// The official load callback returns the public ad object. The monitor is retained in an
/// internal Objective-C object graph:
///
///   public ad -> internal ad content -> _monitors -> GADPaidEventMonitor
///             -> _estimatedValue -> GADAdValue
///
/// This is a reverse-engineering probe, not a stable public SDK API.
private enum AdMobPriceReflection {
  private static let maxDepth = 10
  private static let maxNodes = 2_500

  private struct Node {
    let object: AnyObject
    let path: String
    let depth: Int
  }

  private struct MonitorMatch {
    let monitor: NSObject
    let path: String
  }

  struct Result {
    let stage: String
    let rootClass: String
    let monitorPath: String?
    let valuePath: String?
    let value: NSDecimalNumber?
    let currencyCode: String?
    let precision: Int?
    let error: String?

    var summary: String {
      var lines = [
        "[\(stage)] root=\(rootClass)",
        "monitorPath=\(monitorPath ?? "not found")",
      ]
      if let value {
        lines.append("value=\(value), currency=\(currencyCode ?? "nil"), precision=\(precision ?? -1)")
        lines.append("valuePath=\(valuePath ?? "unknown")")
      } else {
        lines.append("internalValue=not found")
        if let error {
          lines.append("error=\(error)")
        }
      }
      return lines.joined(separator: "\n")
    }
  }

  static func probe(_ ad: AnyObject, stage: String) -> Result {
    let rootClass = runtimeClassName(of: ad)
    guard let match = findPaidEventMonitor(startingAt: ad) else {
      let result = Result(
        stage: stage,
        rootClass: rootClass,
        monitorPath: nil,
        valuePath: nil,
        value: nil,
        currencyCode: nil,
        precision: nil,
        error: "GADPaidEventMonitor not reached from the public ad object")
      log(result)
      return result
    }

    let valueObject = objectIvar(named: "_estimatedValue", on: match.monitor)
    guard let valueObject else {
      let result = Result(
        stage: stage,
        rootClass: rootClass,
        monitorPath: match.path,
        valuePath: nil,
        value: nil,
        currencyCode: nil,
        precision: nil,
        error: "GADPaidEventMonitor._estimatedValue is nil")
      log(result)
      return result
    }

    let result = Result(
      stage: stage,
      rootClass: rootClass,
      monitorPath: match.path,
      valuePath: "\(match.path)._estimatedValue:\(runtimeClassName(of: valueObject))",
      value: kvcValue(valueObject, key: "value") as? NSDecimalNumber,
      currencyCode: kvcValue(valueObject, key: "currencyCode") as? String,
      precision: (kvcValue(valueObject, key: "precision") as? NSNumber)?.intValue,
      error: nil)
    log(result)
    return result
  }

  private static func findPaidEventMonitor(startingAt root: AnyObject) -> MonitorMatch? {
    var queue = [Node(object: root, path: "ad", depth: 0)]
    var index = 0
    var visited = Set<ObjectIdentifier>()

    while index < queue.count, visited.count < maxNodes {
      let node = queue[index]
      index += 1
      let identifier = ObjectIdentifier(node.object)
      guard visited.insert(identifier).inserted else { continue }

      let className = runtimeClassName(of: node.object)
      if className == "GADPaidEventMonitor", let monitor = node.object as? NSObject {
        return MonitorMatch(monitor: monitor, path: node.path)
      }
      if node.depth >= maxDepth || shouldSkip(node.object, className: className) {
        continue
      }

      if let array = node.object as? NSArray {
        for (itemIndex, item) in array.enumerated() {
          let object = item as AnyObject
          queue.append(
            Node(
              object: object,
              path: "\(node.path)[\(itemIndex)]",
              depth: node.depth + 1))
        }
        continue
      }

      if let dictionary = node.object as? NSDictionary {
        for (key, value) in dictionary {
          let object = value as AnyObject
          queue.append(
            Node(
              object: object,
              path: "\(node.path)[\(key)]",
              depth: node.depth + 1))
        }
        continue
      }

      for (ivarName, ivar) in objectIvars(of: node.object) {
        guard
          isObjectType(ivar),
          let value = object_getIvar(node.object, ivar) as AnyObject?
        else {
          continue
        }
        queue.append(
          Node(
            object: value,
            path: "\(node.path).\(ivarName)",
            depth: node.depth + 1))
      }
    }

    return nil
  }

  private static func objectIvars(of object: AnyObject) -> [(String, Ivar)] {
    var result: [(String, Ivar)] = []
    var currentClass: AnyClass? = object_getClass(object)

    while let cls = currentClass, cls != NSObject.self {
      var count: UInt32 = 0
      if let list = class_copyIvarList(cls, &count) {
        defer { free(list) }
        for index in 0..<Int(count) {
          let ivar = list[index]
          if let namePointer = ivar_getName(ivar) {
            result.append((String(cString: namePointer), ivar))
          }
        }
      }
      currentClass = class_getSuperclass(cls)
    }
    return result
  }

  private static func objectIvar(named name: String, on object: NSObject) -> AnyObject? {
    for (ivarName, ivar) in objectIvars(of: object) where ivarName == name {
      guard isObjectType(ivar) else { return nil }
      return object_getIvar(object, ivar) as AnyObject?
    }
    return nil
  }

  private static func isObjectType(_ ivar: Ivar) -> Bool {
    guard let encoding = ivar_getTypeEncoding(ivar) else { return false }
    return encoding.pointee == 64
  }

  private static func kvcValue(_ object: AnyObject, key: String) -> Any? {
    guard let object = object as? NSObject else { return nil }
    return object.value(forKey: key)
  }

  private static func runtimeClassName(of object: AnyObject) -> String {
    guard let cls = object_getClass(object) else { return String(describing: type(of: object)) }
    return String(cString: class_getName(cls))
  }

  private static func shouldSkip(_ object: AnyObject, className: String) -> Bool {
    if object is NSString || object is NSNumber || object is NSNull { return true }
    if object is NSDate || object is NSURL || object is NSData { return true }
    if className.hasPrefix("__NSBlock") || className.hasPrefix("NSBlock") { return true }
    if className.hasPrefix("_TtGC") || className.hasPrefix("Swift.") { return true }
    return false
  }

  private static func log(_ result: Result) {
    NSLog("[AdMobPriceProbe] %@", result.summary)
  }
}
