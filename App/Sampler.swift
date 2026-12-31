import Foundation
import Darwin

/// For the tests, in the simulator only: looks 250 times a second at what the main thread is doing, and says in which
/// functions the time went. (The system's own tool did not finish on the machines the tests run on.)
enum Sampler {
#if targetEnvironment(simulator) && arch(x86_64)
    private static var main: thread_t = 0
    private static var low: UInt = 0, high: UInt = 0
    private static var running = false
    private static let lock = NSLock()
    /// every stack seen, innermost first
    private static var stacks: [[UInt]] = []

    /// Call on the main thread.
    static func start() {
        main = mach_thread_self()
        high = UInt(bitPattern: pthread_get_stackaddr_np(pthread_self()))
        low = high - UInt(pthread_get_stacksize_np(pthread_self()))
        lock.lock(); stacks = []; lock.unlock()
        guard !running else { return }
        running = true
        let t = Thread { look() }
        t.qualityOfService = .userInteractive
        t.start()
    }

    private static func look() {
        let most = 160
        let found = UnsafeMutablePointer<UInt>.allocate(capacity: most)
        let main = self.main, low = self.low, high = self.high
        while running {
            usleep(4000)
            var state = x86_thread_state64_t()
            var size = mach_msg_type_number_t(MemoryLayout<x86_thread_state64_t>.size / MemoryLayout<natural_t>.size)
            var n = 0
            // (nothing here may take memory while the main thread stands still: it could be holding the lock)
            guard thread_suspend(main) == KERN_SUCCESS else { continue }
            let ok = withUnsafeMutablePointer(to: &state) { p in
                p.withMemoryRebound(to: natural_t.self, capacity: Int(size)) { thread_get_state(main, x86_THREAD_STATE64, $0, &size) }
            }
            if ok == KERN_SUCCESS {
                found[0] = UInt(state.__rip); n = 1
                var frame = UInt(state.__rbp)
                while n < most, frame >= low, frame < high - 16, frame & 7 == 0, let p = UnsafePointer<UInt>(bitPattern: frame) {
                    found[n] = p[1]; n += 1
                    guard p[0] > frame else { break }
                    frame = p[0]
                }
            }
            thread_resume(main)
            let s = Array(UnsafeBufferPointer(start: found, count: n))
            lock.lock(); stacks.append(s); lock.unlock()
        }
        found.deallocate()
    }

    /// Stops, and says where the time went: of 1000 parts, with everything a function calls.
    static func stop() -> String {
        running = false
        lock.lock(); let all = stacks; stacks = []; lock.unlock()
        var names: [UInt: String] = [:]
        func name(_ a: UInt) -> String {
            if let n = names[a] { return n }
            var i = Dl_info()
            var s = "?"
            if dladdr(UnsafeRawPointer(bitPattern: a), &i) != 0 {
                let image = i.dli_fname.map { (String(cString: $0) as NSString).lastPathComponent } ?? "?"
                s = image + " " + (i.dli_sname.map { String(cString: $0) } ?? "?")
            }
            names[a] = s
            return s
        }
        var with: [String: Int] = [:], alone: [String: Int] = [:], busy = 0
        for s in all where !s.isEmpty {
            let top = name(s[0])
            if top.contains("mach_msg") { continue } // waiting, not working
            busy += 1
            alone[top, default: 0] += 1
            for n in Set(s.map(name)) { with[n, default: 0] += 1 }
        }
        func list(_ d: [String: Int], _ n: Int) -> String {
            d.sorted { $0.value > $1.value }.prefix(n).map { "\($0.value * 1000 / max(busy, 1)) \($0.key.prefix(110))" }.joined(separator: " ¦ ")
        }
        return "looked \(all.count), at work \(busy) ‖ WITH ¦ \(list(with, 130)) ‖ ALONE ¦ \(list(alone, 35))"
    }
#else
    static func start() {}
    static func stop() -> String { "only in the simulator" }
#endif
}
