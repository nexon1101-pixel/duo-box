import AVFoundation
import AVKit
import SwiftUI
import UIKit
import WebKit

/// 片方の画面の再生の様子。
enum DualPaneStatus: Equatable {
    case empty
    case loading
    case playing
    case paused
    case buffering
    case ended
    case offline
    case failed(String)

    /// 画面の隅に出す短い説明。再生中は何も出さない。
    var label: String? {
        switch self {
        case .empty, .playing: return nil
        case .loading: return "読み込み中"
        case .paused: return "止まっています"
        case .buffering: return "読み込み中"
        case .ended: return "終わりました"
        case .offline: return "いまは配信していません"
        case .failed(let message): return message
        }
    }

    var canResume: Bool { self == .paused || self == .ended }
}

/// 片方の画面の再生を受け持つ。YouTube と Twitch は WKWebView に埋め込み、動画ファイルは AVPlayer で流す。
final class DualPaneController: NSObject, ObservableObject {
    @Published private(set) var status: DualPaneStatus = .empty
    @Published private(set) var avPlayer: AVPlayer?

    let webView: WKWebView
    private(set) var source: DualVideoSource?
    private var muted = true
    private var timeObservation: NSKeyValueObservation?
    private var itemObservation: NSKeyValueObservation?

    override init() {
        let config = WKWebViewConfiguration()
        // 全画面に切り替えずに、その場で流す
        config.allowsInlineMediaPlayback = true
        // 音ありでも、タップなしで再生を始められるようにする
        config.mediaTypesRequiringUserActionForPlayback = []
        config.allowsPictureInPictureMediaPlayback = true
        // Safari と同じ書き方を足して、埋め込み側に「対応していないブラウザ」と見なされにくくする
        config.applicationNameForUserAgent = "Version/26.0 Mobile/15E148 Safari/604.1"
        let contentController = WKUserContentController()
        config.userContentController = contentController
        webView = WKWebView(frame: .zero, configuration: config)
        super.init()
        contentController.add(DualWeakMessageHandler(self), name: "pane")
        webView.navigationDelegate = self
        webView.uiDelegate = self
        webView.isOpaque = false
        webView.backgroundColor = .black
        webView.scrollView.backgroundColor = .black
        webView.scrollView.contentInsetAdjustmentBehavior = .never
    }

    /// 動画を読み込んで流す。source が nil なら空にする。
    func load(_ source: DualVideoSource?, muted: Bool) {
        self.source = source
        self.muted = muted
        stopAVPlayer()
        guard let source else {
            showBlank()
            status = .empty
            return
        }
        status = .loading
        switch source {
        case .file(let url):
            showBlank()
            startAVPlayer(url: url)
        case .page(let url):
            webView.scrollView.isScrollEnabled = true
            webView.load(URLRequest(url: url))
        default:
            webView.scrollView.isScrollEnabled = false
            if let html = DualPlayerPage.html(for: source, muted: muted) {
                webView.loadHTMLString(html, baseURL: DualPlayerPage.baseURL)
            }
        }
    }

    func reload() {
        load(source, muted: muted)
    }

    func setMuted(_ muted: Bool) {
        guard muted != self.muted else { return }
        self.muted = muted
        if let avPlayer {
            avPlayer.isMuted = muted
            return
        }
        switch source {
        case .page:
            // 普通のページは、ページの中の video / audio を直接切り替える（効かないページもある）
            webView.evaluateJavaScript(
                "document.querySelectorAll('video,audio').forEach(function(m){m.muted=\(muted)})",
                completionHandler: nil
            )
        case .some:
            webView.evaluateJavaScript("window.duoSetMuted&&window.duoSetMuted(\(muted))", completionHandler: nil)
        case nil:
            break
        }
    }

    /// 止まっているものを、もう一度流す。
    func resume() {
        if let avPlayer {
            if status == .ended { avPlayer.seek(to: .zero) }
            avPlayer.play()
            return
        }
        switch source {
        case .page:
            webView.evaluateJavaScript("var v=document.querySelector('video');if(v)v.play()", completionHandler: nil)
        default:
            webView.evaluateJavaScript("window.duoPlay&&window.duoPlay()", completionHandler: nil)
        }
    }

    func stop() {
        source = nil
        stopAVPlayer()
        showBlank()
        status = .empty
    }

    private func showBlank() {
        webView.stopLoading()
        webView.loadHTMLString("<html><body style='background:#000'></body></html>", baseURL: nil)
    }

    private func startAVPlayer(url: URL) {
        let player = AVPlayer(url: url)
        player.isMuted = muted
        timeObservation = player.observe(\.timeControlStatus, options: [.new]) { [weak self] player, _ in
            DispatchQueue.main.async {
                guard let self, self.avPlayer === player else { return }
                switch player.timeControlStatus {
                case .playing: self.status = .playing
                case .waitingToPlayAtSpecifiedRate: self.status = .buffering
                case .paused:
                    if case .failed = self.status { return }
                    if let item = player.currentItem, item.duration.isNumeric,
                       item.currentTime() >= item.duration - CMTime(seconds: 0.5, preferredTimescale: 600) {
                        self.status = .ended
                    } else {
                        self.status = .paused
                    }
                @unknown default: break
                }
            }
        }
        itemObservation = player.currentItem?.observe(\.status, options: [.new]) { [weak self] item, _ in
            DispatchQueue.main.async {
                if item.status == .failed { self?.status = .failed("この動画ファイルは再生できませんでした") }
            }
        }
        avPlayer = player
        player.play()
    }

