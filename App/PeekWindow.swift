import UIKit
import ShadowCore

/// A small window over the page that shows another part of it (the formulas you wrote above, while you solve
/// something below). The frame on the page says which part: drag it by its pointer. The window can be moved, made
/// bigger or smaller, and what is in it can be dragged and pinched. It only shows: nothing is written in it.
final class PeekWindow: UIView, UIGestureRecognizerDelegate {
    /// the middle of what it shows, in page units
    private(set) var spot: CGPoint
    /// points for one page unit
    private(set) var zoom: CGFloat
    /// it shows another place now
    var onMove: (() -> Void)?
    /// the finger is off: its place is worth keeping
    var onSettled: (() -> Void)?
    var onClose: (() -> Void)?
    /// show what is on the screen now
    var onHere: (() -> Void)?

    static let head: CGFloat = 40
    private static let least = CGSize(width: 150, height: 150)

    private let round = UIView(), glass = UIView(), board = UIView(), bar = UIView(), grip = UIImageView()
    private let paper = PaperView()
    private let pens = InkTilesView()
    private var page = CGSize.zero
    private var start = CGRect.zero
    private var laidOut = CGSize.zero

    init(spot: CGPoint, zoom: CGFloat) {
        self.spot = spot
        self.zoom = zoom
        super.init(frame: .zero)
        layer.shadowColor = UIColor.black.cgColor
        layer.shadowOpacity = 0.4
        layer.shadowRadius = 12
        layer.shadowOffset = CGSize(width: 0, height: 4)
        round.layer.cornerRadius = 12
        round.layer.borderWidth = 1.5
        round.clipsToBounds = true
        addSubview(round)
        glass.clipsToBounds = true
        round.addSubview(glass)
        board.layer.anchorPoint = .zero
        board.isUserInteractionEnabled = false
        glass.addSubview(board)
        paper.layer.anchorPoint = .zero
        board.addSubview(paper)
        board.addSubview(pens)

        round.addSubview(bar)
        let lines = UIImageView(image: UIImage(systemName: "line.3.horizontal"))
        lines.contentMode = .center
        lines.tag = 1
        bar.addSubview(lines)
        bar.addSubview(button("scope", "Show this place") { [weak self] in self?.onHere?() })
        bar.addSubview(button("xmark", "Close small window") { [weak self] in self?.onClose?() })
        grip.image = UIImage(systemName: "arrow.up.left.and.arrow.down.right", withConfiguration: UIImage.SymbolConfiguration(pointSize: 12, weight: .bold))
        grip.contentMode = .center
        grip.layer.cornerRadius = 10
        grip.isUserInteractionEnabled = true
        grip.isAccessibilityElement = true
        grip.accessibilityLabel = "Size of small window"
        grip.accessibilityIdentifier = "peekGrip"
        round.addSubview(grip)
        bar.isAccessibilityElement = false
        lines.isAccessibilityElement = true
        lines.accessibilityLabel = "Move small window"
        lines.accessibilityIdentifier = "peekBar"
        accessibilityIdentifier = "peekWindow"

        gesture(UIPanGestureRecognizer(target: self, action: #selector(moved(_:))), on: bar)
        gesture(UIPanGestureRecognizer(target: self, action: #selector(sized(_:))), on: grip)
        gesture(UIPanGestureRecognizer(target: self, action: #selector(dragged(_:))), on: glass)
        gesture(UIPinchGestureRecognizer(target: self, action: #selector(pinched(_:))), on: glass)
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    private func gesture(_ g: UIGestureRecognizer, on v: UIView) { g.delegate = self; v.addGestureRecognizer(g) }

    private func button(_ symbol: String, _ label: String, _ act: @escaping () -> Void) -> UIButton {
        var c = UIButton.Configuration.plain()
        c.image = UIImage(systemName: symbol, withConfiguration: UIImage.SymbolConfiguration(pointSize: 15, weight: .semibold))
        c.contentInsets = .zero
        let b = UIButton(configuration: c, primaryAction: UIAction { _ in act() })
        b.accessibilityLabel = label
        PressLook.add(to: b)
        return b
    }

    // MARK: what it shows

    func show(_ doc: Doc, geometry g: PageGeometry, store: FileStore, head: PaperView.Head?) {
        page = CGSize(width: g.width, height: g.height)
        board.bounds = CGRect(origin: .zero, size: page)
        pens.frame = CGRect(origin: .zero, size: page)
        paper.build(doc: doc, geometry: g, store: store)
        paper.head = head
        look(settled: true)
    }

    func setHead(_ h: PaperView.Head?) { paper.head = h }

    func setInk(pens p: [InkMark], highlights h: [InkMark], auto: CGColor) {
        paper.highlights.set(h, auto: auto)
        pens.set(p, auto: auto)
    }

    func stop() { paper.pdf.stop() }

    func trim() { paper.pdf.trim(visible: area); pens.trim(); paper.highlights.trim() }

    /// The part of the page in it (page units).
    var area: CGRect {
        let w = glass.bounds.width / zoom, h = glass.bounds.height / zoom
        return CGRect(x: spot.x - w / 2, y: spot.y - h / 2, width: w, height: h)
    }

    func go(to p: CGPoint, settled: Bool) {
        spot = CGPoint(x: min(max(p.x, 0), page.width), y: min(max(p.y, 0), page.height))
        look(settled: settled)
        onMove?()
        if settled { onSettled?() }
    }

    private func look(settled: Bool) {
        guard glass.bounds.width > 1, page.width > 0 else { return }
        let a = area
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        board.transform = CGAffineTransform(scaleX: zoom, y: zoom)
        board.layer.position = CGPoint(x: -a.minX * zoom, y: -a.minY * zoom)
        CATransaction.commit()
        pens.look(at: a, zoom: zoom, settled: settled)
        paper.highlights.look(at: a, zoom: zoom, settled: settled)
        if !paper.pdf.pages.isEmpty { paper.pdf.update(visible: a, zoom: zoom, scale: window?.screen.scale ?? 2, settled: settled) }
        if settled { paper.setZoom(zoom, visible: a) }
    }

    // MARK: its place on the screen

    override func layoutSubviews() {
        super.layoutSubviews()
        round.frame = bounds
        round.backgroundColor = .paneNow
        round.layer.borderColor = UIColor.accentNow.cgColor
        layer.shadowPath = UIBezierPath(roundedRect: bounds, cornerRadius: 12).cgPath
        bar.frame = CGRect(x: 0, y: 0, width: bounds.width, height: Self.head)
        for (i, v) in bar.subviews.enumerated() {
            v.tintColor = v.tag == 1 ? UIColor.inkNow.withAlphaComponent(0.6) : .inkNow
            (v as? UIButton)?.configuration?.baseForegroundColor = .inkNow
            // the lines in the middle, one button at each end
            v.frame = i == 0 ? CGRect(x: 44, y: 0, width: max(0, bounds.width - 88), height: Self.head)
                : CGRect(x: i == 1 ? 0 : bounds.width - 44, y: 0, width: 44, height: Self.head)
        }
        glass.frame = CGRect(x: 0, y: Self.head, width: bounds.width, height: max(0, bounds.height - Self.head))
        glass.backgroundColor = PageTheme.desk
        grip.frame = CGRect(x: bounds.width - 44, y: bounds.height - 44, width: 44, height: 44)
        grip.tintColor = .accentNow
        if bounds.size != laidOut { laidOut = bounds.size; look(settled: true); onMove?() }
    }

    /// Never lost beside the page.
    func keepInside(_ b: CGRect) {
        let w = min(max(frame.width, Self.least.width), max(Self.least.width, b.width - 16))
        let h = min(max(frame.height, Self.least.height), max(Self.least.height, b.height - 16))
        let f = CGRect(x: min(max(frame.minX, 8), max(8, b.width - w - 8)), y: min(max(frame.minY, 8), max(8, b.height - h - 8)), width: w, height: h)
        if f != frame { frame = f }
    }

    @objc private func moved(_ g: UIPanGestureRecognizer) {
        guard let up = superview else { return }
        if g.state == .began { start = frame }
        let t = g.translation(in: up)
        frame.origin = CGPoint(x: start.minX + t.x, y: start.minY + t.y)
        keepInside(up.bounds)
        if g.state == .ended || g.state == .cancelled { onSettled?() }
    }

    @objc private func sized(_ g: UIPanGestureRecognizer) {
        guard let up = superview else { return }
        if g.state == .began { start = frame }
        let t = g.translation(in: up)
        frame.size = CGSize(width: min(max(start.width + t.x, Self.least.width), up.bounds.width - start.minX - 8),
                            height: min(max(start.height + t.y, Self.least.height), up.bounds.height - start.minY - 8))
        if g.state == .ended || g.state == .cancelled { onSettled?() }
    }

    @objc private func dragged(_ g: UIPanGestureRecognizer) {
        let t = g.translation(in: glass), done = g.state == .ended || g.state == .cancelled
        g.setTranslation(.zero, in: glass)
        go(to: CGPoint(x: spot.x - t.x / zoom, y: spot.y - t.y / zoom), settled: done)
    }

    @objc private func pinched(_ g: UIPinchGestureRecognizer) {
        zoom = min(max(zoom * g.scale, 0.25), 4)
        g.scale = 1
        go(to: spot, settled: g.state == .ended || g.state == .cancelled)
    }

    /// The hand that holds the pen does not move it.
    func gestureRecognizer(_ g: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        !(touch.view is UIButton) && Palm.shared.mayMove(touch)
    }

    func gestureRecognizer(_ g: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool {
        g.view === glass && other.view === glass
    }
}

/// The frame on the page around what the small window shows, with the pointer you drag it by. Everywhere else the
/// touches go to the page, so you can write inside the frame.
final class PeekPointer: UIView, UIGestureRecognizerDelegate {
    var onDrag: ((CGPoint, Bool) -> Void)?
    private let outline = CAShapeLayer()
    private let knob = UIImageView()

    override init(frame: CGRect) {
        super.init(frame: frame)
        outline.fillColor = nil
        outline.lineWidth = 2
        outline.lineDashPattern = [7, 5]
        layer.addSublayer(outline)
        knob.image = UIImage(systemName: "scope", withConfiguration: UIImage.SymbolConfiguration(pointSize: 18, weight: .bold))
        knob.contentMode = .center
        knob.tintColor = .white
        knob.bounds = CGRect(x: 0, y: 0, width: 36, height: 36)
        knob.layer.cornerRadius = 18
        knob.layer.borderWidth = 2
        knob.layer.borderColor = UIColor.white.cgColor
        knob.isAccessibilityElement = true
        knob.accessibilityLabel = "What the small window shows"
        knob.accessibilityIdentifier = "peekPointer"
        addSubview(knob)
        let g = UIPanGestureRecognizer(target: self, action: #selector(dragged(_:)))
        g.maximumNumberOfTouches = 1
        g.delegate = self
        addGestureRecognizer(g)
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    /// `r`: the part shown, on this screen.
    func place(_ r: CGRect) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        outline.strokeColor = UIColor.accentNow.cgColor
        outline.path = CGPath(roundedRect: r, cornerWidth: min(6, r.width / 2), cornerHeight: min(6, r.height / 2), transform: nil)
        knob.backgroundColor = .accentNow
        knob.center = r.origin
        CATransaction.commit()
    }

    override func point(inside p: CGPoint, with event: UIEvent?) -> Bool { hypot(p.x - knob.center.x, p.y - knob.center.y) < 26 }

    func gestureRecognizer(_ g: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool { Palm.shared.mayMove(touch) }

    @objc private func dragged(_ g: UIPanGestureRecognizer) {
        let t = g.translation(in: self)
        g.setTranslation(.zero, in: self)
        onDrag?(t, g.state == .ended || g.state == .cancelled)
    }
}

extension PageCanvasHost {
    /// Where it was, for each page of this session, and its frame on the screen.
    private static var places: [String: (spot: CGPoint, zoom: CGFloat)] = [:]
    private static let frameKey = "peek.frame"

    func setPeek(_ on: Bool) {
        guard on != wantsPeek else { return }
        wantsPeek = on
        if on { layoutPeek() } else { closePeek() }
    }

    func closePeek() {
        peekAgain?.cancel(); peekAgain = nil
        peek?.stop()
        peek?.removeFromSuperview(); peek = nil
        peekPointer?.removeFromSuperview(); peekPointer = nil
    }

    /// Opens it once the page is there, and keeps the frame on the page while you scroll and zoom.
    func layoutPeek() {
        guard wantsPeek, pageReady, bounds.width > 10 else { return }
        if peek == nil { openPeek() }
        guard let w = peek else { return }
        raisePeek()
        w.keepInside(bounds)
        placePointer()
    }

    private func placePointer() {
        guard let w = peek, let p = peekPointer else { return }
        let a = w.area, z = canvas.zoomScale
        let o = screenPoint(Double(a.minX), Double(a.minY))
        p.place(CGRect(x: o.x, y: o.y, width: a.width * z, height: a.height * z))
    }

    private func openPeek() {
        guard let id = pageId else { return }
        let r = visibleRect, was = Self.places[id]
        let w = PeekWindow(spot: was?.spot ?? CGPoint(x: r.midX, y: r.midY), zoom: was?.zoom ?? min(max(canvas.zoomScale, 0.25), 4))
        let p = PeekPointer(frame: bounds)
        p.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        addSubview(p)
        addSubview(w)
        peek = w
        peekPointer = p
        if let s = UserDefaults.standard.string(forKey: Self.frameKey) { w.frame = NSCoder.cgRect(for: s) }
        else { w.frame = CGRect(x: bounds.width - 300 - 16, y: 16, width: 300, height: 300) }
        w.keepInside(bounds)
        w.layoutIfNeeded()
        w.onMove = { [weak self] in self?.placePointer() }
        w.onSettled = { [weak self, weak w] in
            guard let self, let w, self.pageId == id else { return }
            Self.places[id] = (w.spot, w.zoom)
            UserDefaults.standard.set(NSCoder.string(for: w.frame), forKey: Self.frameKey)
        }
        w.onClose = { [weak self] in self?.editor?.peekSide = nil }
        w.onHere = { [weak self, weak w] in
            guard let self else { return }
            let r = self.visibleRect
            w?.go(to: CGPoint(x: r.midX, y: r.midY), settled: true)
        }
        p.onDrag = { [weak self, weak w] t, done in
            guard let self, let w else { return }
            let z = max(self.canvas.zoomScale, 0.01)
            w.go(to: CGPoint(x: w.spot.x + t.x / z, y: w.spot.y + t.y / z), settled: done)
        }
        fillPeek()
    }

    /// The whole page again: text, pictures or the paper changed.
    func fillPeek() {
        peekAgain?.cancel(); peekAgain = nil
        guard let w = peek else { return }
        showInPeek(w)
        inkInPeek(ink)
    }

    func inkInPeek(_ marks: [InkMark]) {
        peek?.setInk(pens: marks.filter { !$0.highlighter }, highlights: marks.filter(\.highlighter), auto: auto.cgColor)
    }

    /// The page was changed or saved. Writing only changes the ink, which goes there by itself.
    func peekSaw(_ old: Doc?) {
        guard peek != nil, let new = doc else { return }
        if let old, old.id == new.id, old.blocks == new.blocks, old.images == new.images, old.paper == new.paper, old.pdfs == new.pdfs { return }
        peekAgain?.cancel()
        let w = DispatchWorkItem { [weak self] in self?.fillPeek() }
        peekAgain = w
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2, execute: w)
    }
}

/// A short light on a button that was pressed, so you see that it was.
enum PressLook {
    static func add(to b: UIButton) {
        b.layer.cornerRadius = 9
        b.addAction(UIAction { [weak b] _ in
            b?.layer.removeAllAnimations()
            b?.backgroundColor = UIColor.accentNow.withAlphaComponent(0.4)
            b?.transform = CGAffineTransform(scaleX: 0.88, y: 0.88)
        }, for: .touchDown)
        b.addAction(UIAction { [weak b] _ in
            UIView.animate(withDuration: 0.3, delay: 0.08, options: [.allowUserInteraction, .beginFromCurrentState]) {
                b?.backgroundColor = .clear
                b?.transform = .identity
            }
        }, for: [.touchUpInside, .touchUpOutside, .touchCancel, .touchDragExit])
    }
}
