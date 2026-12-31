import UIKit
import UIKit.UIGestureRecognizerSubclass
import ShadowCore

/// The page on screen: it scrolls and zooms, nothing more. The paper and the ink lie on `board`, in page units, and
/// the whole board is scaled at once.
final class InkCanvas: UIScrollView {
    let board = UIView()
    weak var watch: PalmWatch?

    /// Every page has its own Undo: with the window's, one for both pages of a split view, Undo could change the
    /// other page, and steps of a page that was closed stayed in it and pointed at nothing.
    private let steps = UndoManager()
    override var undoManager: UndoManager? { steps }

    /// three fingers undo in iOS, and a resting hand is easily taken for them; Undo is in the ribbon
    override var editingInteractionConfiguration: UIEditingInteractionConfiguration { .none }
    override func canPerformAction(_ action: Selector, withSender sender: Any?) -> Bool { false }

    override init(frame: CGRect) {
        super.init(frame: frame)
        board.isUserInteractionEnabled = false
        addSubview(board)
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    /// The board's size in page units.
    func setBoard(_ size: CGSize) {
        guard board.bounds.size != size else { return }
        let z = zoomScale
        if z != 1 { zoomScale = 1 }
        board.frame = CGRect(origin: .zero, size: size)
        contentSize = size
        if z != 1 { zoomScale = z }
    }

    /// The page does not scroll or zoom by the hand that holds the pen.
    override func gestureRecognizerShouldBegin(_ g: UIGestureRecognizer) -> Bool {
        if g === panGestureRecognizer || g === pinchGestureRecognizer,
           !Palm.shared.mayMove(self, by: g, radius: { [weak watch] in watch?.radius(at: $0) ?? 0 }) { return false }
        return super.gestureRecognizerShouldBegin(g)
    }
}

/// Tells when a finger or the pen comes down, and takes nothing.
final class TouchDownRecognizer: UIGestureRecognizer {
    var onDown: (() -> Void)?

    convenience init() {
        self.init(target: nil, action: nil)
        delaysTouchesBegan = false
        delaysTouchesEnded = false
        cancelsTouchesInView = false
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        onDown?()
        state = .failed
    }

    override func shouldBeRequiredToFail(by other: UIGestureRecognizer) -> Bool { false }
    override func canBePrevented(by other: UIGestureRecognizer) -> Bool { false }
    override func canPrevent(_ other: UIGestureRecognizer) -> Bool { false }
}
