import AppKit
import SwiftUI
import UniformTypeIdentifiers
import ConfigKit

// MARK: - General

struct GeneralSettingsView: View {
    @ObservedObject var controller: DockmanController

    var body: some View {
        Form {
            Section("Startup") {
                Toggle("Start at Login", isOn: Binding(
                    get: { controller.isLoginItemEnabled },
                    set: { _ in controller.toggleLaunchAtLogin() }))
            }
            Section {
                Picker("Mode", selection: Binding(
                    get: { controller.config.global.mode ?? .addOn },
                    set: { controller.setMode($0) })) {
                    Text("Replace and sync").tag(DockmanMode.replace)
                    Text("Keep my Dock").tag(DockmanMode.addOn)
                }
                .pickerStyle(.radioGroup)
            } header: {
                Text("Your Mac's Dock")
            } footer: {
                Text(controller.config.global.mode == .replace
                     ? "Dockman hides the macOS Dock and shows its own Dock with the same apps, kept in sync. Quitting Dockman brings the macOS Dock back."
                     : "The macOS Dock stays as it is. Dockman shows only the Docks you create.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section("Accessibility") {
                let a = controller.config.global.access
                Picker("Running Indicator", selection: Binding(
                    get: { a.indicator }, set: { v in controller.setAccess { $0.indicator = v } })) {
                    Text("Dot").tag(AccessPrefs.Indicator.dot)
                    Text("Bar").tag(AccessPrefs.Indicator.bar)
                    Text("Ring").tag(AccessPrefs.Indicator.ring)
                    Text("None").tag(AccessPrefs.Indicator.none)
                }
                .help("Running and frontmost apps differ by shape, not only colour")
                Picker("Label Font", selection: Binding(
                    get: { a.labelFont }, set: { v in controller.setAccess { $0.labelFont = v } })) {
                    Text("SF Pro").tag(AccessPrefs.LabelFont.system)
                    Text("Rounded").tag(AccessPrefs.LabelFont.rounded)
                    Text("Serif").tag(AccessPrefs.LabelFont.serif)
                    Text("Mono").tag(AccessPrefs.LabelFont.mono)
                }
                .pickerStyle(.segmented)
                Toggle("Bold labels", isOn: Binding(
                    get: { a.labelBold }, set: { v in controller.setAccess { $0.labelBold = v } }))
                Toggle("High contrast", isOn: Binding(
                    get: { a.highContrast }, set: { v in controller.setAccess { $0.highContrast = v } }))
                    .help("Solid labels and outlined docks. Also on automatically with macOS Increase Contrast.")
                VStack(alignment: .leading) {
                    LabeledContent("Label Size", value: "\(Int(a.labelSize)) pt")
                    Slider(value: Binding(get: { a.labelSize }, set: { v in controller.setAccess { $0.labelSize = v } }),
                           in: 11...24, step: 1)
                }
                Toggle("Big targets (icons at least 64 px)", isOn: Binding(
                    get: { a.bigTargets }, set: { v in controller.setAccess { $0.bigTargets = v } }))
                Toggle("Sounds for launch, drop and remove", isOn: Binding(
                    get: { a.sounds }, set: { v in controller.setAccess { $0.sounds = v } }))
                Toggle("Dwell to click", isOn: Binding(
                    get: { a.dwellClick }, set: { v in controller.setAccess { $0.dwellClick = v } }))
                    .help("Open an icon by resting the pointer on it")
                if a.dwellClick {
                    VStack(alignment: .leading) {
                        LabeledContent("Dwell Time", value: String(format: "%.1f s", a.dwellDelay))
                        Slider(value: Binding(get: { a.dwellDelay }, set: { v in controller.setAccess { $0.dwellDelay = v } }),
                               in: 0.4...4, step: 0.1)
                    }
                }
            }
            Section("Keyboard") {
                ForEach(ShortcutPrefs.Name.allCases, id: \.self) { ShortcutRecorder(name: $0, controller: controller) }
                Toggle("⌃⌘1–9 open the Dock's icons", isOn: Binding(
                    get: { controller.config.global.shortcuts.openItems },
                    set: { controller.setOpenItemShortcuts($0) }))
                    .help("Opens the 1st–9th icon of the Dock under the pointer, like clicking it")
                Text("After Navigate docks: ← → move, Return opens, Space shows the menu, Tab goes to the next Dock, Esc leaves. Switch windows: keep holding the keys; add ⇧ to go back.")
                    .font(.caption).foregroundStyle(.secondary)
                LabeledContent("Show/hide a dock", value: "⌃⌥1–9 (set per dock)")
            }
            Section {
                ForEach(TapAction.allCases, id: \.self) { action in
                    Picker(action.title, selection: Binding(
                        get: { controller.config.global.shortcuts.tap(for: action) },
                        set: { controller.setModifierTap($0, for: action) })) {
                        Text("None").tag(ModifierTap?.none)
                        ForEach(ModifierTap.allCases, id: \.self) { Text($0.title).tag(ModifierTap?.some($0)) }
                    }
                }
            } header: {
                Text("Double-Tap a Modifier")
            } footer: {
                let used = Set(TapAction.allCases.compactMap { controller.config.global.shortcuts.tap(for: $0) })
                let clash = used.contains(.fn) || used.contains(.leftControl) || used.contains(.rightControl)
                Text("Needs Accessibility permission. Turn it on in System Settings ▸ Privacy & Security ▸ Accessibility."
                     + (clash ? " fn and Control double taps can also start macOS Dictation, and fn can open the emoji picker; "
                        + "change those in System Settings ▸ Keyboard if both fire." : ""))
                    .font(.caption).foregroundStyle(.secondary)
            }
            AppShortcutsSection(controller: controller)
            TraySettingsSection()
            WorkspaceSettingsSection()
            BrowserTabsSettingsSection()
            DimSettingsSection()
            TiledResizeSettingsSection()
            SnapLayoutsSettingsSection()
            SyncSettingsSection()
            UserScriptsSettingsSection()
            NotchShelfSettingsSection()
            Section("Docks") {
                HStack {
                    Button("Add Left Dock") { controller.newDock(on: .left) }
                    Button("Add Right Dock") { controller.newDock(on: .right) }
                }
                .help("A vertical dock on that edge of every desktop. Change its apps and screens in its own settings.")
                Button("Add Dock on Current Desktop") { controller.newDockHere() }
                Button("Add Copy of the macOS Dock") { controller.newSystemDockCopy() }
                    .help("A dock that mirrors your built-in Dock. Choose which screens it appears on in its settings.")
                HStack {
                    Button("Export Docks…") { exportDocks() }
                    Button("Import Docks…") { importDocks() }
                }
                Text("Import replaces your current docks with the ones in the file.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            PreviewCostSection()
            Section("About") {
                LabeledContent("Version", value: appVersion())
                LabeledContent("Scripting", value: "dockman://toggle?dock=Name")
            }
        }
        .formStyle(.grouped)
        .navigationTitle("General")
    }

    private func exportDocks() {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.json]
        panel.nameFieldStringValue = "Dockman Docks.json"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do { try controller.exportDocks(to: url) } catch { NSAlert(error: error).runModal() }
    }

    private func importDocks() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try controller.importDocks(from: url)
        } catch {
            let alert = NSAlert()
            alert.messageText = "Couldn't import docks"
            alert.informativeText = "That file isn't a Dockman export. Your docks were not changed."
            alert.runModal()
        }
    }

