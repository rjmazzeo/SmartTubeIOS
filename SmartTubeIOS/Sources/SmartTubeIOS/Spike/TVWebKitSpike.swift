#if os(tvOS)
// SPIKE (branch spike/tvos-webkit, not for master): can the app drive the system WKWebView on
// tvOS? WebKit isn't in the tvOS SDK, so it's loaded with dlopen and reached through @objc
// protocols attached to the runtime classes. Launch with `--spike-webkit=<videoId>`.
import AVFoundation
import Darwin
import ObjectiveC
import SwiftUI
import os

private let osLog = Logger(subsystem: Bundle.main.bundleIdentifier ?? "spike", category: "WebKitSpike")

/// Logs to os_log and appends to Library/Caches/spike.log, which `devicectl device copy from`
/// can read back from the Apple TV.
private enum spikeLog {
    static let fileURL = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("spike.log")
    static func notice(_ message: String) { write(message); osLog.notice("\(message)") }
    static func error(_ message: String) { write(message); osLog.error("\(message)") }
    private static func write(_ message: String) {
        let line = "\(Date().formatted(.iso8601)) \(message)\n"
        if let handle = try? FileHandle(forWritingTo: fileURL) {
            handle.seekToEndOfFile()
            handle.write(Data(line.utf8))
            try? handle.close()
        } else {
            try? Data(line.utf8).write(to: fileURL)
        }
    }
}

// MARK: - Mirrors of the WebKit API we need

@objc private protocol SpikeWKWebView: NSObjectProtocol {
    init(frame: CGRect, configuration: AnyObject)
    @objc(loadRequest:) func loadRequest(_ request: URLRequest) -> NSObject?
    @objc(evaluateJavaScript:completionHandler:)
    func evaluateJavaScript(_ script: String, completionHandler: ((Any?, Error?) -> Void)?)
    var customUserAgent: String? { get set }
}

@objc private protocol SpikeWKConfiguration: NSObjectProtocol {
    init()
    var allowsInlineMediaPlayback: Bool { get set }
    var mediaTypesRequiringUserActionForPlayback: UInt { get set }
}

private enum SpikeWebKit {
    static let iPadUA =
        "Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 Mobile/15E148 Safari/604.1"
    static let safariUA =
        "Mozilla/5.0 (Macintosh; Intel Mac OS X 14_0) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 Safari/605.1.15"

    /// Loads WebKit and returns the WKWebView / WKWebViewConfiguration classes cast to our mirrors.
    static func load() -> (SpikeWKWebView.Type, SpikeWKConfiguration.Type)? {
        let handle = dlopen("/System/Library/Frameworks/WebKit.framework/WebKit", RTLD_NOW)
        spikeLog.notice("SPIKE dlopen WebKit: \(handle != nil ? "ok" : String(cString: dlerror()))")
        for name in [
            "WKWebView", "WKWebViewConfiguration", "WKUserScript", "WKUserContentController", "WKWebsiteDataStore",
        ] {
            spikeLog.notice(
                "SPIKE class \(name): \(NSClassFromString(name) != nil)")
        }
        guard let webViewClass = NSClassFromString("WKWebView"),
            let configClass = NSClassFromString("WKWebViewConfiguration")
        else { return nil }
        let webViewProto: Protocol = SpikeWKWebView.self
        let configProto: Protocol = SpikeWKConfiguration.self
        class_addProtocol(webViewClass, webViewProto)
        class_addProtocol(configClass, configProto)
        guard let wv = webViewClass as? SpikeWKWebView.Type, let cfg = configClass as? SpikeWKConfiguration.Type else {
            spikeLog.error("SPIKE protocol cast failed")
            return nil
        }
        return (wv, cfg)
    }
}

// MARK: - Driver

@MainActor
@Observable
final class TVWebKitSpikeModel {
    let videoID: String
    var status = "starting"
    private(set) var webView: UIView?
    private var player: AVPlayer?

    init(videoID: String) { self.videoID = videoID }

