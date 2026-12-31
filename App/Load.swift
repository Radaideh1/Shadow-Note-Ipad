import UIKit
import QuartzCore
import ShadowCore

/// How hard the app works the processor: what warms the iPad. Asking costs nothing, so it is only asked when it is shown.
enum Load {
    /// seconds of processor time used since the app started, on all its cores
    static var cpuSeconds: Double {
        var u = rusage()
        guard getrusage(RUSAGE_SELF, &u) == 0 else { return 0 }
        func s(_ t: timeval) -> Double { Double(t.tv_sec) + Double(t.tv_usec) / 1_000_000 }
        return s(u.ru_utime) + s(u.ru_stime)
    }

    /// what the app holds in memory, as iOS counts it (too much and iOS closes the app)
    static var memoryMB: Int {
        var i = task_vm_info_data_t()
        var n = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
        let ok = withUnsafeMutablePointer(to: &i) { p in
            p.withMemoryRebound(to: integer_t.self, capacity: Int(n)) { task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &n) }
        }
        return ok == KERN_SUCCESS ? Int(i.phys_footprint / 1_048_576) : 0
    }

    /// The hotter the iPad, the longer saving and sending wait (writing itself never does).
    static var patience: Double {
        let p = ProcessInfo.processInfo
        let hot: Double
        switch p.thermalState {
        case .nominal: hot = 1
        case .fair: hot = 1.5
        case .serious: hot = 2.5
        case .critical: hot = 4
        @unknown default: hot = 1
        }
        return hot * (p.isLowPowerModeEnabled ? 1.5 : 1)
    }

    private static var since = (time: CACurrentMediaTime(), cpu: 0.0)

    /// Count from when the app last came to the front.
    static func start() {
        since = (CACurrentMediaTime(), cpuSeconds)
        NotificationCenter.default.addObserver(forName: UIApplication.didBecomeActiveNotification, object: nil, queue: .main) { _ in
            since = (CACurrentMediaTime(), cpuSeconds)
        }
    }

    /// For Settings: "4% of one core · 12 min"
    static var use: String {
        let t = max(CACurrentMediaTime() - since.time, 0.1)
        return "\(Int(((cpuSeconds - since.cpu) / t * 100).rounded()))% of one core · last \(max(1, Int(t / 60))) min"
    }

    static var heat: String {
        switch ProcessInfo.processInfo.thermalState {
        case .nominal: return "Normal"
        case .fair: return "A little warm"
        case .serious: return "Hot"
        case .critical: return "Very hot"
        @unknown default: return "Unknown"
        }
    }
}

/// For the tests: writes on the page by itself, as fast as a hand does, and measures the processor time it took.
/// (A test's own drags come seconds apart, so they say nothing about writing.)
final class WriteBench {
    private weak var host: PageCanvasHost?
    private var timer: Timer?
    private var stroke = 0, tick = 0
    private var line = InkWriter(zoom: 1)
    private var cpu = 0.0, main = 0.0
    static let strokes = 40
    /// `-uitest-rounds`: six rounds, with the strokes put on the page together and one by one in turns
    private var round = ProcessInfo.processInfo.arguments.contains("-uitest-rounds") ? 0 : -1
    private static let points = 15, gap = 7

    init(_ host: PageCanvasHost) { self.host = host }

    func start() {
        Perf.reset()
        // first the page at rest, then writing
        let before = Load.cpuSeconds, beforeMain = Perf.threadMs
        DispatchQueue.main.asyncAfter(deadline: .now() + 6) { [self] in
            Perf.note("bench: 6 s at rest, cpu ms", ms: (Load.cpuSeconds - before) * 1000)
            Perf.note("bench: 6 s at rest, main thread ms", ms: Perf.threadMs - beforeMain)
            cpu = Load.cpuSeconds; main = Perf.threadMs
            let t = Timer(timeInterval: 1.0 / 60, repeats: true) { [self] _ in Perf.cost("bench: pen on the main thread") { step() } }
            RunLoop.main.add(t, forMode: .common)
            timer = t
        }
    }

    /// The next round of the same writing, lower on the page.
    private func again() {
        round += 1
        guard round < 6 else { InkTilesView.together = true; Perf.count("bench: rounds done"); return }
        InkTilesView.together = round % 2 == 0
        stroke = 0; tick = 0
        cpu = Load.cpuSeconds; main = Perf.threadMs
        let t = Timer(timeInterval: 1.0 / 60, repeats: true) { [self] _ in step() }
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    private func step() {
        guard let host else { timer?.invalidate(); return }
        if tick == 0 { line = InkWriter(zoom: Double(host.canvas.zoomScale)); Palm.shared.penDown(at: CGPoint(x: 500, y: 500)); host.penBegan() }
        if tick < Self.points {
            let o = host.visibleRect
            let x = o.minX + 80 + CGFloat(stroke % 20) * 22, y = o.minY + 220 + CGFloat(stroke / 20 + max(round, 0) * 2) * 40
            let a = CGFloat(tick) / 3
            line.add(x: Double(x + CGFloat(tick) * 1.2), y: Double(y + sin(a) * 9), t: Double(tick) / 60)
            host.penMoved(line, soon: [])
        } else if tick == Self.points { line.end(); host.penEnded(line); Palm.shared.penUp() }
        tick += 1
        guard tick >= Self.points + Self.gap else { return }
        tick = 0
        stroke += 1
        guard stroke == Self.strokes else { return }
        timer?.invalidate(); timer = nil
        // with the saving that follows
        DispatchQueue.main.asyncAfter(deadline: .now() + 6) { [self] in
            Perf.note("bench: \(Self.strokes) strokes, cpu ms", ms: (Load.cpuSeconds - cpu) * 1000)
            Perf.note("bench: \(Self.strokes) strokes, main thread ms", ms: Perf.threadMs - main)
            Perf.count("bench: done")
            guard round >= 0 else { return }
            Perf.note("round \(round + 1) \(InkTilesView.together ? "together" : "one by one"), cpu ms", ms: (Load.cpuSeconds - cpu) * 1000)
            Perf.note("round \(round + 1) \(InkTilesView.together ? "together" : "one by one"), main ms", ms: Perf.threadMs - main)
            again()
        }
    }
}
