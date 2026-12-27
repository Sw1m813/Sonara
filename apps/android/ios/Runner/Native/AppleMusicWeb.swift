import UIKit
import WebKit

/// Only open a canonical Apple Music storefront link. Never pass a plugin's
/// cookie request, request headers, UA, credentials or scripts into WebKit.
enum AppleMusicLink {
    static let portableID = "rhinemor.apple-music"
    static let home = URL(string: "https://music.apple.com/")!
    private static let hosts: Set<String> = [
        "music.apple.com", "account.apple.com", "auth.music.apple.com",
        "appleid.apple.com", "idmsa.apple.com", "buy.music.apple.com",
        "play.music.apple.com", "aod.itunes.apple.com"
    ]

    static func canDisplay(_ url: URL?) -> Bool {
        guard let url, url.scheme?.lowercased() == "https",
              let host = url.host?.lowercased(), hosts.contains(host),
              url.port == nil || url.port == 443, url.user == nil, url.password == nil else { return false }
        return true
    }

    static func catalog(_ string: String) -> URL? {
        guard let url = URL(string: string), canDisplay(url), url.host?.lowercased() == "music.apple.com",
              let parts = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return nil }
        let path = url.pathComponents
        guard path.count >= 4, path.count <= 5,
              path[1].range(of: "^[a-z]{2}$", options: .regularExpression) != nil,
              ["album", "song", "artist"].contains(path[2]),
              let id = path.last, id.range(of: "^[0-9]{1,18}$", options: .regularExpression) != nil else { return nil }
        if path[2] == "album", let track = parts.queryItems?.first(where: { $0.name == "i" })?.value,
           track.range(of: "^[0-9]{1,18}$", options: .regularExpression) != nil {
            return URL(string: "https://music.apple.com/\(path[1])/album/\(id)?i=\(track)")
        }
        return URL(string: "https://music.apple.com/\(path[1])/\(path[2])/\(id)")
    }
}

extension SourcePlugin {
    var appleWebsite: Bool {
        ["jdxb.apple-music", AppleMusicLink.portableID].contains(id)
            && enabled && network.contains("music.apple.com") && policy["allowNetwork"] != false
    }
}

extension SonaraStore {
    func showAppleMusic(_ url: URL = AppleMusicLink.home) {
        guard url == AppleMusicLink.home || AppleMusicLink.catalog(url.absoluteString) == url,
              let top = presenter, !(top is UIAlertController), !top.isBeingDismissed else { return }
        let root = AppleMusicBrowser(start: url)
        let nav = UINavigationController(rootViewController: root)
        nav.modalPresentationStyle = .pageSheet
        nav.preferredContentSize = CGSize(width: 940, height: 820)
        top.present(nav, animated: true)
    }
}

