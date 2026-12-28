import GoogleMobileAds
import UIKit

/// 演示在广告加载完成时读取 AdMob 内部填充价。
///
/// 正式接入只需要在 `InterstitialAd.load` 返回广告后调用：
///
/// ```
/// AdMobPriceReader.read(from: ad)
/// ```
///
/// BannerView、NativeAd 或 Preloader 返回的广告对象也使用同一个入口。
/// 该读取发生在展示广告之前，不依赖 Frida 或其他动态 Hook。
final class AdMobPriceDemoViewController: UIViewController {
  private let interstitialAdUnitID = "ca-app-pub-3940256099942544/4411468910"

  private let loadButton = UIButton(type: .system)
  private let presentButton = UIButton(type: .system)
  private let outputTextView = UITextView()

  private var loadedInterstitialAd: InterstitialAd?

  override func viewDidLoad() {
    super.viewDidLoad()
    title = "AdMob Load-Time Price"
    view.backgroundColor = .systemBackground
    configureViews()
  }

  private func configureViews() {
    loadButton.setTitle("Load Interstitial", for: .normal)
    loadButton.addTarget(self, action: #selector(loadInterstitial), for: .touchUpInside)

    presentButton.setTitle("Show Loaded Ad", for: .normal)
    presentButton.addTarget(self, action: #selector(presentLoadedAd), for: .touchUpInside)
    presentButton.isEnabled = false

    let buttonStack = UIStackView(arrangedSubviews: [loadButton, presentButton])
    buttonStack.axis = .vertical
    buttonStack.spacing = 12
    buttonStack.translatesAutoresizingMaskIntoConstraints = false

    outputTextView.isEditable = false
    outputTextView.font = .monospacedSystemFont(ofSize: 12, weight: .regular)
    outputTextView.textContainerInset = UIEdgeInsets(top: 12, left: 12, bottom: 12, right: 12)
    outputTextView.translatesAutoresizingMaskIntoConstraints = false
    outputTextView.text = "Load an interstitial ad to read its price before presentation."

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
    loadButton.isEnabled = false
    presentButton.isEnabled = false
    loadedInterstitialAd = nil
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
          self?.loadButton.isEnabled = true
          self?.appendOutput("Interstitial load failed: \(error.localizedDescription)")
        }
      }
    }
  }

  /// `InterstitialAd.load` 返回后立即读取价格，此时广告尚未展示。
  private func handleLoadedInterstitial(_ ad: InterstitialAd) {
    loadedInterstitialAd = ad
    loadButton.isEnabled = true
    presentButton.isEnabled = true

    readPrice(from: ad)
  }

  /// 所有 AdMob 广告类型共用这一个调用方式。
  private func readPrice(from ad: AnyObject) {
    switch AdMobPriceReader.read(from: ad) {
    case .success(let price):
      let message =
        "[onAdLoaded] value=\(price.value), currency=\(price.currencyCode), "
        + "precision=\(price.precision)\npath=\(price.reflectedPath)"
      NSLog("[AdMobPrice] %@", message)
      appendOutput(message)
    case .failure(let error):
      let message = "[onAdLoaded] price unavailable: \(error.localizedDescription)"
      NSLog("[AdMobPrice] %@", message)
      appendOutput(message)
    }
  }

  @objc private func presentLoadedAd() {
    guard let ad = loadedInterstitialAd else { return }
    loadedInterstitialAd = nil
    presentButton.isEnabled = false
    ad.present(from: self)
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
