import Foundation

// 2画面プレーヤーの URL の見分け方を確かめる。CI（ios-build）で
//   swiftc -parse-as-library ios/DuoBoxDebug/DualPlayer/DualVideoSource.swift checks/DualPlayerChecks.swift
// としてビルドして走らせる。

@main
struct DualPlayerChecks {
    static var failures = 0

    static func expect(_ input: String, _ want: DualVideoSource?, line: Int = #line) {
        let got = DualVideoSource.parse(input)
        if got != want {
            failures += 1
            print("NG (line \(line)): \(input) -> \(String(describing: got)), want \(String(describing: want))")
        }
    }

    static func main() {
        expect("https://www.youtube.com/watch?v=dQw4w9WgXcQ", .youtube(id: "dQw4w9WgXcQ", start: nil))
        expect("youtube.com/watch?v=dQw4w9WgXcQ&t=90", .youtube(id: "dQw4w9WgXcQ", start: 90))
        expect("https://youtu.be/dQw4w9WgXcQ?t=1m30s", .youtube(id: "dQw4w9WgXcQ", start: 90))
        expect("https://youtu.be/dQw4w9WgXcQ?si=abc", .youtube(id: "dQw4w9WgXcQ", start: nil))
        expect("https://m.youtube.com/watch?v=dQw4w9WgXcQ", .youtube(id: "dQw4w9WgXcQ", start: nil))
        expect("https://www.youtube.com/live/dQw4w9WgXcQ?feature=share", .youtube(id: "dQw4w9WgXcQ", start: nil))
        expect("https://youtube.com/shorts/dQw4w9WgXcQ", .youtube(id: "dQw4w9WgXcQ", start: nil))
        expect("  https://www.twitch.tv/Some_Streamer \n", .twitchChannel("some_streamer"))
        expect("https://m.twitch.tv/someone", .twitchChannel("someone"))
        expect("https://www.twitch.tv/videos/2345678901", .twitchVideo("2345678901"))
        expect("https://player.twitch.tv/?channel=someone&parent=x.com", .twitchChannel("someone"))
        expect("https://player.twitch.tv/?video=v123456&parent=x.com", .twitchVideo("123456"))
        expect("https://clips.twitch.tv/FunnyClipSlug-AbC123", .twitchClip("FunnyClipSlug-AbC123"))
        expect("https://www.twitch.tv/someone/clip/FunnyClipSlug-AbC123?filter=clips", .twitchClip("FunnyClipSlug-AbC123"))
        expect("https://www.twitch.tv/directory", .page(URL(string: "https://www.twitch.tv/directory")!))
        expect("https://example.com/movie.mp4", .file(URL(string: "https://example.com/movie.mp4")!))
        expect("https://example.com/live/index.m3u8?a=1", .file(URL(string: "https://example.com/live/index.m3u8?a=1")!))
        expect("https://www.nicovideo.jp/watch/sm9", .page(URL(string: "https://www.nicovideo.jp/watch/sm9")!))
        expect("", nil)
        expect("   ", nil)

        if DualVideoSource.seconds("1h2m3s") != 3723 { failures += 1; print("NG seconds 1h2m3s") }
        if DualVideoSource.seconds("1m30") != nil { failures += 1; print("NG seconds 1m30") }
        if DualPlayerPage.js("a\"b</script>") != "\"a\\\"b\\u003c/script\\u003e\"" { failures += 1; print("NG js escape") }
        for source in [DualVideoSource.youtube(id: "dQw4w9WgXcQ", start: 5), .twitchChannel("a_b"), .twitchVideo("1"), .twitchClip("x-y")] {
            guard let html = DualPlayerPage.html(for: source, muted: true), html.contains("duoSetMuted") else {
                failures += 1; print("NG html \(source)"); continue
            }
        }

        if failures > 0 {
            print("\(failures) 件の確認が通りませんでした")
            exit(1)
        }
        print("DualPlayer checks: all passed")
    }
}