@MainActor
final class AppleMusicBrowser: UIViewController, WKNavigationDelegate, WKUIDelegate {
    private let start: URL
    private let web: WKWebView
    private let popup: Bool
    private let progress = UIProgressView(progressViewStyle: .bar)
    private var observation: NSKeyValueObservation?
    private lazy var back = UIBarButtonItem(image: UIImage(systemName: "chevron.backward"),
                                             style: .plain, target: self, action: #selector(goBack))

    init(start: URL, configuration: WKWebViewConfiguration? = nil) {
        self.start = start
        popup = configuration != nil
        let config = configuration ?? WKWebViewConfiguration()
        if configuration == nil {
            config.websiteDataStore = .nonPersistent()
            config.defaultWebpagePreferences.preferredContentMode = .desktop
            config.allowsInlineMediaPlayback = true
            config.mediaTypesRequiringUserActionForPlayback = .all
            config.preferences.javaScriptCanOpenWindowsAutomatically = false
        }
        web = WKWebView(frame: .zero, configuration: config)
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemBackground
        title = popup ? "Apple Music" : start.host
        navigationItem.largeTitleDisplayMode = .never
        let close = UIBarButtonItem(barButtonSystemItem: .close, target: self, action: #selector(finish))
        close.accessibilityIdentifier = "musicWeb.close"
        let external = UIBarButtonItem(image: UIImage(systemName: "arrow.up.forward.app"),
                                       style: .plain, target: self, action: #selector(openExternally))
        external.accessibilityLabel = "Open in Apple Music".localized
        external.accessibilityIdentifier = "musicWeb.external"
        let reload = UIBarButtonItem(barButtonSystemItem: .refresh, target: self, action: #selector(refresh))
        back.isEnabled = false
        back.accessibilityLabel = "Back".localized
        navigationItem.leftBarButtonItems = [close, back]
        navigationItem.rightBarButtonItems = popup ? [reload] : [external, reload]
        web.navigationDelegate = self
        web.uiDelegate = self
        web.allowsBackForwardNavigationGestures = true
        web.accessibilityIdentifier = "musicWeb.page"
        for item in [web as UIView, progress] {
            item.translatesAutoresizingMaskIntoConstraints = false
            view.addSubview(item)
        }
        NSLayoutConstraint.activate([
            web.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            web.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            web.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            web.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            progress.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            progress.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            progress.topAnchor.constraint(equalTo: web.topAnchor)
        ])
        observation = web.observe(\.estimatedProgress, options: [.new]) { [weak self] _, _ in
            Task { @MainActor [weak self] in
                guard let self else { return }
                let value = web.estimatedProgress
                progress.progress = Float(value)
                progress.isHidden = value >= 1 || value <= 0
            }
        }
        if !popup { web.load(URLRequest(url: start)) }
    }

    @objc private func finish() {
        web.stopLoading()
        if popup { navigationController?.popViewController(animated: true) }
        else { dismiss(animated: true) }
    }

    @objc private func refresh() {
        if web.url != nil { web.reload() }
        else if !popup { web.load(URLRequest(url: start)) }
    }

    @objc private func goBack() { if web.canGoBack { web.goBack() } }

    @objc private func openExternally() {
        let page = web.url.flatMap { AppleMusicLink.catalog($0.absoluteString) } ?? start
        UIApplication.shared.open(page)
    }

    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction) async -> WKNavigationActionPolicy {
        let url = action.request.url
        if url?.absoluteString == "about:blank", popup || action.targetFrame?.isMainFrame == false { return .allow }
        if action.shouldPerformDownload { return .cancel }
        return AppleMusicLink.canDisplay(url) ? .allow : .cancel
    }

    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
                 for action: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        guard !popup, action.targetFrame == nil, AppleMusicLink.canDisplay(webView.url),
              let nav = navigationController, nav.topViewController === self,
              AppleMusicLink.canDisplay(action.request.url) || action.request.url?.absoluteString == "about:blank"
        else { return nil }
        let child = AppleMusicBrowser(start: start, configuration: configuration)
        child.loadViewIfNeeded()
        nav.pushViewController(child, animated: true)
        return child.web
    }

    func webViewDidClose(_ webView: WKWebView) {
        if popup, navigationController?.topViewController === self { finish() }
    }

    func webView(_ webView: WKWebView, didCommit navigation: WKNavigation!) {
        if AppleMusicLink.canDisplay(webView.url) { title = webView.url?.host }
        back.isEnabled = webView.canGoBack
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!,
                 withError error: Error) { failed(error) }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) { failed(error) }
    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) { failed(URLError(.cannotLoadFromNetwork)) }

    private func failed(_ error: Error) {
        let failure = error as NSError
        guard !(failure.domain == NSURLErrorDomain && failure.code == NSURLErrorCancelled),
              !(failure.domain == WKError.errorDomain && failure.code == 102),
              presentedViewController == nil, navigationController?.topViewController === self else { return }
        progress.isHidden = true
        let alert = UIAlertController(title: "Apple Music", message: error.localizedDescription, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "Cancel".localized, style: .cancel))
        alert.addAction(UIAlertAction(title: "Try Again".localized, style: .default) { [weak self] _ in self?.refresh() })
        if !popup {
            alert.addAction(UIAlertAction(title: "Open in Apple Music".localized, style: .default) { [weak self] _ in
                self?.openExternally()
            })
        }
        present(alert, animated: true)
    }
}
