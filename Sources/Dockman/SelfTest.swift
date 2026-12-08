import AppKit
import SwiftUI
import ConfigKit
import DockKit

/// `dockman --selftest <outdir>`: renders feature views off screen into PNGs and runs the pure
/// logic checks, then exits 0 (all pass) or 1. None of the normal startup runs: no Docks, no
/// hiding the macOS Dock, no hot keys, monitors, status item or prompts, and no window is ever
/// ordered on screen, so it can run beside the user's live Dockman.
@MainActor
enum SelfTest {
    static func runIfRequested() {
        let args = CommandLine.arguments
        guard let i = args.firstIndex(of: "--selftest") else { return }
        let path = args.indices.contains(i + 1) ? args[i + 1] : "build/selftest"
        exit(run(outDir: URL(fileURLWithPath: path, isDirectory: true)) ? 0 : 1)
    }

    static func run(outDir: URL) -> Bool {
        NSApplication.shared.setActivationPolicy(.prohibited)   // never a Dock icon, menu or activation
        let started = Date()
        do {
            try FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)
        } catch {
            FileHandle.standardError.write(Data("selftest: can't create \(outDir.path): \(error)\n".utf8))
            return false
        }
        var checks = DockSelfTest.checks()
        var render = DockSelfTest.renderAll(into: outDir)
        renderSettings(into: outDir, &render)
        checks += render.checks
        checks.append(.init("Finished within 10 s", Date().timeIntervalSince(started) < 10,
                            String(format: "%.2f s", Date().timeIntervalSince(started))))
        write(checks: checks, render: render, to: outDir)
        return checks.allSatisfy(\.pass)
    }

    /// SwiftUI pages, hosted in NSHostingView over a controller with an empty, throwaway config
    /// (never started, so it registers nothing and saves nowhere the live app reads).
    private static func renderSettings(into dir: URL, _ r: inout DockSelfTest.RenderResult) {
        let store = ConfigStore(directory: dir.appendingPathComponent(".fixture-config", isDirectory: true))
        let controller = DockmanController(store: store)
        keep = controller   // never deinit mid-run
        for dark in [false, true] {
            let suffix = dark ? "dark" : "light"
            let gallery = NSHostingView(rootView: ThemeGallery(controller: controller, dockID: UUID(), appearance: Appearance())
                .frame(width: 440).padding(16))
            DockSelfTest.snapshot(gallery, size: gallery.fittingSize, dark: dark, name: "theme-gallery-\(suffix)", in: dir, result: &r)
            let general = NSHostingView(rootView: GeneralSettingsView(controller: controller).frame(width: 560, height: 900))
            DockSelfTest.snapshot(general, size: NSSize(width: 560, height: 900), dark: dark, name: "settings-general-\(suffix)", in: dir, result: &r)
        }
    }
    private static var keep: DockmanController?

    private static func write(checks: [DockSelfTest.Check], render: DockSelfTest.RenderResult, to dir: URL) {
        let failed = checks.filter { !$0.pass }.count
        var text = checks.map { "\($0.pass ? "PASS" : "FAIL")  \($0.name)\($0.detail.isEmpty ? "" : "  [\($0.detail)]")" }
        text.append("")
        text.append("\(checks.count - failed) passed, \(failed) failed")
        text.append("Images (\(render.images.count)): " + render.images.joined(separator: ", "))
        if !render.skipped.isEmpty { text.append("Not rendered: " + render.skipped.joined(separator: "; ")) }
        try? (text.joined(separator: "\n") + "\n").write(to: dir.appendingPathComponent("report.txt"), atomically: true, encoding: .utf8)
        let json: [String: Any] = [
            "passed": checks.count - failed, "failed": failed,
            "checks": checks.map { ["name": $0.name, "pass": $0.pass, "detail": $0.detail] as [String: Any] },
            "images": render.images, "skipped": render.skipped,
        ]
        if let data = try? JSONSerialization.data(withJSONObject: json, options: [.prettyPrinted, .sortedKeys]) {
            try? data.write(to: dir.appendingPathComponent("report.json"))
        }
    }
}