    func start() async {
        try? FileManager.default.removeItem(at: spikeLog.fileURL)
        guard let (webViewType, configType) = SpikeWebKit.load() else {
            status = "WebKit unavailable"
            return
        }
        // List WebKit's runtime feature flags that mention media/source, and force MSE ones on.
        var mseFeatures: [NSObject] = []
        if let prefsClass = NSClassFromString("WKPreferences") as? NSObject.Type,
            let features = prefsClass.value(forKey: "_features") as? [NSObject]
        {
            spikeLog.notice("SPIKE _features count=\(features.count)")
            for f in features {
                let key = (f.value(forKey: "key") as? String) ?? "?"
                if key.localizedCaseInsensitiveContains("mediasource") || key.localizedCaseInsensitiveContains("MSE") {
                    let def = (f.value(forKey: "defaultValue") as? Bool).map(String.init) ?? "?"
                    spikeLog.notice("SPIKE feature \(key) default=\(def)")
                    mseFeatures.append(f)
                }
            }
        } else {
            spikeLog.notice("SPIKE WKPreferences._features unavailable")
        }
        let config = configType.init()
        if let prefs = (config as AnyObject).value(forKey: "preferences") as? NSObject {
            let sel = NSSelectorFromString("_setEnabled:forFeature:")
            if prefs.responds(to: sel) {
                typealias SetFeature = @convention(c) (AnyObject, Selector, Bool, AnyObject) -> Void
                let fn = unsafeBitCast(prefs.method(for: sel), to: SetFeature.self)
                for f in mseFeatures { fn(prefs, sel, true, f) }
                spikeLog.notice("SPIKE enabled \(mseFeatures.count) MSE features")
            }
        }
        config.allowsInlineMediaPlayback = true
        config.mediaTypesRequiringUserActionForPlayback = 0
        // Private WKPreferences switches, as tvOSBrowser does: MSE is off by default on tvOS.
        if let prefs = (config as AnyObject).value(forKey: "preferences") as? NSObject {
            for name in ["_setMediaSourceEnabled:", "_setManagedMediaSourceEnabled:", "_setMediaCapabilityGrantsEnabled:"] {
                let sel = NSSelectorFromString(name)
                guard prefs.responds(to: sel) else {
                    spikeLog.notice("SPIKE pref \(name) unavailable")
                    continue
                }
                typealias SetBool = @convention(c) (AnyObject, Selector, Bool) -> Void
                unsafeBitCast(prefs.method(for: sel), to: SetBool.self)(prefs, sel, true)
                spikeLog.notice("SPIKE pref \(name) set")
            }
        }
        let wv = webViewType.init(frame: CGRect(x: 0, y: 0, width: 1920, height: 1080), configuration: config)
        let useIPad = ProcessInfo.processInfo.arguments.contains("--spike-ua=ipad")
        wv.customUserAgent = useIPad ? SpikeWebKit.iPadUA : SpikeWebKit.safariUA
        webView = wv as? UIView
        spikeLog.notice("SPIKE WKWebView created: \(String(describing: type(of: wv)))")

        guard let url = URL(string: "https://\(useIPad ? "m" : "www").youtube.com/watch?v=\(videoID)") else { return }
        _ = wv.loadRequest(URLRequest(url: url))
        status = "loading \(url.absoluteString)"

        // Poll the page: player response, MSE support, and whether the page's own <video> plays.
        var hlsURL: URL?
        for tick in 0..<20 {
            try? await Task.sleep(for: .seconds(1.5))
            let report = await evaluate(wv, Self.probeJS)
            spikeLog.notice("SPIKE probe t=\(Double(tick) * 1.5)s \(report)")
            if tick == 4 {
                _ = await evaluate(wv, Self.clientProbeJS(videoID: videoID))
            }
            if tick >= 6 {
                let clients = await evaluate(wv, "JSON.stringify(window.__spikeClients || null)")
                spikeLog.notice("SPIKE clients t=\(Double(tick) * 1.5)s \(clients)")
                if hlsURL == nil, let data = clients.data(using: .utf8),
                    let map = try? JSONSerialization.jsonObject(with: data) as? [String: [String: Any]]
                {
                    hlsURL = map.values.compactMap { ($0["hls"] as? String).flatMap(URL.init(string:)) }.first
                }
            }
            if hlsURL == nil, let data = report.data(using: .utf8),
                let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                let hls = json["hls"] as? String, let parsed = URL(string: hls)
            {
                hlsURL = parsed
            }
        }

        // Extract mode: play the page's HLS URL natively.
        guard let hlsURL else {
            status = "no HLS URL in page"
            spikeLog.notice("SPIKE no HLS URL found in ytInitialPlayerResponse")
            return
        }
        let asset = AVURLAsset(
            url: hlsURL, options: ["AVURLAssetHTTPHeaderFieldsKey": ["User-Agent": SpikeWebKit.safariUA]])
        let item = AVPlayerItem(asset: asset)
        let player = AVPlayer(playerItem: item)
        self.player = player
        player.isMuted = true
        player.play()
        for tick in 0..<8 {
            try? await Task.sleep(for: .seconds(1))
            spikeLog.notice(
                "SPIKE avplayer t=\(tick)s status=\(item.status.rawValue) time=\(player.currentTime().seconds) err=\(String(describing: item.error))"
            )
        }
        status = "done"
    }

    private func evaluate(_ wv: SpikeWKWebView, _ js: String) async -> String {
        await withCheckedContinuation { continuation in
            wv.evaluateJavaScript(js) { value, error in
                continuation.resume(returning: (value as? String) ?? "error: \(String(describing: error))")
            }
        }
    }