    private func appVersion() -> String {
        let v = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "?"
        let b = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "?"
        return "\(v) (\(b))"
    }
}

// MARK: - App shortcuts

/// Per-app "open app" shortcuts, plus suggestions for the apps you bring forward most.
struct AppShortcutsSection: View {
    @ObservedObject var controller: DockmanController
    @ObservedObject private var stats = LaunchStats.shared

    var body: some View {
        let prefs = controller.config.global.shortcuts
        Section {
            ForEach(prefs.appShortcuts.keys.sorted { ShortcutPrefs.appName($0) < ShortcutPrefs.appName($1) }, id: \.self) {
                ShortcutRecorder(appPath: $0, controller: controller)
            }
            Button("Add App Shortcut…") { addApp() }
            let suggested = stats.suggestions(for: prefs)
            if !suggested.isEmpty {
                Text("Suggested").font(.caption.bold()).foregroundStyle(.secondary)
                ForEach(suggested, id: \.path) { s in
                    LabeledContent {
                        HStack(spacing: 6) {
                            Text(s.shortcut.display).monospacedDigit()
                            Button("Use") { controller.setAppShortcut(s.path, s.shortcut) }
                                .accessibilityLabel("Use \(s.shortcut.display) for \(ShortcutPrefs.appName(s.path))")
                            Button("Dismiss") { stats.dismiss(s.path) }
                                .accessibilityLabel("Dismiss suggestion for \(ShortcutPrefs.appName(s.path))")
                        }
                    } label: { AppLabel(path: s.path) }
                }
            }
        } header: {
            Text("App Shortcuts")
        } footer: {
            Text("A shortcut opens its app, or hides it when it is already in front. Suggestions come from the apps you use most, counted on this Mac only.")
                .font(.caption).foregroundStyle(.secondary)
        }
    }

    private func addApp() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.application]
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        guard panel.runModal() == .OK, let path = panel.url?.path else { return }
        let prefs = controller.config.global.shortcuts
        guard prefs.appShortcuts[path] == nil else { return }
        // Start with a free proposal; the row's recorder changes it.
        if let s = ShortcutSuggestions.propose(for: path, in: prefs) { controller.setAppShortcut(path, s) } else { NSSound.beep() }
    }
}
