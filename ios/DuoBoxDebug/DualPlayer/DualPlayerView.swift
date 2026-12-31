import AVFoundation
import SwiftUI
import UIKit

/// どちらの動画の音を出すか。
enum DualSoundMode: String, CaseIterable, Identifiable {
    case first, second, both, none

    var id: String { rawValue }

    func audible(first isFirst: Bool) -> Bool {
        switch self {
        case .first: return isFirst
        case .second: return !isFirst
        case .both: return true
        case .none: return false
        }
    }

    func label(stacked: Bool) -> String {
        switch self {
        case .first: return stacked ? "上" : "左"
        case .second: return stacked ? "下" : "右"
        case .both: return "両方"
        case .none: return "消音"
        }
    }
}

/// 2画面プレーヤー。URL を2つ入れると、折り目を境に2つの動画を同時に流す。
///
/// iOS は、音の出る動画を同時に2つ流すと片方を止めることがある。
/// 既定は片方だけ音を出し、もう片方は音を消して流す。
struct DualPlayerView: View {
    var onExit: () -> Void

    @StateObject private var first = DualPaneController()
    @StateObject private var second = DualPaneController()
    @AppStorage("dualPlayer.url1") private var url1 = ""
    @AppStorage("dualPlayer.url2") private var url2 = ""
    @AppStorage("dualPlayer.sound") private var soundRaw = DualSoundMode.first.rawValue
    @State private var editing = true
    @State private var fold: CGRect?
    @State private var barOpen = false
    @State private var barTouch = 0

    private var sound: DualSoundMode { DualSoundMode(rawValue: soundRaw) ?? .first }