    private func stopAVPlayer() {
        timeObservation = nil
        itemObservation = nil
        avPlayer?.pause()
        avPlayer = nil
    }

    fileprivate func receive(_ body: Any) {
        guard let dict = body as? [String: Any], let type = dict["t"] as? String else { return }
        let value = dict["v"] as? String ?? ""
        switch (type, value) {
        case ("ready", _): if status == .loading { status = .buffering }
        case ("state", "playing"), ("state", "online"): status = .playing
        case ("state", "paused"): status = .paused
        case ("state", "buffering"), ("state", "unstarted"), ("state", "cued"): status = .buffering
        case ("state", "ended"): status = .ended
        case ("state", "offline"): status = .offline
        case ("error", let code): status = .failed(Self.message(forError: code))
        default: break
        }
    }

    private static func message(forError code: String) -> String {
        switch code {
        case "youtube-2": return "YouTube の動画 ID が正しくないようです"
        case "youtube-5": return "この動画は埋め込みでは再生できませんでした"
        case "youtube-100": return "動画が見つかりません（削除か非公開）"
        case "youtube-101", "youtube-150": return "この動画は、ほかのアプリでの再生が許可されていません"
        case "youtube-152", "youtube-153": return "YouTube に埋め込みを断られました（エラー \(code.dropFirst(8))）"
        case "load": return "再生の部品を読み込めませんでした。通信を確かめてください"
        default: return "再生できませんでした（\(code)）"
        }
    }
}

extension DualPaneController: WKNavigationDelegate, WKUIDelegate {
    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
                 decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        if case .page = source {
            decisionHandler(.allow)
            return
        }
        // 埋め込みの中のロゴなどを押して、このページ自体が別の所へ移るときは、外のアプリで開く
        if action.targetFrame?.isMainFrame == true, action.navigationType == .linkActivated,
           let url = action.request.url, url.host != DualPlayerPage.host {
            UIApplication.shared.open(url)
            decisionHandler(.cancel)
            return
        }
        decisionHandler(.allow)
    }

    // 新しいウィンドウを開こうとしたとき（「YouTube で見る」など）は、外のアプリで開く
    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
                 for action: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        if let url = action.request.url {
            UIApplication.shared.open(url)
        }
        return nil
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        if case .page = source, status == .loading { status = .playing }
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        failed(error)
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        failed(error)
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        // 裏で落ちたときは、読み込み直す
        reload()
    }

    private func failed(_ error: Error) {
        let ns = error as NSError
        if ns.domain == NSURLErrorDomain && ns.code == NSURLErrorCancelled { return }
        guard source != nil else { return }
        status = .failed("読み込めませんでした（\(ns.localizedDescription)）")
    }
}

/// WKUserContentController が受け手を強く持ち続けないよう、間に挟む。
private final class DualWeakMessageHandler: NSObject, WKScriptMessageHandler {
    weak var target: DualPaneController?

    init(_ target: DualPaneController) {
        self.target = target
    }

    func userContentController(_ userContentController: WKUserContentController,
                               didReceive message: WKScriptMessage) {
        target?.receive(message.body)
    }
}

/// 片方の画面。中身（WKWebView か AVPlayer）と、止まったときの小さな案内を出す。
struct DualPaneView: View {
    @ObservedObject var controller: DualPaneController

    var body: some View {
        ZStack(alignment: .topLeading) {
            Color.black
            if let player = controller.avPlayer {
                VideoPlayer(player: player)
            } else {
                DualWebViewHost(webView: controller.webView)
            }
            if let label = controller.status.label {
                statusChip(label)
                    .padding(10)
            }
        }
        .clipped()
    }

    @ViewBuilder
    private func statusChip(_ label: String) -> some View {
        let chip = HStack(spacing: 6) {
            if controller.status.canResume {
                Image(systemName: "play.fill")
            }
            Text(label)
                .lineLimit(2)
        }
        .font(.caption.weight(.semibold))
        .foregroundStyle(.white)
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(.black.opacity(0.6), in: Capsule())

        if controller.status.canResume {
            Button { controller.resume() } label: { chip }
                .buttonStyle(.plain)
                .accessibilityLabel("もう一度流す")
        } else {
            chip.allowsHitTesting(false)
        }
    }
}

private struct DualWebViewHost: UIViewRepresentable {
    let webView: WKWebView

    func makeUIView(context: Context) -> WKWebView { webView }
    func updateUIView(_ uiView: WKWebView, context: Context) {}
}