    /// Fires /youtubei/v1/player from inside the page (its origin and cookies) for several
    /// clients and stores a summary per client in `window.__spikeClients`.
    private static func clientProbeJS(videoID: String) -> String {
        """
        (function(){
          window.__spikeClients = {};
          var cfg = (window.ytcfg && ytcfg.get) ? ytcfg : { get: function(){ return null; } };
          var key = cfg.get('INNERTUBE_API_KEY');
          var base = cfg.get('INNERTUBE_CONTEXT') || { client: {} };
          var clients = {
            page: base.client,
            MWEB: { clientName: 'MWEB', clientVersion: '2.20260303.00.00', hl: 'en', gl: 'US' },
            WEB_SAFARI: { clientName: 'WEB', clientVersion: cfg.get('INNERTUBE_CLIENT_VERSION') || '2.20260301.00.00', hl: 'en', gl: 'US' },
            TVHTML5: { clientName: 'TVHTML5', clientVersion: '7.20260301.00.00', hl: 'en', gl: 'US' },
            IOS: { clientName: 'IOS', clientVersion: '19.45.4', deviceModel: 'iPhone16,2', hl: 'en', gl: 'US' }
          };
          Object.keys(clients).forEach(function(name){
            var client = Object.assign({}, clients[name]);
            if (base.client && base.client.visitorData) client.visitorData = base.client.visitorData;
            var body = { context: { client: client }, videoId: '\(videoID)', contentCheckOk: true, racyCheckOk: true,
                         playbackContext: { contentPlaybackContext: { html5Preference: 'HTML5_PREF_WANTS',
                           signatureTimestamp: cfg.get('STS') } } };
            fetch('/youtubei/v1/player?prettyPrint=false' + (key ? '&key=' + key : ''), {
              method: 'POST', credentials: 'include',
              headers: { 'Content-Type': 'application/json' }, body: JSON.stringify(body)
            }).then(function(r){ return r.json(); }).then(function(j){
              var sd = j.streamingData || {}; var af = sd.adaptiveFormats || [];
              window.__spikeClients[name] = {
                status: j.playabilityStatus && j.playabilityStatus.status,
                reason: j.playabilityStatus && j.playabilityStatus.reason,
                hls: sd.hlsManifestUrl || null, sabr: !!sd.serverAbrStreamingUrl,
                afURL: af.filter(function(f){return !!f.url}).length, afCipher: af.filter(function(f){return !!f.signatureCipher}).length
              };
            }).catch(function(e){ window.__spikeClients[name] = { error: String(e) }; });
          });
          return 'fired';
        })()
        """
    }

    private static let probeJS = """
        (function(){
          try {
            var r = window.ytInitialPlayerResponse || null;
            var sd = (r && r.streamingData) || {};
            var v = document.querySelector('video');
            var af = sd.adaptiveFormats || [];
            return JSON.stringify({
              title: document.title,
              status: r && r.playabilityStatus && r.playabilityStatus.status,
              sdKeys: Object.keys(sd),
              hls: sd.hlsManifestUrl || null,
              afWithURL: af.filter(function(f){return !!f.url}).length,
              afWithCipher: af.filter(function(f){return !!f.signatureCipher}).length,
              afCount: af.length,
              mse: typeof MediaSource, mmse: typeof ManagedMediaSource,
              mseH264: (typeof MediaSource!=='undefined') ? MediaSource.isTypeSupported('video/mp4; codecs="avc1.640028"') : null,
              mseVP9: (typeof MediaSource!=='undefined') ? MediaSource.isTypeSupported('video/webm; codecs="vp9"') : null,
              mmseH264: (typeof ManagedMediaSource!=='undefined') ? ManagedMediaSource.isTypeSupported('video/mp4; codecs="avc1.640028"') : null,
              video: v ? {t: v.currentTime, paused: v.paused, rs: v.readyState, w: v.videoWidth, h: v.videoHeight, src: String(v.currentSrc).slice(0,40)} : null,
              ua: navigator.userAgent.slice(0,60)
            });
          } catch(e) { return 'js error: ' + e; }
        })()
        """
}

// MARK: - View

public struct TVWebKitSpikeView: View {
    @State private var model: TVWebKitSpikeModel

    public init(videoID: String) { _model = State(initialValue: TVWebKitSpikeModel(videoID: videoID)) }

    public var body: some View {
        ZStack(alignment: .topLeading) {
            if let webView = model.webView {
                SpikeHostedView(view: webView).ignoresSafeArea()
            }
            Text("SPIKE: \(model.status)").font(.caption).padding().background(.black.opacity(0.6))
        }
        .task { await model.start() }
    }

    /// The `--spike-webkit=<videoId>` launch argument, if present.
    public static var launchVideoID: String? {
        ProcessInfo.processInfo.arguments.first { $0.hasPrefix("--spike-webkit=") }
            .map { String($0.dropFirst("--spike-webkit=".count)) }
    }
}

private struct SpikeHostedView: UIViewRepresentable {
    let view: UIView
    func makeUIView(context: Context) -> UIView { view }
    func updateUIView(_ uiView: UIView, context: Context) {}
}
#endif
