import Foundation

/// 貼り付けた URL が、どの種類の動画かを見分ける。
/// UIKit を使わないので、CI で単体の確認（checks/DualPlayerChecks.swift）にかけられる。
enum DualVideoSource: Equatable {
    /// YouTube の動画・ライブ・ショート。start は開始位置（秒）
    case youtube(id: String, start: Int?)
    /// Twitch のチャンネル（配信中なら生配信を流す）
    case twitchChannel(String)
    /// Twitch のアーカイブ（数字の ID）
    case twitchVideo(String)
    /// Twitch のクリップ
    case twitchClip(String)
    /// mp4 や m3u8 などの動画ファイル。アプリの再生機能（AVPlayer）で流す
    case file(URL)
    /// どれにも当たらないページ。そのまま開く（音の切り替えは効かないことがある）
    case page(URL)

    /// 入力欄の下に出す、見分けた結果の説明。
    var summary: String {
        switch self {
        case .youtube: return "YouTube の動画"
        case .twitchChannel(let name): return "Twitch の配信（\(name)）"
        case .twitchVideo: return "Twitch のアーカイブ"
        case .twitchClip: return "Twitch のクリップ"
        case .file: return "動画ファイル"
        case .page: return "動画の種類を見分けられないので、ページとして開きます"
        }
    }

    static func parse(_ raw: String) -> DualVideoSource? {
        var text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }
        if !text.lowercased().hasPrefix("http://") && !text.lowercased().hasPrefix("https://") {
            text = "https://" + text
        }
        guard let url = URL(string: text), let rawHost = url.host?.lowercased() else { return nil }
        var host = rawHost
        for prefix in ["www.", "m.", "music."] where host.hasPrefix(prefix) {
            host = String(host.dropFirst(prefix.count))
        }
        let parts = url.path.split(separator: "/").map(String.init)
        let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        func query(_ name: String) -> String? { items.first { $0.name == name }?.value }

        // YouTube
        if host == "youtu.be" || host == "youtube.com" || host == "youtube-nocookie.com" {
            let start = query("t").flatMap(seconds) ?? query("start").flatMap(seconds)
            if host == "youtu.be", let id = parts.first, isYouTubeID(id) {
                return .youtube(id: id, start: start)
            }
            if let v = query("v"), isYouTubeID(v) {
                return .youtube(id: v, start: start)
            }
            if parts.count >= 2, ["live", "shorts", "embed", "v"].contains(parts[0]), isYouTubeID(parts[1]) {
                return .youtube(id: parts[1], start: start)
            }
        }

        // Twitch
        if host == "clips.twitch.tv" {
            if let clip = query("clip"), isClipSlug(clip) { return .twitchClip(clip) }
            if let slug = parts.first, slug != "embed", isClipSlug(slug) { return .twitchClip(slug) }
        }
        if host == "player.twitch.tv" {
            if let video = query("video").map(stripV), isDigits(video) { return .twitchVideo(video) }
            if let channel = query("channel"), isChannelName(channel) { return .twitchChannel(channel.lowercased()) }
        }
        if host == "twitch.tv" {
            if parts.count >= 2, parts[0] == "videos", isDigits(stripV(parts[1])) {
                return .twitchVideo(stripV(parts[1]))
            }
            if parts.count >= 3, parts[1] == "clip", isClipSlug(parts[2]) {
                return .twitchClip(parts[2])
            }
            if parts.count >= 1, isChannelName(parts[0]), !reservedTwitchPaths.contains(parts[0].lowercased()) {
                return .twitchChannel(parts[0].lowercased())
            }
        }

        // 動画ファイル
        if ["mp4", "m4v", "mov", "m3u8"].contains(url.pathExtension.lowercased()) {
            return .file(url)
        }

        if url.scheme == "http" || url.scheme == "https" {
            return .page(url)
        }
        return nil
    }

    /// 「90」「90s」「1m30s」「1h2m3s」を秒にする。
    static func seconds(_ text: String) -> Int? {
        if let n = Int(text) { return n >= 0 ? n : nil }
        var total = 0
        var number = ""
        var matched = false
        for ch in text.lowercased() {
            if ch.isASCII && ch.isNumber {
                number.append(ch)
                continue
            }
            guard let n = Int(number) else { return nil }
            switch ch {
            case "h": total += n * 3600
            case "m": total += n * 60
            case "s": total += n
            default: return nil
            }
            number = ""
            matched = true
        }
        guard matched, number.isEmpty else { return nil }
        return total
    }

    private static let reservedTwitchPaths: Set<String> = [
        "directory", "videos", "settings", "search", "downloads", "p", "jobs", "turbo",
        "prime", "subscriptions", "inventory", "wallet", "friends", "messages", "login", "signup",
    ]

    private static func isYouTubeID(_ s: String) -> Bool {
        s.count == 11 && s.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "_" || $0 == "-") }
    }

    private static func isChannelName(_ s: String) -> Bool {
        (2...25).contains(s.count) && s.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "_") }
    }

    private static func isClipSlug(_ s: String) -> Bool {
        (1...120).contains(s.count) && s.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "_" || $0 == "-") }
    }

    private static func isDigits(_ s: String) -> Bool {
        !s.isEmpty && s.count <= 20 && s.allSatisfy { $0.isASCII && $0.isNumber }
    }

    private static func stripV(_ s: String) -> String {
        s.hasPrefix("v") ? String(s.dropFirst()) : s
    }
}

