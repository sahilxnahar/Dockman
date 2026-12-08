import SwiftUI
import DockKit

/// What window previews cost: Dockman's memory and CPU, and the window pictures it holds.
/// Measured once a second, and only while this section is on screen.
struct PreviewCostSection: View {
    @State private var memory: Int64?
    @State private var cpu: Double?
    @State private var cached = PreviewCacheStats(sizes: [])
    @State private var shown = PreviewCacheStats(sizes: [])
    @State private var refreshing = false
    @State private var meter = CPUMeter()
    @State private var timer: Timer?

    var body: some View {
        Section {
            LabeledContent("Dockman Memory", value: memory.map(Self.bytes) ?? "unavailable")
            LabeledContent("Dockman CPU (last 5 s)", value: CPUMeter.format(percent: cpu))
            LabeledContent("Kept window pictures", value: "\(cached.count), about \(Self.bytes(cached.bytes))")
            LabeledContent("Preview thumbnails on screen",
                           value: "\(shown.count), about \(Self.bytes(shown.bytes))" + (refreshing ? ", live" : ""))
            Button("Clear Preview Cache") {
                MacDockExtras.clearThumbnails()
                sample()
            }
            .disabled(cached.count == 0)
        } header: {
            Text("Window Previews")
        } footer: {
            Text("Memory is what Activity Monitor shows for Dockman. Clearing keeps minimized windows' pictures, which can't be taken again.")
                .font(.caption).foregroundStyle(.secondary)
        }
        .onAppear(perform: start)
        .onDisappear(perform: stop)
    }

    private func start() {
        stop()
        sample()
        let t = Timer(timeInterval: 1, repeats: true) { _ in
            MainActor.assumeIsolated {
                // The Settings window is reused, so onDisappear/onAppear may not fire on close and reopen:
                // keep the timer and sample only while the window is on screen.
                if NSApp.windows.first(where: { $0.identifier == SettingsWindowController.identifier })?.isVisible == true { sample() }
            }
        }
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    private func stop() {
        timer?.invalidate()
        timer = nil
        meter = CPUMeter()
    }

    private func sample() {
        memory = ProcessUsage.footprint()
        cpu = meter.add(cpu: ProcessUsage.cpuSeconds(), wall: ProcessInfo.processInfo.systemUptime)
        cached = MacDockExtras.thumbnailStats
        let live = WindowPreview.shared.liveStats
        shown = live.tiles
        refreshing = live.refreshing
    }

    static func bytes(_ n: Int64) -> String { ByteCountFormatter.string(fromByteCount: n, countStyle: .memory) }
}
