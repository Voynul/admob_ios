import GoogleMobileAds
import GoogleMobileAds_Private
import UIKit

/// 临时综合探针页：覆盖 APIDemo 中的 AdMob 广告格式、预加载器、对象图扫描和改价验证。
final class AdMobPriceProbeViewController: UIViewController {
  private enum ProbeFormat: String {
    case banner
    case collapsibleBanner
    case interstitial
    case rewarded
    case appOpen
    case rewardedInterstitial
    case native
    case swipeableInterstitial
    case pictureInPicture
    case squeezeback
    case preloadInterstitial
    case preloadRewarded
    case preloadAppOpen
    case preloadRewardedInterstitial

    var adUnitID: String {
      switch self {
      case .banner: return "ca-app-pub-3940256099942544/2934735716"
      case .collapsibleBanner: return Constants.collapsibleBannerAdUnitID
      case .interstitial, .preloadInterstitial:
        return "ca-app-pub-3940256099942544/4411468910"
      case .rewarded, .preloadRewarded:
        return "ca-app-pub-3940256099942544/1712485313"
      case .appOpen, .preloadAppOpen:
        return "ca-app-pub-3940256099942544/5575463023"
      case .rewardedInterstitial, .preloadRewardedInterstitial:
        return "ca-app-pub-3940256099942544/6978759866"
      case .native: return "ca-app-pub-3940256099942544/3986624511"
      case .swipeableInterstitial: return Constants.swipeableInterstitialAdUnitID
      case .pictureInPicture: return Constants.pictureInPictureAdUnitID
      case .squeezeback: return Constants.squeezebackAdUnitID
      }
    }

    var preloadID: String {
      switch self {
      case .preloadInterstitial: return "admob_probe_preload_interstitial"
      case .preloadRewarded: return "admob_probe_preload_rewarded"
      case .preloadAppOpen: return "admob_probe_preload_app_open"
      case .preloadRewardedInterstitial:
        return "admob_probe_preload_rewarded_interstitial"
      default: return adUnitID
      }
    }
  }

  private let logger = AdMobPriceProbeLogger.shared
  private let mutationTarget = "0.000666"

  private let scrollView = UIScrollView()
  private let contentStack = UIStackView()
  private let statusLabel = UILabel()
  private let adContainer = UIView()
  private let showButton = UIButton(type: .system)
  private let hideButton = UIButton(type: .system)
  private let mutationSwitch = UISwitch()
  private let outputTextView = UITextView()

  private var loadButtons: [UIButton] = []
  private var activeRequestFormat: ProbeFormat?
  private var loadedFormat: ProbeFormat?
  private var activeMutationRequested = false
  private var mutatedValueAddresses = Set<String>()

  private var loadedShow: (() -> Void)?
  private var loadedHide: (() -> Void)?
  private var loadedOwner: AnyObject?
  private var activeBannerFormat: ProbeFormat?
  private var didHandleBannerLoad = false
  private var bannerView: BannerView?
  private var adLoader: AdLoader?
  private var nativeAd: NativeAd?
  private var nativeAdView: NativeAdView?
  private var swipeableAd: SwipeableInterstitialAd?
  private var pictureInPictureAd: PictureInPictureAd?
  private var squeezebackAd: SqueezebackAd?
  private var swipeableCloseButton: UIButton?

  private var activePreloadFormat: ProbeFormat?
  private var activePreloadID: String?
  private var preloadPollScheduled = false

  override func viewDidLoad() {
    super.viewDidLoad()
    title = "AdMob Price Probe"
    configureUI()
    logger.reset()
    logSessionHeader()
  }

