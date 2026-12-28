import MetricKit
import SwiftUI
import UIKit

/// Finds out why the app closed by itself. What was going on (which kind of thing was done, how much memory) is kept
/// in a small file on this iPad, and iOS hands over its own report the next time the app starts. Nothing of your
/// notes is in it and nothing is sent: Settings shows it, and you can share it.
final class CrashLog: NSObject, MXMetricManagerSubscriber {
    static let shared = CrashLog()

    private struct Session: Codable {
        var version = ""
        var started = Date()
        /// on screen (iOS always tells the app before it goes away; if it did not, the app stopped by itself)
        var inUse = false
        var memory = 0
        var warnings = 0
        var steps: [String] = []
    }

    private var now = Session()
    private let queue = DispatchQueue(label: "shadow-note.crashlog", qos: .utility)
    private var dir: URL?
    private var pending = false
    private static let clock: DateFormatter = { let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "HH:mm:ss"; return f }()
    private static let day: DateFormatter = { let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "yyyy-MM-dd HH:mm"; return f }()

    func start() {
        guard dir == nil, let root = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first else { return }
        let d = root.appendingPathComponent("closed-by-itself", isDirectory: true)
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        dir = d
        let file = d.appendingPathComponent("session.json")
        if let data = try? Data(contentsOf: file), let last = try? JSONDecoder().decode(Session.self, from: data), last.inUse {
            let text = "The app closed by itself.\nVersion \(last.version), started \(Self.day.string(from: last.started))\nMemory \(last.memory) MB, \(last.warnings) memory warnings\n"
                + last.steps.joined(separator: "\n")
            keep(text, name: "app")
        }
        now.version = (Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String) ?? ""
        now.version += " on iPadOS " + UIDevice.current.systemVersion
        let c = NotificationCenter.default
        c.addObserver(self, selector: #selector(active), name: UIApplication.didBecomeActiveNotification, object: nil)
        for n in [UIApplication.willResignActiveNotification, UIApplication.didEnterBackgroundNotification, UIApplication.willTerminateNotification] {
            c.addObserver(self, selector: #selector(away), name: n, object: nil)
        }
        c.addObserver(self, selector: #selector(shortOfMemory), name: UIApplication.didReceiveMemoryWarningNotification, object: nil)
        MXMetricManager.shared.add(self)
    }

    @objc private func active() { now.inUse = true; step("in use") }
    // (written before iOS may stop the app)
    @objc private func away() { now.inUse = false; write(wait: true) }
    @objc private func shortOfMemory() { now.warnings += 1; step("iPadOS is short of memory") }

    /// Something was done (main thread): "page opened". Never what is written in it.
    func step(_ s: String) {
        now.steps.append("\(Self.clock.string(from: Date()))  \(s)")
        if now.steps.count > 25 { now.steps.removeFirst(now.steps.count - 25) }
        // many steps in a row are written together
        guard !pending else { return }
        pending = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [self] in pending = false; write(wait: false) }
    }

    private func write(wait: Bool) {
        guard let dir else { return }
        now.memory = Load.memoryMB
        let s = now
        let work = { _ = try? JSONEncoder().encode(s).write(to: dir.appendingPathComponent("session.json"), options: .atomic) }
        if wait { queue.sync(execute: work) } else { queue.async(execute: work) }
    }

    /// iOS's own report, with the place in the code.
    func didReceive(_ payloads: [MXDiagnosticPayload]) {
        for p in payloads {
            for c in p.crashDiagnostics ?? [] {
                let head = "iPadOS report: signal \(c.signal?.stringValue ?? "?"), exception \(c.exceptionType?.stringValue ?? "?"), \(c.terminationReason ?? ""), build \(c.applicationVersion)\n"
                keep(head + (String(data: c.jsonRepresentation(), encoding: .utf8) ?? ""), name: "ios")
            }
        }
    }

    func didReceive(_ payloads: [MXMetricPayload]) {
        for p in payloads {
            guard let e = p.applicationExitMetrics?.foregroundExitData else { continue }
            let memory = e.cumulativeMemoryResourceLimitExitCount, bad = e.cumulativeBadAccessExitCount,
                abnormal = e.cumulativeAbnormalExitCount, slow = e.cumulativeAppWatchdogExitCount, wrong = e.cumulativeIllegalInstructionExitCount
            guard memory + bad + abnormal + slow + wrong > 0 else { continue }
            keep("iPadOS counted, up to \(Self.day.string(from: p.timeStampEnd)): too much memory \(memory), bad access \(bad), stopped by an error \(abnormal + wrong), not answering \(slow)", name: "count")
        }
    }

    private func keep(_ text: String, name: String) {
        guard let dir else { return }
        let stamp = Int(Date().timeIntervalSince1970 * 1000)
        try? Data((Self.day.string(from: Date()) + "\n" + text).utf8).write(to: dir.appendingPathComponent("\(stamp)-\(name).txt"), options: .atomic)
        for old in files().dropLast(12) { try? FileManager.default.removeItem(at: old) }
    }

    private func files() -> [URL] {
        guard let dir else { return [] }
        return ((try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? [])
            .filter { $0.pathExtension == "txt" }.sorted { $0.lastPathComponent < $1.lastPathComponent }
    }

    /// All reports, newest first (nil: there are none).
    var report: String? {
        let all = files().reversed().compactMap { try? String(contentsOf: $0, encoding: .utf8) }
        return all.isEmpty ? nil : all.joined(separator: "\n\n----------\n\n")
    }

    func clear() { for f in files() { try? FileManager.default.removeItem(at: f) } }
}

/// In Settings: the reports, to share.
struct CrashLogSection: View {
    @State private var report = CrashLog.shared.report

    var body: some View {
        Section {
            if let report {
                ShareLink(item: report, preview: SharePreview("Shadow Note report")) { Label("Share the report", systemImage: "square.and.arrow.up") }
                Button("Delete the report", role: .destructive) { CrashLog.shared.clear(); self.report = nil }
            } else {
                LabeledContent("Reports", value: "None")
            }
        } header: {
            Text("If the app closed by itself")
        } footer: {
            Text("What the app was doing and how much memory it used, never what is in your notes. It stays on this iPad until you share it.")
        }
    }
}