    var body: some View {
        ZStack {
            GeometryReader { geo in
                let layout = DualSplitLayout.make(size: geo.size, fold: fold)
                ZStack(alignment: .topLeading) {
                    Color.black
                    DualPaneView(controller: first)
                        .frame(width: layout.first.width, height: layout.first.height)
                        .offset(x: layout.first.minX, y: layout.first.minY)
                    DualPaneView(controller: second)
                        .frame(width: layout.second.width, height: layout.second.height)
                        .offset(x: layout.second.minX, y: layout.second.minY)
                    controls(layout: layout)
                        .position(layout.seam)
                }
            }
            .background(DualFoldWatcher(fold: $fold))
            .ignoresSafeArea()

            if editing {
                DualURLEntryView(
                    url1: $url1,
                    url2: $url2,
                    canCancel: first.source != nil || second.source != nil,
                    onPlay: {
                        editing = false
                        start()
                    },
                    onCancel: { editing = false },
                    onExit: leave
                )
            }
        }
        .statusBarHidden()
        .persistentSystemOverlays(.hidden)
        .onAppear {
            // 消音スイッチが入っていても音が出るよう、再生用の設定にする
            try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .moviePlayback)
            try? AVAudioSession.sharedInstance().setActive(true)
            UIApplication.shared.isIdleTimerDisabled = true
        }
        .onDisappear {
            UIApplication.shared.isIdleTimerDisabled = false
            try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        }
        .task(id: barTouch) {
            // 操作の帯は、触らずにしばらくたつと閉じる
            guard barOpen else { return }
            try? await Task.sleep(nanoseconds: 6_000_000_000)
            if !Task.isCancelled { withAnimation(.easeOut(duration: 0.2)) { barOpen = false } }
        }
    }

    private func start() {
        first.load(DualVideoSource.parse(url1), muted: !sound.audible(first: true))
        second.load(DualVideoSource.parse(url2), muted: !sound.audible(first: false))
    }

    private func applySound() {
        first.setMuted(!sound.audible(first: true))
        second.setMuted(!sound.audible(first: false))
    }

    private func swap() {
        (url1, url2) = (url2, url1)
        start()
    }

    private func leave() {
        first.stop()
        second.stop()
        onExit()
    }

    private func touchBar() {
        barTouch += 1
    }

    // MARK: - 操作の帯

    @ViewBuilder
    private func controls(layout: DualSplitLayout) -> some View {
        if barOpen {
            bar(layout: layout)
                .transition(.opacity)
        } else {
            Button {
                withAnimation(.easeOut(duration: 0.2)) { barOpen = true }
                touchBar()
            } label: {
                Image(systemName: "ellipsis")
                    .font(.system(size: 15, weight: .bold))
                    .foregroundStyle(.white.opacity(0.85))
                    .frame(width: 44, height: 26)
                    .background(.black.opacity(0.55), in: Capsule())
                    .overlay(Capsule().strokeBorder(.white.opacity(0.15), lineWidth: 1))
                    .frame(width: 60, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("操作を出す")
        }
    }

    private func bar(layout: DualSplitLayout) -> some View {
        VStack(spacing: 6) {
            Picker("音", selection: Binding(
                get: { sound },
                set: { new in
                    soundRaw = new.rawValue
                    applySound()
                    touchBar()
                }
            )) {
                ForEach(DualSoundMode.allCases) { mode in
                    Text(mode.label(stacked: layout.stacked)).tag(mode)
                }
            }
            .pickerStyle(.segmented)
            .frame(width: 230)

            HStack(spacing: 14) {
                barButton("arrow.up.arrow.down", label: "2つを入れ替える") { swap(); touchBar() }
                barButton("arrow.clockwise", label: "読み込み直す") { start(); touchBar() }
                barButton("link", label: "URL を変える") {
                    barOpen = false
                    editing = true
                }
                barButton("house.fill", label: "ホームへ戻る") { leave() }
            }
            if sound == .both {
                Text("両方の音を出すと、iOS が片方を止めることがあります")
                    .font(.caption2)
                    .foregroundStyle(.white.opacity(0.75))
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(.white.opacity(0.12), lineWidth: 1)
        )
    }

    private func barButton(_ systemImage: String, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 36, height: 36)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }
}

/// URL を2つ入れる画面。
private struct DualURLEntryView: View {
    @Binding var url1: String
    @Binding var url2: String
    var canCancel: Bool
    var onPlay: () -> Void
    var onCancel: () -> Void
    var onExit: () -> Void

    @FocusState private var focused: Int?

    var body: some View {
        ZStack {
            Color(red: 0.02, green: 0.03, blue: 0.07).ignoresSafeArea()
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    HStack {
                        Text("2画面プレーヤー")
                            .font(.title2.weight(.bold))
                            .foregroundStyle(.white)
                        Spacer()
                        if canCancel {
                            Button("戻る", action: onCancel)
                        } else {
                            Button(action: onExit) {
                                Image(systemName: "house.fill")
                            }
                            .accessibilityLabel("ホームへ戻る")
                        }
                    }
                    .padding(.top, 24)

                    Text("YouTube、Twitch、動画ファイル（mp4・m3u8）の URL を入れると、上下（横持ちでは左右）に並べて同時に流します。音を出すのは片方だけが基本で、真ん中の … から切り替えられます。")
                        .font(.subheadline)
                        .foregroundStyle(.white.opacity(0.75))

                    field(title: "1つ目（上か左）", text: $url1, tag: 1)
                    field(title: "2つ目（下か右）", text: $url2, tag: 2)

                    Button(action: {
                        focused = nil
                        onPlay()
                    }) {
                        Text("再生する")
                            .font(.headline)
                            .foregroundStyle(.white)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 14)
                            .background(
                                LinearGradient(colors: [.red, .orange], startPoint: .leading, endPoint: .trailing),
                                in: RoundedRectangle(cornerRadius: 14, style: .continuous)
                            )
                    }
                    .buttonStyle(.plain)
                    .disabled(DualVideoSource.parse(url1) == nil && DualVideoSource.parse(url2) == nil)
                    .opacity(DualVideoSource.parse(url1) == nil && DualVideoSource.parse(url2) == nil ? 0.4 : 1)
                }
                .frame(maxWidth: 560)
                .frame(maxWidth: .infinity)
                .padding(.horizontal, 24)
                .padding(.bottom, 32)
            }
        }
    }

    private func field(title: String, text: Binding<String>, tag: Int) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.white.opacity(0.9))
            HStack(spacing: 8) {
                TextField("https://", text: text)
                    .keyboardType(.URL)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .submitLabel(tag == 1 ? .next : .go)
                    .focused($focused, equals: tag)
                    .onSubmit {
                        if tag == 1 { focused = 2 } else { focused = nil; onPlay() }
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 11)
                    .background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .foregroundStyle(.white)
                // 貼り付けの確認が出ないよう、iOS 標準の貼り付けボタンを使う
                PasteButton(payloadType: String.self) { strings in
                    if let first = strings.first {
                        text.wrappedValue = first.trimmingCharacters(in: .whitespacesAndNewlines)
                    }
                }
                .labelStyle(.iconOnly)
                .buttonBorderShape(.roundedRectangle(radius: 12))
                .tint(.orange)
                if !text.wrappedValue.isEmpty {
                    Button {
                        text.wrappedValue = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(.white.opacity(0.5))
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("消す")
                }
            }
            if let source = DualVideoSource.parse(text.wrappedValue) {
                Text(source.summary)
                    .font(.caption)
                    .foregroundStyle(.white.opacity(0.6))
            } else if text.wrappedValue.isEmpty {
                Text("空のままなら、こちらは何も流しません")
                    .font(.caption)
                    .foregroundStyle(.white.opacity(0.4))
            }
        }
    }
}