  private func configureUI() {
    view.backgroundColor = .systemBackground

    scrollView.translatesAutoresizingMaskIntoConstraints = false
    view.addSubview(scrollView)

    contentStack.axis = .vertical
    contentStack.spacing = 10
    contentStack.translatesAutoresizingMaskIntoConstraints = false
    scrollView.addSubview(contentStack)

    NSLayoutConstraint.activate([
      scrollView.leadingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.leadingAnchor),
      scrollView.trailingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.trailingAnchor),
      scrollView.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
      scrollView.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor),
      contentStack.leadingAnchor.constraint(equalTo: scrollView.contentLayoutGuide.leadingAnchor, constant: 12),
      contentStack.trailingAnchor.constraint(equalTo: scrollView.contentLayoutGuide.trailingAnchor, constant: -12),
      contentStack.topAnchor.constraint(equalTo: scrollView.contentLayoutGuide.topAnchor, constant: 12),
      contentStack.bottomAnchor.constraint(equalTo: scrollView.contentLayoutGuide.bottomAnchor, constant: -16),
      contentStack.widthAnchor.constraint(equalTo: scrollView.frameLayoutGuide.widthAnchor, constant: -24),
    ])

    let intro = UILabel()
    intro.numberOfLines = 0
    intro.font = .systemFont(ofSize: 13)
    intro.text =
      "临时验证页。日志同时写入 NSLog 和 Documents/admob-probe.log。"
      + " iOS 13.13.0 没有 NativeAdPreloader。"
    contentStack.addArrangedSubview(intro)

    let mutationRow = UIStackView()
    mutationRow.axis = .horizontal
    mutationRow.alignment = .center
    mutationRow.spacing = 8
    let mutationLabel = UILabel()
    mutationLabel.text = "Mutate matched AdValue._value to \(mutationTarget)"
    mutationLabel.font = .systemFont(ofSize: 13, weight: .semibold)
    mutationLabel.numberOfLines = 0
    mutationLabel.setContentHuggingPriority(.defaultLow, for: .horizontal)
    mutationRow.addArrangedSubview(mutationLabel)
    mutationRow.addArrangedSubview(mutationSwitch)
    mutationSwitch.addTarget(self, action: #selector(mutationChanged), for: .valueChanged)
    contentStack.addArrangedSubview(mutationRow)

    statusLabel.numberOfLines = 0
    statusLabel.font = .systemFont(ofSize: 12)
    statusLabel.text = "等待加载广告"
    contentStack.addArrangedSubview(statusLabel)

    adContainer.backgroundColor = .secondarySystemBackground
    adContainer.layer.cornerRadius = 8
    adContainer.clipsToBounds = true
    adContainer.translatesAutoresizingMaskIntoConstraints = false
    adContainer.heightAnchor.constraint(equalToConstant: 230).isActive = true
    contentStack.addArrangedSubview(adContainer)

    configureActionButton(showButton, title: "Show Loaded Ad")
    showButton.addTarget(self, action: #selector(showLoadedAd), for: .touchUpInside)
    configureActionButton(hideButton, title: "Hide / Remove Ad")
    hideButton.addTarget(self, action: #selector(hideLoadedAd), for: .touchUpInside)
    showButton.isEnabled = false
    hideButton.isEnabled = false
    let showRow = UIStackView(arrangedSubviews: [showButton, hideButton])
    showRow.axis = .horizontal
    showRow.distribution = .fillEqually
    showRow.spacing = 8
    contentStack.addArrangedSubview(showRow)

    addSectionTitle("Standard ad formats")
    addButtonRow([
      makeLoadButton("Banner", #selector(loadStandardBanner)),
      makeLoadButton("Interstitial", #selector(loadInterstitial)),
    ])
    addButtonRow([
      makeLoadButton("Rewarded", #selector(loadRewarded)),
      makeLoadButton("App Open", #selector(loadAppOpen)),
    ])
    addButtonRow([
      makeLoadButton("Rewarded Int.", #selector(loadRewardedInterstitial)),
      makeLoadButton("Native", #selector(loadNative)),
    ])
    addButtonRow([
      makeLoadButton("Collapsible", #selector(loadCollapsibleBanner)),
      makeLoadButton("Swipeable", #selector(loadSwipeable)),
    ])
    addButtonRow([
      makeLoadButton("PiP", #selector(loadPictureInPicture)),
      makeLoadButton("Squeezeback", #selector(loadSqueezeback)),
    ])

    addSectionTitle("iOS 13.13.0 preloaders")
    addButtonRow([
      makeLoadButton("Preload Interstitial", #selector(preloadInterstitial)),
      makeLoadButton("Preload Rewarded", #selector(preloadRewarded)),
    ])
    addButtonRow([
      makeLoadButton("Preload App Open", #selector(preloadAppOpen)),
      makeLoadButton("Preload Rewarded Int.", #selector(preloadRewardedInterstitial)),
    ])

    let note = UILabel()
    note.numberOfLines = 0
    note.font = .systemFont(ofSize: 12)
    note.textColor = .secondaryLabel
    note.text =
      "Native preload: unsupported in iOS SDK 13.13.0. "
      + "Native 仅使用 AdLoader 常规加载入口。"
    contentStack.addArrangedSubview(note)

    outputTextView.isEditable = false
    outputTextView.font = .monospacedSystemFont(ofSize: 10, weight: .regular)
    outputTextView.backgroundColor = .secondarySystemBackground
    outputTextView.layer.cornerRadius = 8
    outputTextView.textContainerInset = UIEdgeInsets(top: 8, left: 8, bottom: 8, right: 8)
    outputTextView.translatesAutoresizingMaskIntoConstraints = false
    outputTextView.heightAnchor.constraint(equalToConstant: 340).isActive = true
    outputTextView.text = "Log file:\n\(logger.fileURL.path)\n"
    contentStack.addArrangedSubview(outputTextView)
  }

  private func addSectionTitle(_ title: String) {
    let label = UILabel()
    label.text = title
    label.font = .systemFont(ofSize: 15, weight: .bold)
    contentStack.addArrangedSubview(label)
  }

  private func addButtonRow(_ buttons: [UIButton]) {
    guard buttons.count == 2 else {
      for button in buttons {
        contentStack.addArrangedSubview(button)
      }
      return
    }
    let row = UIStackView(arrangedSubviews: buttons)
    row.axis = .horizontal
    row.distribution = .fillEqually
    row.spacing = 8
    contentStack.addArrangedSubview(row)
  }

  private func makeLoadButton(_ title: String, _ action: Selector) -> UIButton {
    let button = UIButton(type: .system)
    button.setTitle(title, for: .normal)
    button.titleLabel?.font = .systemFont(ofSize: 12, weight: .semibold)
    button.titleLabel?.adjustsFontSizeToFitWidth = true
    button.titleLabel?.minimumScaleFactor = 0.7
    button.setTitleColor(.white, for: .normal)
    button.setTitleColor(.white.withAlphaComponent(0.45), for: .disabled)
    button.backgroundColor = .systemBlue
    button.layer.cornerRadius = 8
    button.heightAnchor.constraint(greaterThanOrEqualToConstant: 38).isActive = true
    button.addTarget(self, action: action, for: .touchUpInside)
    loadButtons.append(button)
    return button
  }

  private func configureActionButton(_ button: UIButton, title: String) {
    button.setTitle(title, for: .normal)
    button.titleLabel?.font = .systemFont(ofSize: 13, weight: .semibold)
    button.setTitleColor(.white, for: .normal)
    button.setTitleColor(.white.withAlphaComponent(0.45), for: .disabled)
    button.backgroundColor = .systemIndigo
    button.layer.cornerRadius = 8
    button.heightAnchor.constraint(greaterThanOrEqualToConstant: 38).isActive = true
  }

  private func logSessionHeader() {
    let info = Bundle.main.infoDictionary
    let shortVersion = info?["CFBundleShortVersionString"] as? String ?? "unknown"
    let build = info?["CFBundleVersion"] as? String ?? "unknown"
    let bundleID = Bundle.main.bundleIdentifier ?? "unknown"
    let os = ProcessInfo.processInfo.operatingSystemVersionString
    let process = ProcessInfo.processInfo
    let device = UIDevice.current
    let sdk = MobileAds.shared.versionNumber

    record(
      "session.start bundleID=\(bundleID) appVersion=\(shortVersion) build=\(build) os=\(os) "
        + "sdk=\(sdk) mutationDefault=\(mutationSwitch.isOn) "
        + "mutationTarget=\(mutationTarget)")
    record(
      "session.device model=\(device.model) systemName=\(device.systemName) "
        + "systemVersion=\(device.systemVersion) deviceName=\(device.name) "
        + "processorCount=\(process.processorCount) physicalMemory=\(process.physicalMemory) "
        + "lowPowerMode=\(process.isLowPowerModeEnabled) thermalState=\(process.thermalState.rawValue)")
    record("session.logFile=\(logger.fileURL.path)")
    record(
      "session.nativePreload.supported=false "
        + "reason=iOS_GoogleMobileAds_13.13.0_has_no_NativeAdPreloader")
    record(
      "session.preloaders=Interstitial,Rewarded,AppOpen,RewardedInterstitial "
        + "formats=Banner,BannerCollapsible,Interstitial,Rewarded,AppOpen,"
        + "RewardedInterstitial,Native,Swipeable,PiP,Squeezeback")
    setStatus("就绪，所有日志写入 admob-probe.log")
  }

  private func record(_ message: String) {
    logger.log(message)
    if Thread.isMainThread {
      appendUILog(message)
    } else {
      DispatchQueue.main.async { [weak self] in
        self?.appendUILog(message)
      }
    }
  }

  private func record(_ lines: [String]) {
    logger.logLines(lines)
    for line in lines {
      if Thread.isMainThread {
        appendUILog(line)
      } else {
        DispatchQueue.main.async { [weak self] in
          self?.appendUILog(line)
        }
      }
    }
  }

  private func appendUILog(_ message: String) {
    let line = message + "\n"
    let existing = outputTextView.text ?? ""
    let combined = existing + line
    if combined.count > 20_000 {
      outputTextView.text = String(combined.suffix(14_000))
    } else {
      outputTextView.text = combined
    }
    outputTextView.scrollRangeToVisible(
      NSRange(location: outputTextView.text.utf16.count, length: 0))
  }

  private func setStatus(_ text: String) {
    if Thread.isMainThread {
      statusLabel.text = text
    } else {
      DispatchQueue.main.async { [weak self] in
        self?.statusLabel.text = text
      }
    }
  }

  private func beginLoad(_ format: ProbeFormat) -> Bool {
    guard activeRequestFormat == nil else {
      record("load.rejected format=\(format.rawValue) reason=request_already_active")
      return false
    }

    resetLoadedAd()
    activeRequestFormat = format
    loadedFormat = nil
    activeMutationRequested = mutationSwitch.isOn
    mutatedValueAddresses.removeAll()
    activePreloadFormat = nil
    activePreloadID = nil
    preloadPollScheduled = false
    setLoadButtonsEnabled(false)
    showButton.isEnabled = false
    hideButton.isEnabled = false
    setStatus("Loading \(format.rawValue)...")
    record(
      "load.start format=\(format.rawValue) adUnit=\(format.adUnitID) "
        + "mutationRequested=\(activeMutationRequested) target=\(mutationTarget)")
    return true
  }

  private func finishLoadFailure(_ format: ProbeFormat, error: Error) {
    record(
      "load.failed format=\(format.rawValue) \(errorSummary(error))")
    stopCurrentPreloadIfNeeded()
    activeRequestFormat = nil
    activeMutationRequested = false
    activePreloadFormat = nil
    activePreloadID = nil
    preloadPollScheduled = false
    setLoadButtonsEnabled(true)
    showButton.isEnabled = false
    setStatus("Load failed: \(format.rawValue)")
  }

  private func stopCurrentPreloadIfNeeded() {
    guard let format = activePreloadFormat, let preloadID = activePreloadID else { return }
    stopPreloader(format, preloadID: preloadID)
    record("preload.stop format=\(format.rawValue) preloadID=\(preloadID)")
  }

  private func stopPreloader(_ format: ProbeFormat, preloadID: String) {
    switch format {
    case .preloadInterstitial:
      InterstitialAdPreloader.shared.stopPreloadingAndRemoveAds(for: preloadID)
    case .preloadRewarded:
      RewardedAdPreloader.shared.stopPreloadingAndRemoveAds(for: preloadID)
    case .preloadAppOpen:
      AppOpenAdPreloader.shared.stopPreloadingAndRemoveAds(for: preloadID)
    case .preloadRewardedInterstitial:
      RewardedInterstitialAdPreloader.shared.stopPreloadingAndRemoveAds(for: preloadID)
    default:
      break
    }
  }

  private func setLoadButtonsEnabled(_ enabled: Bool) {
    if Thread.isMainThread {
      loadButtons.forEach { $0.isEnabled = enabled }
    } else {
      DispatchQueue.main.async { [weak self] in
        self?.loadButtons.forEach { $0.isEnabled = enabled }
      }
    }
  }

  private func resetLoadedAd() {
    loadedHide?()
    loadedShow = nil
    loadedHide = nil
    loadedOwner = nil

    bannerView?.delegate = nil
    bannerView?.removeFromSuperview()
    bannerView = nil
    activeBannerFormat = nil
    didHandleBannerLoad = false

    adLoader?.delegate = nil
    adLoader = nil
    nativeAd?.delegate = nil
    nativeAd = nil
    nativeAdView?.removeFromSuperview()
    nativeAdView = nil

    swipeableAd?.adView.removeFromSuperview()
    swipeableAd = nil
    swipeableCloseButton?.removeFromSuperview()
    swipeableCloseButton = nil
    pictureInPictureAd?.hide()
    pictureInPictureAd = nil
    squeezebackAd?.hide()
    squeezebackAd = nil

    adContainer.subviews.forEach { $0.removeFromSuperview() }
  }

  private func handleLoaded(
    owner: AnyObject,
    format: ProbeFormat,
    source: String,
    responseInfo: ResponseInfo?,
    autoDisplay: Bool,
    show: @escaping () -> Void,
    hide: (() -> Void)? = nil
  ) {
    guard activeRequestFormat != nil else {
      record(
        "load.staleCallback format=\(format.rawValue) source=\(source) "
          + "rootClass=\(AdMobPriceRuntimeProbe.runtimeClassName(of: owner))")
      return
    }

    activeRequestFormat = nil
    loadedFormat = format
    loadedOwner = owner
    loadedShow = show
    loadedHide = hide
    installPaidEventHandler(on: owner)
    showButton.isEnabled = true
    hideButton.isEnabled = hide != nil
    setLoadButtonsEnabled(true)

    record(
      "load.callback format=\(format.rawValue) source=\(source) "
        + "rootClass=\(AdMobPriceRuntimeProbe.runtimeClassName(of: owner)) "
        + "rootAddress=\(AdMobPriceRuntimeProbe.address(of: owner)) "
        + "mutationRequested=\(activeMutationRequested)")

    if format == .collapsibleBanner, let bannerView {
      record("banner.collapsible isCollapsible=\(bannerView.isCollapsible)")
    }

    if let responseInfo {
      logResponseInfo(responseInfo, stage: "load.callback.\(format.rawValue)")
    }

    let report = AdMobPriceRuntimeProbe.scan(owner, rootLabel: format.rawValue)
    record(report.lines)

    if activeMutationRequested {
      let mutations = AdMobPriceRuntimeProbe.mutateAllAdValues(
        in: report, to: mutationTarget)
      if mutations.isEmpty {
        record("mutation.result changed=0 reason=no_mutable_price_candidate")
      } else {
        record(mutations.flatMap { $0.lines })
        mutatedValueAddresses = Set(mutations.map { $0.objectAddress })
        record(
          "mutation.summary changed=\(mutations.filter { $0.changed }.count) "
            + "total=\(mutations.count) addresses=\(Array(mutatedValueAddresses).sorted())")
        let afterReport = AdMobPriceRuntimeProbe.scan(
          owner, rootLabel: "\(format.rawValue).afterMutation")
        record("probe.afterMutation")
        record(afterReport.lines)
      }
    } else {
      record("mutation.skipped reason=switch_off")
    }

    activeMutationRequested = false
    setStatus(
      "\(format.rawValue) loaded: candidates=\(report.candidates.count) "
        + "monitors=\(report.monitors.count)")

    if autoDisplay {
      record("show.auto format=\(format.rawValue)")
      show()
    } else {
      record("show.ready format=\(format.rawValue) button=Show Loaded Ad")
    }
  }

  private func installPaidEventHandler(on owner: AnyObject) {
    let formatName = loadedFormat?.rawValue
      ?? AdMobPriceRuntimeProbe.runtimeClassName(of: owner)
    let handler: (AdValue) -> Void = { [weak self, weak owner] value in
      guard let self, let owner else { return }
      self.logOfficialPaidValue(
        stage: "paidEventHandler.\(formatName)",
        owner: owner,
        value: value)
    }

    if let ad = owner as? InterstitialAd {
      ad.paidEventHandler = handler
    } else if let ad = owner as? RewardedAd {
      ad.paidEventHandler = handler
    } else if let ad = owner as? AppOpenAd {
      ad.paidEventHandler = handler
    } else if let ad = owner as? RewardedInterstitialAd {
      ad.paidEventHandler = handler
    } else if let ad = owner as? BannerView {
      ad.paidEventHandler = handler
    } else if let ad = owner as? NativeAd {
      ad.paidEventHandler = handler
    } else if let ad = owner as? SwipeableInterstitialAd {
      ad.paidEventHandler = handler
    } else if let ad = owner as? PictureInPictureAd {
      ad.paidEventHandler = handler
    } else {
      record(
        "paidEventHandler.install unsupported ownerClass="
          + AdMobPriceRuntimeProbe.runtimeClassName(of: owner))
      return
    }
    record(
      "paidEventHandler.install ownerClass=\(AdMobPriceRuntimeProbe.runtimeClassName(of: owner)) "
        + "enabled=true")
  }

  private func logResponseInfo(_ responseInfo: ResponseInfo, stage: String) {
    let loaded = responseInfo.loadedAdNetworkResponseInfo
    record(
      "responseInfo stage=\(stage) responseId=\(responseInfo.responseIdentifier ?? "nil") "
        + "adapterClass=\(loaded?.adNetworkClassName ?? "nil") "
        + "adSourceName=\(loaded?.adSourceName ?? "nil") "
        + "adSourceID=\(loaded?.adSourceID ?? "nil") "
        + "adSourceInstance=\(loaded?.adSourceInstanceName ?? "nil") "
        + "latency=\(loaded?.latency ?? -1) "
        + "networkCount=\(responseInfo.adNetworkInfoArray.count)")
    let report = AdMobPriceRuntimeProbe.scan(
      responseInfo, rootLabel: "\(stage).ResponseInfo")
    record(report.lines)
  }

  private func logOfficialPaidValue(
    stage: String,
    owner: AnyObject,
    value: AdValue
  ) {
    let lines = AdMobPriceRuntimeProbe.describeOfficialValue(
      stage: stage,
      owner: owner,
      value: value,
      mutatedAddresses: mutatedValueAddresses)
    record(lines)
    recordEventSnapshot(stage: "\(stage).ownerSnapshot", owner: owner)
  }

  private func recordEventSnapshot(stage: String, owner: AnyObject) {
    let report = AdMobPriceRuntimeProbe.scan(owner, rootLabel: "\(stage).root")
    record(
      "event.snapshot stage=\(stage) rootClass=\(report.rootClass) "
        + "nodes=\(report.scannedNodes) candidates=\(report.candidates.count) "
        + "monitors=\(report.monitors.count)")
    record(report.lines)
  }

  private func logEvent(_ message: String) {
    record(message)
  }

  private func errorSummary(_ error: Error) -> String {
    let nsError = error as NSError
    return "domain=\(nsError.domain) code=\(nsError.code) "
      + "description=\(nsError.localizedDescription) userInfo=\(nsError.userInfo)"
  }

  @objc private func showLoadedAd() {
    record(
      "show.manual format=\(loadedFormat?.rawValue ?? "nil") "
        + "hasAction=\(loadedShow != nil)")
    loadedShow?()
  }

  @objc private func hideLoadedAd() {
    record(
      "hide.manual format=\(loadedFormat?.rawValue ?? "nil") "
        + "hasAction=\(loadedHide != nil)")
    loadedHide?()
    hideButton.isEnabled = false
  }

  @objc private func mutationChanged() {
    record(
      "mutation.toggle enabled=\(mutationSwitch.isOn) target=\(mutationTarget) "
        + "nextLoadOnly=true")
  }

  // MARK: - Banner

  @objc private func loadStandardBanner() {
    loadBanner(format: .banner, collapsible: false)
  }

  @objc private func loadCollapsibleBanner() {
    loadBanner(format: .collapsibleBanner, collapsible: true)
  }

  private func loadBanner(format: ProbeFormat, collapsible: Bool) {
    guard beginLoad(format) else { return }
    let banner = BannerView()
    banner.delegate = self
    banner.rootViewController = self
    banner.adUnitID = format.adUnitID
    banner.adSize = largeAnchoredAdaptiveBanner(width: max(view.bounds.width - 24, 1))
    bannerView = banner
    activeBannerFormat = format
    didHandleBannerLoad = false

    let request = Request()
    if collapsible {
      let extras = Extras()
      extras.additionalParameters = ["collapsible": "bottom"]
      request.register(extras)
    }
    record(
      "banner.load format=\(format.rawValue) adUnit=\(format.adUnitID) "
        + "collapsible=\(collapsible) adSize=\(banner.adSize)")
    banner.load(request)
  }

  private func attachBanner(_ banner: BannerView) {
    adContainer.subviews.forEach { $0.removeFromSuperview() }
    banner.translatesAutoresizingMaskIntoConstraints = false
    adContainer.addSubview(banner)
    NSLayoutConstraint.activate([
      banner.centerXAnchor.constraint(equalTo: adContainer.centerXAnchor),
      banner.centerYAnchor.constraint(equalTo: adContainer.centerYAnchor),
      banner.widthAnchor.constraint(lessThanOrEqualTo: adContainer.widthAnchor),
    ])
  }

  // MARK: - Full-screen formats

  @objc private func loadInterstitial() {
    guard beginLoad(.interstitial) else { return }
    Task { [weak self] in
      do {
        let ad = try await InterstitialAd.load(
          with: "ca-app-pub-3940256099942544/4411468910",
          request: Request())
        await MainActor.run {
          guard let self, self.activeRequestFormat == .interstitial else { return }
          ad.fullScreenContentDelegate = self
          self.handleLoaded(
            owner: ad,
            format: .interstitial,
            source: "InterstitialAd.load",
            responseInfo: ad.responseInfo,
            autoDisplay: false,
            show: { [weak self, weak ad] in
              guard let self, let ad else { return }
              self.record("show.call format=interstitial adAddress=\(AdMobPriceRuntimeProbe.address(of: ad))")
              ad.present(from: self)
            })
        }
      } catch {
        await MainActor.run {
          self?.finishLoadFailure(.interstitial, error: error)
        }
      }
    }
  }

  @objc private func loadRewarded() {
    guard beginLoad(.rewarded) else { return }
    Task { [weak self] in
      do {
        let ad = try await RewardedAd.load(
          with: "ca-app-pub-3940256099942544/1712485313",
          request: Request())
        await MainActor.run {
          guard let self, self.activeRequestFormat == .rewarded else { return }
          ad.fullScreenContentDelegate = self
          self.handleLoaded(
            owner: ad,
            format: .rewarded,
            source: "RewardedAd.load",
            responseInfo: ad.responseInfo,
            autoDisplay: false,
            show: { [weak self, weak ad] in
              guard let self, let ad else { return }
              self.record("show.call format=rewarded adAddress=\(AdMobPriceRuntimeProbe.address(of: ad))")
              ad.present(from: self) { [weak self, weak ad] in
                guard let self, let ad else { return }
                let reward = ad.adReward
                self.record(
                  "reward.earned format=rewarded amount=\(reward.amount) type=\(reward.type)")
              }
            })
        }
      } catch {
        await MainActor.run {
          self?.finishLoadFailure(.rewarded, error: error)
        }
      }
    }
  }

  @objc private func loadAppOpen() {
    guard beginLoad(.appOpen) else { return }
    Task { [weak self] in
      do {
        let ad = try await AppOpenAd.load(
          with: "ca-app-pub-3940256099942544/5575463023",
          request: Request())
        await MainActor.run {
          guard let self, self.activeRequestFormat == .appOpen else { return }
          ad.fullScreenContentDelegate = self
          self.handleLoaded(
            owner: ad,
            format: .appOpen,
            source: "AppOpenAd.load",
            responseInfo: ad.responseInfo,
            autoDisplay: false,
            show: { [weak self, weak ad] in
              guard let self, let ad else { return }
              self.record("show.call format=appOpen adAddress=\(AdMobPriceRuntimeProbe.address(of: ad))")
              ad.present(from: self)
            })
        }
      } catch {
        await MainActor.run {
          self?.finishLoadFailure(.appOpen, error: error)
        }
      }
    }
  }

  @objc private func loadRewardedInterstitial() {
    guard beginLoad(.rewardedInterstitial) else { return }
    Task { [weak self] in
      do {
        let ad = try await RewardedInterstitialAd.load(
          with: "ca-app-pub-3940256099942544/6978759866",
          request: Request())
        await MainActor.run {
          guard let self, self.activeRequestFormat == .rewardedInterstitial else { return }
          ad.fullScreenContentDelegate = self
          self.handleLoaded(
            owner: ad,
            format: .rewardedInterstitial,
            source: "RewardedInterstitialAd.load",
            responseInfo: ad.responseInfo,
            autoDisplay: false,
            show: { [weak self, weak ad] in
              guard let self, let ad else { return }
              self.record(
                "show.call format=rewardedInterstitial "
                  + "adAddress=\(AdMobPriceRuntimeProbe.address(of: ad))")
              ad.present(from: self) { [weak self, weak ad] in
                guard let self, let ad else { return }
                let reward = ad.adReward
                self.record(
                  "reward.earned format=rewardedInterstitial "
                    + "amount=\(reward.amount) type=\(reward.type)")
              }
            })
        }
      } catch {
        await MainActor.run {
          self?.finishLoadFailure(.rewardedInterstitial, error: error)
        }
      }
    }
  }

  // MARK: - Native

  @objc private func loadNative() {
    guard beginLoad(.native) else { return }
    let loader = AdLoader(
      adUnitID: "ca-app-pub-3940256099942544/3986624511",
      rootViewController: self,
      adTypes: [.native],
      options: nil)
    loader.delegate = self
    adLoader = loader
    record("native.load adUnit=ca-app-pub-3940256099942544/3986624511")
    loader.load(Request())
  }

  private func displayNativeAd(_ nativeAd: NativeAd) {
    adContainer.subviews.forEach { $0.removeFromSuperview() }
    guard
      let objects = Bundle.main.loadNibNamed("UnifiedNativeAdView", owner: nil, options: nil),
      let view = objects.first as? NativeAdView
    else {
      record("native.display failed=UnifiedNativeAdView_nib_not_found")
      return
    }

    (view.headlineView as? UILabel)?.text = nativeAd.headline
    view.mediaView?.mediaContent = nativeAd.mediaContent
    (view.bodyView as? UILabel)?.text = nativeAd.body
    view.bodyView?.isHidden = nativeAd.body == nil
    (view.callToActionView as? UIButton)?.setTitle(nativeAd.callToAction, for: .normal)
    view.callToActionView?.isHidden = nativeAd.callToAction == nil
    (view.iconView as? UIImageView)?.image = nativeAd.icon?.image
    view.iconView?.isHidden = nativeAd.icon == nil
    (view.storeView as? UILabel)?.text = nativeAd.store
    view.storeView?.isHidden = nativeAd.store == nil
    (view.priceView as? UILabel)?.text = nativeAd.price
    view.priceView?.isHidden = nativeAd.price == nil
    (view.advertiserView as? UILabel)?.text = nativeAd.advertiser
    view.advertiserView?.isHidden = nativeAd.advertiser == nil
    view.callToActionView?.isUserInteractionEnabled = false
    view.nativeAd = nativeAd
    view.translatesAutoresizingMaskIntoConstraints = false
    adContainer.addSubview(view)
    NSLayoutConstraint.activate([
      view.leadingAnchor.constraint(equalTo: adContainer.leadingAnchor),
      view.trailingAnchor.constraint(equalTo: adContainer.trailingAnchor),
      view.topAnchor.constraint(equalTo: adContainer.topAnchor),
      view.bottomAnchor.constraint(equalTo: adContainer.bottomAnchor),
    ])
    nativeAdView = view
    record("native.display viewClass=\(AdMobPriceRuntimeProbe.runtimeClassName(of: view))")
  }

  // MARK: - Beta formats

  @objc private func loadSwipeable() {
    guard beginLoad(.swipeableInterstitial) else { return }
    Task { [weak self] in
      do {
        let options: SwipeableInterstitialAdOptions? = nil
        let ad = try await SwipeableInterstitialAd.load(
          with: Constants.swipeableInterstitialAdUnitID,
          request: Request(),
          options: options)
        await MainActor.run {
          guard let self, self.activeRequestFormat == .swipeableInterstitial else { return }
          ad.delegate = self
          ad.rootViewController = self
          self.swipeableAd = ad
          self.handleLoaded(
            owner: ad,
            format: .swipeableInterstitial,
            source: "SwipeableInterstitialAd.load",
            responseInfo: ad.responseInfo,
            autoDisplay: false,
            show: { [weak self, weak ad] in
              guard let self, let ad else { return }
              self.record("show.call format=swipeableInterstitial")
              ad.adView.translatesAutoresizingMaskIntoConstraints = false
              self.view.addSubview(ad.adView)
              NSLayoutConstraint.activate([
                ad.adView.leadingAnchor.constraint(equalTo: self.view.leadingAnchor),
                ad.adView.trailingAnchor.constraint(equalTo: self.view.trailingAnchor),
                ad.adView.topAnchor.constraint(equalTo: self.view.topAnchor),
                ad.adView.bottomAnchor.constraint(equalTo: self.view.bottomAnchor),
              ])
              let close = UIButton(type: .system)
              close.setTitle("Close Swipeable", for: .normal)
              close.backgroundColor = .systemPink
              close.setTitleColor(.white, for: .normal)
              close.layer.cornerRadius = 8
              close.translatesAutoresizingMaskIntoConstraints = false
              close.addTarget(self, action: #selector(self.hideLoadedAd), for: .touchUpInside)
              self.view.addSubview(close)
              NSLayoutConstraint.activate([
                close.topAnchor.constraint(equalTo: self.view.safeAreaLayoutGuide.topAnchor, constant: 8),
                close.trailingAnchor.constraint(equalTo: self.view.trailingAnchor, constant: -8),
                close.widthAnchor.constraint(equalToConstant: 140),
                close.heightAnchor.constraint(equalToConstant: 36),
              ])
              self.swipeableCloseButton = close
            },
            hide: { [weak self, weak ad] in
              self?.record("hide.call format=swipeableInterstitial")
              ad?.adView.removeFromSuperview()
              self?.swipeableCloseButton?.removeFromSuperview()
              self?.swipeableCloseButton = nil
            })
        }
      } catch {
        await MainActor.run {
          self?.finishLoadFailure(.swipeableInterstitial, error: error)
        }
      }
    }
  }

  @objc private func loadPictureInPicture() {
    guard beginLoad(.pictureInPicture) else { return }
    Task { [weak self] in
      do {
        let ad = try await PictureInPictureAd.load(
          with: Constants.pictureInPictureAdUnitID,
          request: Request())
        await MainActor.run {
          guard let self, self.activeRequestFormat == .pictureInPicture else { return }
          ad.delegate = self
          self.pictureInPictureAd = ad
          self.handleLoaded(
            owner: ad,
            format: .pictureInPicture,
            source: "PictureInPictureAd.load",
            responseInfo: ad.responseInfo,
            autoDisplay: false,
            show: { [weak self, weak ad] in
              guard let self, let ad else { return }
              self.record("show.call format=pictureInPicture")
              ad.show(with: PictureInPictureAdOptions())
            },
            hide: { [weak self, weak ad] in
              self?.record("hide.call format=pictureInPicture")
              ad?.hide()
            })
        }
      } catch {
        await MainActor.run {
          self?.finishLoadFailure(.pictureInPicture, error: error)
        }
      }
    }
  }

  @objc private func loadSqueezeback() {
    guard beginLoad(.squeezeback) else { return }
    Task { [weak self] in
      do {
        let ad = try await SqueezebackAd.load(
          with: Constants.squeezebackAdUnitID,
          request: Request())
        await MainActor.run {
          guard let self, self.activeRequestFormat == .squeezeback else { return }
          ad.delegate = self
          self.squeezebackAd = ad
          self.handleLoaded(
            owner: ad,
            format: .squeezeback,
            source: "SqueezebackAd.load",
            responseInfo: ad.responseInfo,
            autoDisplay: false,
            show: { [weak self, weak ad] in
              guard let self, let ad else { return }
              self.record("show.call format=squeezeback")
              ad.show(with: SqueezebackAdOptions())
            },
            hide: { [weak self, weak ad] in
              self?.record("hide.call format=squeezeback")
              ad?.hide()
            })
        }
      } catch {
        await MainActor.run {
          self?.finishLoadFailure(.squeezeback, error: error)
        }
      }
    }
  }

  // MARK: - Preloaders

  @objc private func preloadInterstitial() {
    startPreload(.preloadInterstitial)
  }

  @objc private func preloadRewarded() {
    startPreload(.preloadRewarded)
  }

  @objc private func preloadAppOpen() {
    startPreload(.preloadAppOpen)
  }

  @objc private func preloadRewardedInterstitial() {
    startPreload(.preloadRewardedInterstitial)
  }

  private func startPreload(_ format: ProbeFormat) {
    guard beginLoad(format) else { return }
    let preloadID = format.preloadID
    activePreloadFormat = format
    activePreloadID = preloadID
    preloadPollScheduled = false

    let configuration = PreloadConfigurationV2(
      adUnitID: format.adUnitID,
      request: Request())
    configuration.bufferSize = 1

    let started: Bool
    switch format {
    case .preloadInterstitial:
      started = InterstitialAdPreloader.shared.preload(
        for: preloadID, configuration: configuration, delegate: self)
    case .preloadRewarded:
      started = RewardedAdPreloader.shared.preload(
        for: preloadID, configuration: configuration, delegate: self)
    case .preloadAppOpen:
      started = AppOpenAdPreloader.shared.preload(
        for: preloadID, configuration: configuration, delegate: self)
    case .preloadRewardedInterstitial:
      started = RewardedInterstitialAdPreloader.shared.preload(
        for: preloadID, configuration: configuration, delegate: self)
    default:
      started = false
    }

    record(
      "preload.start format=\(format.rawValue) preloadID=\(preloadID) "
        + "adUnit=\(format.adUnitID) bufferSize=\(configuration.bufferSize) "
        + "started=\(started)")
    if !started {
      finishLoadFailure(
        format,
        error: NSError(
          domain: "AdMobPriceProbe", code: -1001,
          userInfo: [NSLocalizedDescriptionKey: "preload returned false"]))
    }
  }

  private func pollPreloadedAd(format: ProbeFormat, preloadID: String) {
    guard activePreloadFormat == format, activePreloadID == preloadID else {
      record(
        "preload.poll.stale format=\(format.rawValue) preloadID=\(preloadID) "
          + "activeFormat=\(activePreloadFormat?.rawValue ?? "nil")")
      return
    }
    record("preload.poll.start format=\(format.rawValue) preloadID=\(preloadID)")

    switch format {
    case .preloadInterstitial:
      guard let ad = InterstitialAdPreloader.shared.ad(with: preloadID) else {
        failMissingPreloadedAd(format, preloadID)
        return
      }
      InterstitialAdPreloader.shared.stopPreloadingAndRemoveAds(for: preloadID)
      ad.fullScreenContentDelegate = self
      finishPreloadRequest()
      handleLoaded(
        owner: ad,
        format: .interstitial,
        source: "preload.pollAd.interstitial",
        responseInfo: ad.responseInfo,
        autoDisplay: false,
        show: { [weak self, weak ad] in
          guard let self, let ad else { return }
          self.record("show.call format=preloadedInterstitial")
          ad.present(from: self)
        })

    case .preloadRewarded:
      guard let ad = RewardedAdPreloader.shared.ad(with: preloadID) else {
        failMissingPreloadedAd(format, preloadID)
        return
      }
      RewardedAdPreloader.shared.stopPreloadingAndRemoveAds(for: preloadID)
      ad.fullScreenContentDelegate = self
      finishPreloadRequest()
      handleLoaded(
        owner: ad,
        format: .rewarded,
        source: "preload.pollAd.rewarded",
        responseInfo: ad.responseInfo,
        autoDisplay: false,
        show: { [weak self, weak ad] in
          guard let self, let ad else { return }
          self.record("show.call format=preloadedRewarded")
          ad.present(from: self) { [weak self, weak ad] in
            guard let self, let ad else { return }
            let reward = ad.adReward
            self.record(
              "reward.earned format=preloadedRewarded amount=\(reward.amount) type=\(reward.type)")
          }
        })

    case .preloadAppOpen:
      guard let ad = AppOpenAdPreloader.shared.ad(with: preloadID) else {
        failMissingPreloadedAd(format, preloadID)
        return
      }
      AppOpenAdPreloader.shared.stopPreloadingAndRemoveAds(for: preloadID)
      ad.fullScreenContentDelegate = self
      finishPreloadRequest()
      handleLoaded(
        owner: ad,
        format: .appOpen,
        source: "preload.pollAd.appOpen",
        responseInfo: ad.responseInfo,
        autoDisplay: false,
        show: { [weak self, weak ad] in
          guard let self, let ad else { return }
          self.record("show.call format=preloadedAppOpen")
          ad.present(from: self)
        })

    case .preloadRewardedInterstitial:
      guard let ad = RewardedInterstitialAdPreloader.shared.ad(with: preloadID) else {
        failMissingPreloadedAd(format, preloadID)
        return
      }
      RewardedInterstitialAdPreloader.shared.stopPreloadingAndRemoveAds(for: preloadID)
      ad.fullScreenContentDelegate = self
      finishPreloadRequest()
      handleLoaded(
        owner: ad,
        format: .rewardedInterstitial,
        source: "preload.pollAd.rewardedInterstitial",
        responseInfo: ad.responseInfo,
        autoDisplay: false,
        show: { [weak self, weak ad] in
          guard let self, let ad else { return }
          self.record("show.call format=preloadedRewardedInterstitial")
          ad.present(from: self) { [weak self, weak ad] in
            guard let self, let ad else { return }
            let reward = ad.adReward
            self.record(
              "reward.earned format=preloadedRewardedInterstitial "
                + "amount=\(reward.amount) type=\(reward.type)")
          }
        })

    default:
      break
    }
  }

  private func failMissingPreloadedAd(_ format: ProbeFormat, _ preloadID: String) {
    finishLoadFailure(
      format,
      error: NSError(
        domain: "AdMobPriceProbe", code: -1002,
        userInfo: [
          NSLocalizedDescriptionKey: "pollAd returned nil for \(preloadID)",
        ]))
  }

  private func finishPreloadRequest() {
    activePreloadFormat = nil
    activePreloadID = nil
    preloadPollScheduled = false
  }
}

// MARK: - BannerViewDelegate

extension AdMobPriceProbeViewController: BannerViewDelegate {
  func bannerViewDidReceiveAd(_ bannerView: BannerView) {
    guard !didHandleBannerLoad, let format = activeBannerFormat else {
      record("banner.callback.stale bannerDidReceiveAd")
      return
    }
    didHandleBannerLoad = true
    handleLoaded(
      owner: bannerView,
      format: format,
      source: "bannerViewDidReceiveAd",
      responseInfo: bannerView.responseInfo,
      autoDisplay: true,
      show: { [weak self, weak bannerView] in
        guard let self, let bannerView else { return }
        self.attachBanner(bannerView)
      },
      hide: { [weak self, weak bannerView] in
        self?.adContainer.subviews.forEach { $0.removeFromSuperview() }
        bannerView?.removeFromSuperview()
      })
  }

  func bannerView(_ bannerView: BannerView, didFailToReceiveAdWithError error: Error) {
    guard let format = activeBannerFormat else { return }
    record(
      "banner.failed format=\(format.rawValue) \(errorSummary(error))")
    finishLoadFailure(format, error: error)
  }

  func bannerViewDidRecordImpression(_ bannerView: BannerView) {
    logEvent("event.banner.impression format=\(activeBannerFormat?.rawValue ?? "unknown")")
    recordEventSnapshot(stage: "banner.impression", owner: bannerView)
  }

  func bannerView(_ bannerView: BannerView, didRecordPaidEventWith value: AdValue) {
    logOfficialPaidValue(stage: "banner.paid", owner: bannerView, value: value)
  }

  func bannerViewDidRecordClick(_ bannerView: BannerView) {
    logEvent("event.banner.click format=\(activeBannerFormat?.rawValue ?? "unknown")")
  }

  func bannerViewWillPresentScreen(_ bannerView: BannerView) {
    logEvent("event.banner.willPresentScreen format=\(activeBannerFormat?.rawValue ?? "unknown")")
  }

  func bannerViewDidDismissScreen(_ bannerView: BannerView) {
    logEvent("event.banner.didDismissScreen format=\(activeBannerFormat?.rawValue ?? "unknown")")
    recordEventSnapshot(
      stage: "banner.didDismissScreen.\(activeBannerFormat?.rawValue ?? "unknown")",
      owner: bannerView)
  }
}

// MARK: - FullScreenContentDelegate

extension AdMobPriceProbeViewController: FullScreenContentDelegate {
  func adWillPresentFullScreenContent(_ ad: FullScreenPresentingAd) {
    logEvent(
      "event.fullscreen.willPresent format=\(loadedFormat?.rawValue ?? "unknown") "
        + "adClass=\(AdMobPriceRuntimeProbe.runtimeClassName(of: ad as AnyObject))")
  }

  func adDidRecordImpression(_ ad: FullScreenPresentingAd) {
    logEvent("event.fullscreen.impression format=\(loadedFormat?.rawValue ?? "unknown")")
    recordEventSnapshot(stage: "fullscreen.impression", owner: ad as AnyObject)
  }

  func adDidRecordClick(_ ad: FullScreenPresentingAd) {
    logEvent("event.fullscreen.click format=\(loadedFormat?.rawValue ?? "unknown")")
  }

  func ad(_ ad: FullScreenPresentingAd, didRecordPaidEventWith value: AdValue) {
    logOfficialPaidValue(
      stage: "fullscreen.paid.\(loadedFormat?.rawValue ?? "unknown")",
      owner: ad as AnyObject,
      value: value)
  }

  func adDidDismissFullScreenContent(_ ad: FullScreenPresentingAd) {
    logEvent("event.fullscreen.dismiss format=\(loadedFormat?.rawValue ?? "unknown")")
    recordEventSnapshot(
      stage: "fullscreen.dismiss.\(loadedFormat?.rawValue ?? "unknown")",
      owner: ad as AnyObject)
    showButton.isEnabled = false
  }

  func ad(
    _ ad: FullScreenPresentingAd,
    didFailToPresentFullScreenContentWithError error: Error
  ) {
    logEvent(
      "event.fullscreen.failed format=\(loadedFormat?.rawValue ?? "unknown") "
        + errorSummary(error))
  }
}

// MARK: - NativeAdLoaderDelegate and NativeAdDelegate

extension AdMobPriceProbeViewController: AdLoaderDelegate, NativeAdLoaderDelegate {
  func adLoader(_ adLoader: AdLoader, didReceive nativeAd: NativeAd) {
    guard activeRequestFormat == .native else {
      record("native.callback.stale")
      return
    }
    nativeAd.delegate = self
    self.nativeAd = nativeAd
    handleLoaded(
      owner: nativeAd,
      format: .native,
      source: "AdLoader.didReceiveNativeAd",
      responseInfo: nativeAd.responseInfo,
      autoDisplay: true,
      show: { [weak self, weak nativeAd] in
        guard let self, let nativeAd else { return }
        self.displayNativeAd(nativeAd)
      },
      hide: { [weak self] in
        self?.nativeAdView?.removeFromSuperview()
        self?.nativeAdView = nil
      })
  }

  func adLoader(_ adLoader: AdLoader, didFailToReceiveAdWithError error: Error) {
    guard activeRequestFormat == .native else {
      record("native.failed.stale \(errorSummary(error))")
      return
    }
    finishLoadFailure(.native, error: error)
  }

  func adLoaderDidFinishLoading(_ adLoader: AdLoader) {
    logEvent("native.loader.finished")
  }
}

extension AdMobPriceProbeViewController: NativeAdDelegate {
  func nativeAdDidRecordImpression(_ nativeAd: NativeAd) {
    logEvent("event.native.impression")
    recordEventSnapshot(stage: "native.impression", owner: nativeAd)
  }

  func nativeAd(_ nativeAd: NativeAd, didRecordPaidEventWith value: AdValue) {
    logOfficialPaidValue(stage: "native.paid", owner: nativeAd, value: value)
  }

  func nativeAdDidRecordClick(_ nativeAd: NativeAd) {
    logEvent("event.native.click")
  }

  func nativeAdDidRecordSwipeGestureClick(_ nativeAd: NativeAd) {
    logEvent("event.native.swipeClick")
  }

  func nativeAdWillPresentScreen(_ nativeAd: NativeAd) {
    logEvent("event.native.willPresentScreen")
  }

  func nativeAdDidDismissScreen(_ nativeAd: NativeAd) {
    logEvent("event.native.didDismissScreen")
    recordEventSnapshot(stage: "native.didDismissScreen", owner: nativeAd)
  }

}

// MARK: - PreloadDelegate

extension AdMobPriceProbeViewController: PreloadDelegate {
  func adAvailable(forPreloadID preloadID: String, responseInfo: ResponseInfo) {
    guard let format = activePreloadFormat, activePreloadID == preloadID else {
      record("preload.callback.stale event=adAvailable preloadID=\(preloadID)")
      return
    }
    let available = numberOfPreloadedAds(format, preloadID: preloadID)
    record(
      "preload.callback.adAvailable format=\(format.rawValue) "
        + "preloadID=\(preloadID) availableCount=\(available)")
    logResponseInfo(responseInfo, stage: "preload.onAdPreloaded.\(format.rawValue)")

    guard !preloadPollScheduled else {
      record("preload.callback.adAvailable duplicate preloadID=\(preloadID)")
      return
    }
    preloadPollScheduled = true
    DispatchQueue.main.async { [weak self] in
      self?.pollPreloadedAd(format: format, preloadID: preloadID)
    }
  }

  func adsExhausted(forPreloadID preloadID: String) {
    guard let format = activePreloadFormat, activePreloadID == preloadID else {
      record("preload.callback.stale event=adsExhausted preloadID=\(preloadID)")
      return
    }
    record(
      "preload.callback.adsExhausted format=\(format.rawValue) "
        + "preloadID=\(preloadID) pollScheduled=\(preloadPollScheduled)")
    guard !preloadPollScheduled else {
      record("preload.callback.adsExhausted ignored because poll is scheduled")
      return
    }
    finishLoadFailure(
      format,
      error: NSError(
        domain: "AdMobPriceProbe", code: -1003,
        userInfo: [NSLocalizedDescriptionKey: "preload exhausted before poll"]))
  }

  func adFailedToPreload(forPreloadID preloadID: String, error: Error) {
    guard let format = activePreloadFormat, activePreloadID == preloadID else {
      record("preload.callback.stale event=failed preloadID=\(preloadID)")
      return
    }
    record(
      "preload.callback.failed format=\(format.rawValue) preloadID=\(preloadID) "
        + errorSummary(error))
    finishLoadFailure(format, error: error)
  }

  private func numberOfPreloadedAds(_ format: ProbeFormat, preloadID: String) -> UInt {
    switch format {
    case .preloadInterstitial:
      return InterstitialAdPreloader.shared.numberOfAdsAvailable(with: preloadID)
    case .preloadRewarded:
      return RewardedAdPreloader.shared.numberOfAdsAvailable(with: preloadID)
    case .preloadAppOpen:
      return AppOpenAdPreloader.shared.numberOfAdsAvailable(with: preloadID)
    case .preloadRewardedInterstitial:
      return RewardedInterstitialAdPreloader.shared.numberOfAdsAvailable(with: preloadID)
    default:
      return 0
    }
  }
}

// MARK: - SwipeableInterstitialAdDelegate

extension AdMobPriceProbeViewController: SwipeableInterstitialAdDelegate {
  func swipeableInterstitialAdDidRecordImpression(
    _ swipeableInterstitialAd: SwipeableInterstitialAd
  ) {
    logEvent("event.swipeable.impression")
    recordEventSnapshot(stage: "swipeable.impression", owner: swipeableInterstitialAd)
  }

  func swipeableInterstitialAd(
    _ swipeableInterstitialAd: SwipeableInterstitialAd,
    didRecordPaidEventWith value: AdValue
  ) {
    logOfficialPaidValue(
      stage: "swipeable.paid", owner: swipeableInterstitialAd, value: value)
  }

  func swipeableInterstitialAdDidRecordClick(
    _ swipeableInterstitialAd: SwipeableInterstitialAd
  ) {
    logEvent("event.swipeable.click")
  }

  func swipeableInterstitialAdWillPresentScreen(
    _ swipeableInterstitialAd: SwipeableInterstitialAd
  ) {
    logEvent("event.swipeable.willPresentScreen")
  }

  func swipeableInterstitialAdWillDismissScreen(
    _ swipeableInterstitialAd: SwipeableInterstitialAd
  ) {
    logEvent("event.swipeable.willDismissScreen")
  }

  func swipeableInterstitialAdDidDismissScreen(
    _ swipeableInterstitialAd: SwipeableInterstitialAd
  ) {
    logEvent("event.swipeable.didDismissScreen")
    recordEventSnapshot(
      stage: "swipeable.didDismissScreen",
      owner: swipeableInterstitialAd)
  }

  func swipeableInterstitialAdDidStartScreenHoldTimer(
    _ swipeableInterstitialAd: SwipeableInterstitialAd
  ) {
    logEvent("event.swipeable.screenHoldTimerStarted")
  }
}

// MARK: - PictureInPictureAdDelegate

extension AdMobPriceProbeViewController: PictureInPictureAdDelegate {
  func pictureInPictureAdDidShow(_ pictureInPictureAd: PictureInPictureAd) {
    logEvent("event.pip.show")
  }

  func pictureInPictureAdDidHide(_ pictureInPictureAd: PictureInPictureAd) {
    logEvent("event.pip.hide")
  }

  func pictureInPictureAdDidFailToShow(
    _ pictureInPictureAd: PictureInPictureAd,
    error: Error
  ) {
    logEvent("event.pip.failed \(errorSummary(error))")
  }

  func pictureInPictureAdDidRecordImpression(_ pictureInPictureAd: PictureInPictureAd) {
    logEvent("event.pip.impression")
    recordEventSnapshot(stage: "pip.impression", owner: pictureInPictureAd)
  }

  func pictureInPictureAd(
    _ pictureInPictureAd: PictureInPictureAd,
    didRecordPaidEventWith value: AdValue
  ) {
    logOfficialPaidValue(stage: "pip.paid", owner: pictureInPictureAd, value: value)
  }

  func pictureInPictureAdDidRecordClick(_ pictureInPictureAd: PictureInPictureAd) {
    logEvent("event.pip.click")
  }

  func pictureInPictureAdWillPresentScreen(_ pictureInPictureAd: PictureInPictureAd) {
    logEvent("event.pip.willPresentScreen")
  }

  func pictureInPictureAdWillDismissScreen(_ pictureInPictureAd: PictureInPictureAd) {
    logEvent("event.pip.willDismissScreen")
  }

  func pictureInPictureAdDidDismissScreen(_ pictureInPictureAd: PictureInPictureAd) {
    logEvent("event.pip.didDismissScreen")
    recordEventSnapshot(stage: "pip.didDismissScreen", owner: pictureInPictureAd)
  }
}

// MARK: - SqueezebackAdDelegate

extension AdMobPriceProbeViewController: SqueezebackAdDelegate {
  func squeezebackAdDidShow(_ squeezebackAd: SqueezebackAd) {
    logEvent("event.squeezeback.show")
  }

  func squeezebackAdDidHide(_ squeezebackAd: SqueezebackAd) {
    logEvent("event.squeezeback.hide")
  }

  func squeezebackAdDidFailToShow(_ squeezebackAd: SqueezebackAd, error: Error) {
    logEvent("event.squeezeback.failed \(errorSummary(error))")
  }

  func squeezebackAdDidRecordImpression(_ squeezebackAd: SqueezebackAd) {
    logEvent("event.squeezeback.impression")
    recordEventSnapshot(stage: "squeezeback.impression", owner: squeezebackAd)
  }

  func squeezebackAd(_ squeezebackAd: SqueezebackAd, didRecordPaidEventWith value: AdValue) {
    logOfficialPaidValue(stage: "squeezeback.paid", owner: squeezebackAd, value: value)
  }

  func squeezebackAdDidRecordClick(_ squeezebackAd: SqueezebackAd) {
    logEvent("event.squeezeback.click")
  }

  func squeezebackAdWillPresentScreen(_ squeezebackAd: SqueezebackAd) {
    logEvent("event.squeezeback.willPresentScreen")
  }

  func squeezebackAdWillDismissScreen(_ squeezebackAd: SqueezebackAd) {
    logEvent("event.squeezeback.willDismissScreen")
  }

  func squeezebackAdDidDismissScreen(_ squeezebackAd: SqueezebackAd) {
    logEvent("event.squeezeback.didDismissScreen")
    recordEventSnapshot(stage: "squeezeback.didDismissScreen", owner: squeezebackAd)
  }
}