/// YouTube と Twitch の再生部分を埋め込む、小さなページを作る。
///
/// ページはアプリの中で loadHTMLString(_:baseURL:) で開く。baseURL を https のドメインにしておくと、
/// - YouTube には参照元（Referer）が付くので、埋め込みの「エラー 153」にならない
/// - Twitch の埋め込みが求める parent（埋め込み元のドメイン）と、ページのドメインが一致する
/// baseURL のドメインからは何も読み込まない（名前として使うだけ）。持ち主の GitHub Pages のドメインにしている。
enum DualPlayerPage {
    static let host = "nexon1101-pixel.github.io"
    static let baseURL = URL(string: "https://\(host)/duobox-player/")!

    static func html(for source: DualVideoSource, muted: Bool) -> String? {
        switch source {
        case .youtube(let id, let start):
            return youtube(id: id, start: start, muted: muted)
        case .twitchChannel(let name):
            return twitch(option: "channel", value: name, muted: muted)
        case .twitchVideo(let id):
            return twitch(option: "video", value: id, muted: muted)
        case .twitchClip(let slug):
            return twitchClip(slug: slug, muted: muted)
        case .file, .page:
            return nil
        }
    }

    /// JavaScript の文字列として安全に埋め込む。
    static func js(_ s: String) -> String {
        var out = "\""
        for scalar in s.unicodeScalars {
            switch scalar {
            case "\"": out += "\\\""
            case "\\": out += "\\\\"
            case "<": out += "\\u003c"
            case ">": out += "\\u003e"
            case "\n": out += "\\n"
            case "\r": out += "\\r"
            default:
                if scalar.value < 0x20 || scalar.value == 0x2028 || scalar.value == 0x2029 {
                    out += String(format: "\\u%04x", scalar.value)
                } else {
                    out.unicodeScalars.append(scalar)
                }
            }
        }
        return out + "\""
    }

    private static func page(body: String) -> String {
        """
        <!DOCTYPE html>
        <html><head>
        <meta charset="utf-8">
        <meta name="viewport" content="width=device-width,initial-scale=1,maximum-scale=1,user-scalable=no">
        <meta name="referrer" content="strict-origin-when-cross-origin">
        <style>
        html,body{margin:0;width:100%;height:100%;background:#000;overflow:hidden}
        #p,iframe{position:absolute;inset:0;width:100%;height:100%;border:0}
        </style>
        </head><body><div id="p"></div>
        <script>
        function post(t,v){try{webkit.messageHandlers.pane.postMessage({t:t,v:v==null?"":String(v)})}catch(e){}}
        window.onerror=function(m){post("jserror",m)};
        </script>
        \(body)
        </body></html>
        """
    }

    private static func youtube(id: String, start: Int?, muted: Bool) -> String {
        let startVar = start.map { ",start:\($0)" } ?? ""
        return page(body: """
        <script>
        var player=null, wantMuted=\(muted);
        var names={"-1":"unstarted","0":"ended","1":"playing","2":"paused","3":"buffering","5":"cued"};
        function applyMute(){ if(!player||!player.mute)return; if(wantMuted){player.mute()}else{player.unMute();player.setVolume(100)} }
        function onYouTubeIframeAPIReady(){
          player=new YT.Player("p",{videoId:\(js(id)),width:"100%",height:"100%",
            playerVars:{autoplay:1,playsinline:1,mute:wantMuted?1:0,rel:0\(startVar)},
            events:{
              onReady:function(e){applyMute();e.target.playVideo();post("ready")},
              onStateChange:function(e){post("state",names[String(e.data)]||e.data)},
              onError:function(e){post("error","youtube-"+e.data)}
            }});
        }
        window.duoSetMuted=function(m){wantMuted=m;applyMute()};
        window.duoPlay=function(){if(player&&player.playVideo)player.playVideo()};
        </script>
        <script src="https://www.youtube.com/iframe_api" onerror="post('error','load')"></script>
        """)
    }

    private static func twitch(option: String, value: String, muted: Bool) -> String {
        page(body: """
        <script src="https://player.twitch.tv/js/embed/v1.js" onerror="post('error','load')"></script>
        <script>
        var wantMuted=\(muted), player=null;
        function applyMute(){ if(!player)return; player.setMuted(wantMuted); if(!wantMuted)player.setVolume(1.0) }
        if(window.Twitch&&Twitch.Player){
          player=new Twitch.Player("p",{width:"100%",height:"100%",parent:[\(js(host))],
            autoplay:true,muted:wantMuted,\(option):\(js(value))});
          player.addEventListener(Twitch.Player.READY,function(){applyMute();post("ready")});
          player.addEventListener(Twitch.Player.PLAYING,function(){post("state","playing")});
          player.addEventListener(Twitch.Player.PLAY,function(){post("state","playing")});
          player.addEventListener(Twitch.Player.PAUSE,function(){post("state","paused")});
          player.addEventListener(Twitch.Player.ENDED,function(){post("state","ended")});
          player.addEventListener(Twitch.Player.OFFLINE,function(){post("state","offline")});
          player.addEventListener(Twitch.Player.ONLINE,function(){post("state","online")});
        }
        window.duoSetMuted=function(m){wantMuted=m;applyMute()};
        window.duoPlay=function(){if(player)player.play()};
        </script>
        """)
    }

    /// クリップは JavaScript の操作口がないので、音の切り替えは読み込み直しで行う。
    private static func twitchClip(slug: String, muted: Bool) -> String {
        page(body: """
        <script>
        function src(m){return "https://clips.twitch.tv/embed?clip="+encodeURIComponent(\(js(slug)))+"&parent="+\(js(host))+"&autoplay=true&muted="+(m?"true":"false")}
        var f=document.createElement("iframe");
        f.setAttribute("allow","autoplay; fullscreen; picture-in-picture");
        f.setAttribute("allowfullscreen","");
        f.src=src(\(muted));
        document.getElementById("p").appendChild(f);
        post("ready");
        window.duoSetMuted=function(m){f.src=src(m)};
        window.duoPlay=function(){};
        </script>
        """)
    }
}
