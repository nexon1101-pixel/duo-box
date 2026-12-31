import SwiftUI
import UIKit

/// 折り目の位置を見る、見えない部品。画面いっぱいに背景として置く。
/// duo-remote の FoldWatcher と同じ読み方（iOS 27.1 の reservedRegions）。
/// それより前の iOS や、折り目のない画面では nil のまま。
struct DualFoldWatcher: UIViewRepresentable {
    @Binding var fold: CGRect?

    func makeUIView(context: Context) -> DualFoldProbeView {
        let view = DualFoldProbeView()
        view.onChange = { new in if fold != new { fold = new } }
        return view
    }

    func updateUIView(_ uiView: DualFoldProbeView, context: Context) {
        uiView.onChange = { new in if fold != new { fold = new } }
    }
}

final class DualFoldProbeView: UIView {
    var onChange: ((CGRect?) -> Void)?
    private var fold: CGRect?

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        backgroundColor = .clear
        if #available(iOS 27.1, *) {
            // 開き具合が変わると折り目の有効・無効も変わるので、読み直す合図にする
            addInteraction(UIHingeInteraction { [weak self] _, _ in
                self?.setNeedsUpdateConstraints()
            })
        }
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override class var requiresConstraintBasedLayout: Bool { true }

    // UIKit は、updateConstraints() の中で読んだ reservedRegions を覚えていて、
    // 折り目が動いたときに、もう一度 updateConstraints() を呼ぶ
    override func updateConstraints() {
        readRegions()
        super.updateConstraints()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        setNeedsUpdateConstraints()
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        setNeedsUpdateConstraints()
    }

    private func readRegions() {
        var found: CGRect?
        if #available(iOS 27.1, *) {
            found = reservedRegions(kind: .division).first(where: { $0.isActive })?.frame
        }
        guard found != fold else { return }
        fold = found
        DispatchQueue.main.async { [weak self] in
            self?.onChange?(found)
        }
    }
}

/// 2つの画面の置き場所を決める。
/// 折り目が取れれば、折り目を境に分ける（横に走る折り目なら上下、縦なら左右）。
/// 取れなければ、縦長なら上下、横長なら左右に半分ずつ。
struct DualSplitLayout: Equatable {
    var first: CGRect
    var second: CGRect
    /// 上下に分けているか（false なら左右）
    var stacked: Bool
    /// 操作ボタンを置く、境目の中心
    var seam: CGPoint

    static func make(size: CGSize, fold: CGRect?) -> DualSplitLayout {
        let bounds = CGRect(origin: .zero, size: size)
        if let fold, bounds.intersects(fold) {
            if fold.width >= fold.height {
                let top = max(0, fold.minY), bottom = min(size.height, fold.maxY)
                if top > size.height * 0.2 && bottom < size.height * 0.8 {
                    return DualSplitLayout(
                        first: CGRect(x: 0, y: 0, width: size.width, height: top),
                        second: CGRect(x: 0, y: bottom, width: size.width, height: size.height - bottom),
                        stacked: true,
                        seam: CGPoint(x: size.width / 2, y: (top + bottom) / 2)
                    )
                }
            } else {
                let left = max(0, fold.minX), right = min(size.width, fold.maxX)
                if left > size.width * 0.2 && right < size.width * 0.8 {
                    return DualSplitLayout(
                        first: CGRect(x: 0, y: 0, width: left, height: size.height),
                        second: CGRect(x: right, y: 0, width: size.width - right, height: size.height),
                        stacked: false,
                        seam: CGPoint(x: (left + right) / 2, y: size.height / 2)
                    )
                }
            }
        }
        if size.height >= size.width {
            let half = size.height / 2
            return DualSplitLayout(
                first: CGRect(x: 0, y: 0, width: size.width, height: half),
                second: CGRect(x: 0, y: half, width: size.width, height: size.height - half),
                stacked: true,
                seam: CGPoint(x: size.width / 2, y: half)
            )
        }
        let half = size.width / 2
        return DualSplitLayout(
            first: CGRect(x: 0, y: 0, width: half, height: size.height),
            second: CGRect(x: half, y: 0, width: size.width - half, height: size.height),
            stacked: false,
            seam: CGPoint(x: half, y: size.height / 2)
        )
    }
}
