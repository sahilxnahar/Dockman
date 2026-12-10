import AppKit
import SwiftUI
import UniformTypeIdentifiers
import ConfigKit
import DockKit

enum SettingsTab: Hashable {
    case general
    case dock(UUID)
}

extension Color {
    init?(dockHex hex: String) {
        guard let ns = NSColor(hex: hex) else { return nil }
        self = Color(nsColor: ns)
    }
}

// MARK: - Root

// Local patch: @State is a SwiftUI macro whose plugin ships only with full Xcode, not the
// Command Line Tools, so the selected tab lives in a plain ObservableObject instead.
final class SettingsTabModel: ObservableObject {
    static let shared = SettingsTabModel()
    @Published var selection: SettingsTab = .general
    /// Which group of a Dock's settings is showing; kept when switching Docks.
    @Published var page: DockPage = .items
    /// Settings search text; non-empty swaps the sidebar for matching sections.
    @Published var query = ""
}

/// A Dock's settings, split so each view holds one job instead of one long scroll.
enum DockPage: String, CaseIterable, Hashable {
    case items = "Items", appearance = "Appearance", behavior = "Behavior", placement = "Placement"
}

struct SettingsRootView: View {
    @ObservedObject var controller: DockmanController
    @ObservedObject private var tab = SettingsTabModel.shared
    private var selection: SettingsTab { tab.selection }

    var body: some View {
        NavigationSplitView {
            List(selection: $tab.selection) {
                if !tab.query.isEmpty { SettingsSearchResults(controller: controller, tab: tab) } else {
                Section("Docks") {
                    ForEach(controller.config.docks) { dock in
                        Label(dock.name, systemImage: dock.enabled ? "rectangle.stack.fill" : "rectangle.stack")
                            .tag(SettingsTab.dock(dock.id))
                    }
                }
                Section {
                    Label("General", systemImage: "gearshape").tag(SettingsTab.general)
                }
                }
            }
            .searchable(text: $tab.query, placement: .sidebar, prompt: "Search settings")
            .navigationSplitViewColumnWidth(min: 180, ideal: 200)
            .toolbar {
                Menu {
                    Button("New Left Dock") { controller.newDock(on: .left) }
                    Button("New Right Dock") { controller.newDock(on: .right) }
                    Divider()
                    Button("New Floating Dock") { controller.newDockHere() }
                    Menu("New Floating Dock From") {
                        ForEach(DockTemplate.allCases, id: \.self) { t in Button(t.title) { controller.newDockHere(template: t) } }
                    }
                } label: { Image(systemName: "plus") }
                .help("Add a dock: on the left or right edge of every desktop, or on this desktop")
            }
        } detail: {
            switch selection {
            case .general:
                GeneralSettingsView(controller: controller)
            case .dock(let id):
                if controller.config.docks.contains(where: { $0.id == id }) {
                    DockSettingsView(controller: controller, dockID: id)
                } else {
                    ContentUnavailableViewCompat(text: "Dock removed")
                }
            }
        }
        .frame(minWidth: 660, minHeight: 500)
    }
}

// MARK: - Per-dock

struct DockSettingsView: View {
    @ObservedObject var controller: DockmanController
    @ObservedObject private var tab = SettingsTabModel.shared
    let dockID: UUID

    var body: some View {
        if let dock = controller.dock(dockID) {
            Form {
                Section {
                    TextField("Name", text: Binding(
                        get: { dock.name }, set: { controller.renameDock(dockID, $0) }))
                    Toggle("Show this Dock", isOn: Binding(
                        get: { dock.enabled }, set: { controller.setEnabled(dockID, $0) }))
                    Picker("Settings", selection: $tab.page) {
                        ForEach(DockPage.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                }

                if tab.page == .behavior {
                Section("When It Shows") {
                    Toggle("Sync with the macOS Dock", isOn: Binding(
                        get: { dock.mirrorsSystemDock }, set: { controller.setMirrorsSystemDock(dockID, $0) }))
                        .help("Keep this Dock's apps the same as the macOS Dock's, both ways")
                    focusMenu(dock)
                    appTriggerMenu(dock)
                }

                Section("Behavior") {
                    Toggle("Auto-hide", isOn: Binding(
                        get: { dock.behavior.autoHide }, set: { controller.setAutoHide(dockID, $0) }))
                        .disabled(dock.appearance.floating)
                        .help(dock.appearance.floating ? "Floating docks don't auto-hide" : "Slide away until the cursor reaches the screen edge")
                    if dock.behavior.autoHide && !dock.appearance.floating {
                        VStack(alignment: .leading) {
                            LabeledContent("Reveal Delay", value: String(format: "%.2f s", dock.behavior.revealDelay))
                            Slider(value: Binding(
                                get: { dock.behavior.revealDelay },
                                set: { controller.setRevealDelay(dockID, $0) }), in: 0...1, step: 0.05)
                        }
                        .help("How long the cursor rests at the edge before the dock appears")
                        Picker("Hide", selection: Binding(
                            get: { dock.behavior.hiding.mode },
                            set: { m in controller.setHiding(dockID) { $0.mode = m } })) {
                            Text("Always").tag(HidePrefs.Mode.always)
                            Text("When a window touches it").tag(HidePrefs.Mode.anyWindow)
                            Text("When the front app's window touches it").tag(HidePrefs.Mode.focusedApp)
                            Text("When a full-size window touches it").tag(HidePrefs.Mode.maximized)
                        }
                        .help("Always: hidden until the cursor reaches the edge. The others keep the Dock showing until a window gets in its way.")
                        VStack(alignment: .leading) {
                            LabeledContent("Hide Delay", value: String(format: "%.2f s", dock.behavior.hiding.hideDelay))
                            Slider(value: Binding(
                                get: { dock.behavior.hiding.hideDelay },
                                set: { d in controller.setHiding(dockID) { $0.hideDelay = d } }), in: HidePrefs.hideDelayRange, step: 0.05)
                        }
                        .help("How long the dock waits after the cursor leaves before it hides")
                        Toggle("Push against the edge to show", isOn: Binding(
                            get: { dock.behavior.hiding.pressure },
                            set: { on in controller.setHiding(dockID) { $0.pressure = on } }))
                            .help("The dock appears only when you push past the screen edge, so moving to another display doesn't show it")
                        Picker("Reveal from Corner", selection: Binding(
                            get: { dock.behavior.hiding.revealCorner },
                            set: { v in controller.setHiding(dockID) { $0.revealCorner = v } })) {
                            ForEach(HidePrefs.RevealCorner.allCases, id: \.self) { Text($0.title).tag($0) }
                        }
                        .help("Moving the pointer into this corner of the display also shows the dock")
                    }
                    Toggle("Collapsed to a button", isOn: Binding(
                        get: { dock.behavior.collapsed }, set: { controller.setCollapsed(dockID, $0) }))
                    Picker("Show/Hide Shortcut", selection: Binding(
                        get: { dock.behavior.hotkeyDigit ?? 0 },
                        set: { controller.setHotkey(dockID, $0 == 0 ? nil : $0) })) {
                        Text("None").tag(0)
                        ForEach(1...9, id: \.self) { Text("⌃⌥\($0)").tag($0) }
                    }
                    DockExtrasRows(controller: controller, dockID: dockID, dock: dock)
                    Toggle("Summon windows to this screen", isOn: Binding(
                        get: { dock.behavior.summonWindows }, set: { controller.setSummonWindows(dockID, $0) }))
                    Toggle("Show over fullscreen apps", isOn: Binding(
                        get: { dock.behavior.showOverFullscreen }, set: { controller.setShowOverFullscreen(dockID, $0) }))
                }

                taskbarSection(dock)

                Section {
                    HStack {
                        Button("Duplicate Dock") {
                            if let id = controller.duplicateDock(dockID) { SettingsTabModel.shared.selection = .dock(id) }
                        }
                        Spacer()
                        Button("Delete Dock", role: .destructive) { controller.deleteDock(dockID) }
                    }
                }
                }

                if tab.page == .placement {

                Section {
                    PlacementPicker(controller: controller, dockID: dockID)
                        .id(dockID)  // rebuild the NSView so onCommit captures the newly selected Dock
                } header: {
                    Text("Monitors & Desktops")
                } footer: {
                    Text("Changes apply immediately. Hovering a monitor flashes its number on the real screen.")
                        .font(.caption).foregroundStyle(.secondary)
                }

                Section("Layout") {
                    Picker("Position", selection: Binding(
                        get: { dock.appearance.edge }, set: { controller.setEdge(dockID, $0) })) {
                        Text("Bottom").tag(Appearance.Edge.bottom)
                        Text("Top").tag(Appearance.Edge.top)
                        Text("Left").tag(Appearance.Edge.left)
                        Text("Right").tag(Appearance.Edge.right)
                    }
                    .pickerStyle(.segmented)
                    Picker("Alignment", selection: Binding(
                        get: { dock.appearance.alignment }, set: { controller.setAlignment(dockID, $0) })) {
                        let vertical = dock.appearance.edge.isVertical
                        Text(vertical ? "Top" : "Left").tag(Appearance.Alignment.start)
                        Text("Center").tag(Appearance.Alignment.center)
                        Text(vertical ? "Bottom" : "Right").tag(Appearance.Alignment.end)
                    }
                    .pickerStyle(.segmented)
                    .disabled(dock.appearance.floating)
                    Toggle("Floating island (drag anywhere)", isOn: Binding(
                        get: { dock.appearance.floating }, set: { controller.setFloating(dockID, $0) }))
                        .help("Drag the dock's background to move it. Position still sets row vs column and which side labels open.")
                    Toggle("Keep behind windows", isOn: Binding(
                        get: { dock.behavior.extras.behindWindows }, set: { controller.setBehindWindows(dockID, $0) }))
                        .disabled(!dock.appearance.floating)
                        .help("Sit on the desktop like a widget: app windows cover the dock instead of the dock covering them")
                    Stepper(value: Binding(get: { dock.appearance.rows }, set: { controller.setRows(dockID, $0) }), in: 1...4) {
                        LabeledContent(dock.appearance.edge.isVertical ? "Columns" : "Rows", value: "\(dock.appearance.rows)")
                    }
                    .help("Wrap items into several rows instead of one long bar (turns magnification off)")
                    VStack(alignment: .leading) {
                        LabeledContent("Margin", value: "\(Int(dock.appearance.padding)) px")
                        Slider(value: Binding(
                            get: { dock.appearance.padding },
                            set: { controller.setPadding(dockID, $0) }), in: 0...32, step: 2)
                    }
                    .help("Space between the icons and the edge of the bar")
                    VStack(alignment: .leading) {
                        LabeledContent("Screen Edge Gap", value: "\(Int(dock.appearance.edgeGap)) px")
                        Slider(value: Binding(
                            get: { dock.appearance.edgeGap },
                            set: { controller.setEdgeGap(dockID, $0) }), in: 0...64, step: 2)
                    }
                    .help("Distance between the bar and the edge of the screen (0 = flush)")
                    Toggle("Lock layout", isOn: Binding(
                        get: { dock.appearance.locked }, set: { controller.setLocked(dockID, $0) }))
                        .help("Stops items being dragged out of order and a floating dock being moved")
                }
                }

                if tab.page == .appearance {
                    AppearanceSettingsSections(controller: controller, dockID: dockID, dock: dock)
                }

                if tab.page == .items {
                Section {
                    List {
                        ForEach(Array(dock.items.enumerated()), id: \.offset) { index, item in
                            ItemRow(item: item) {
                                controller.removeItems(dockID, at: IndexSet(integer: index))
                            }
                        }
                        .onMove { from, to in controller.moveItems(dockID, from: from, to: to) }
                    }
                    .frame(minHeight: 120, idealHeight: CGFloat(dock.items.count) * 28 + 16, maxHeight: 240)
                    HStack {
                        Menu {
                            Button("App, File, or Folder…") { browseAndAddItems() }
                            Button("App Folder…") { browseAndAddItems(appFolder: true) }
                                .help("Several apps behind one icon, with Open All and Quit All")
                            Divider()
                            Button("Separator") { controller.appendItem(dockID, .separator) }
                            Button("Spacer") { controller.appendItem(dockID, .spacer(points: 24)) }
                            Divider()
                            Button("Running Apps") { controller.appendItem(dockID, .runningAppsZone) }
                                .disabled(dock.items.contains(.runningAppsZone))
                            Divider()
                            ForEach(WidgetKind.allCases, id: \.self) { kind in
                                Button(kind.displayName) { controller.appendItem(dockID, .widget(kind)) }
                                    .disabled(dock.items.contains(.widget(kind)))
                            }
                        } label: {
                            Label("Add Item", systemImage: "plus")
                        }
                        .fixedSize()
                        Spacer()
                    }
                } header: {
                    Text("Items")
                } footer: {
                    Text(dock.mirrorsSystemDock
                         ? "Synced with the macOS Dock: apps you add, remove or reorder here change there too."
                         : "Drag to reorder. You can also drag icons on the Dock itself, drop files from Finder onto it, and right-click items there for more.")
                        .font(.caption).foregroundStyle(.secondary)
                }
                }
            }
            .formStyle(.grouped)
            .navigationTitle(dock.name)
        }
    }

    /// Open-panel flow for "Add Item ▸ App, File, or Folder…". Apps become app
    /// items, other folders become folder stacks, files become file items —
    /// the same classification as dropping from Finder.
    /// `appFolder`: the chosen apps become one app folder instead of separate items.
    private func browseAndAddItems(appFolder: Bool = false) {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = !appFolder
        panel.allowsMultipleSelection = true
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        panel.message = appFolder ? "Choose two or more apps for the new app folder."
            : "Choose apps, files, or folders to add to this dock."
        if appFolder { panel.allowedContentTypes = [.application] }
        panel.prompt = "Add to Dock"
        // treatsFilePackagesAsDirectories stays false so .app bundles select whole.
        let finish: (NSApplication.ModalResponse) -> Void = { response in
            guard response == .OK else { return }
            if appFolder {
                DockItemOps.group(name: "Apps", apps: panel.urls.map(\.path)).map { controller.appendItem(dockID, $0) }
                return
            }
            for url in panel.urls {
                controller.appendItem(dockID, DockItemOps.item(forDroppedPath: url.path))
            }
        }
        if let window = NSApp.keyWindow {
            panel.beginSheetModal(for: window, completionHandler: finish)
        } else {
            finish(panel.runModal())
        }
    }
}

/// The spatial monitor/desktop picker (docs/09), embedded in Settings. The same
/// component the menu-bar popover uses, in `embedded` chrome: it commits each
/// change immediately, and hovering a monitor flashes the identify overlay on
/// the matching physical screen.
private struct PlacementPicker: NSViewRepresentable {
    @ObservedObject var controller: DockmanController
    let dockID: UUID

    final class Coordinator {
        let identify = IdentifyOverlay()
        /// Last binding we committed — used to tell our own updates apart from
        /// external ones (menu-bar picker, orphan re-pin), so reconfiguring
        /// doesn't fight the user mid-interaction.
        var lastCommitted: ConfigKit.Binding?
        deinit { identify.hideAll() }
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> MonitorSpacePicker {
        let picker = MonitorSpacePicker(frame: .zero)
        picker.embedded = true
        picker.onCommit = { binding in
            context.coordinator.lastCommitted = binding
            controller.setBinding(dockID, binding)
        }
        picker.onHoverMonitor = { uuid in
            context.coordinator.identify.show(uuid: uuid, monitors: Monitors.current())
        }
        configure(picker, coordinator: context.coordinator)
        return picker
    }

    func updateNSView(_ picker: MonitorSpacePicker, context: Context) {
        guard let dock = controller.dock(dockID) else { return }
        // Reconfigure only when the binding changed somewhere *else*.
        if context.coordinator.lastCommitted != dock.binding {
            configure(picker, coordinator: context.coordinator)
        }
    }

    static func dismantleNSView(_ picker: MonitorSpacePicker, coordinator: Coordinator) {
        coordinator.identify.hideAll()
    }

    private func configure(_ picker: MonitorSpacePicker, coordinator: Coordinator) {
        guard let dock = controller.dock(dockID) else { return }
        let topology = controller.monitor.topology
        picker.configure(dockName: dock.name,
                         topology: topology,
                         monitors: Monitors.current(),
                         currentBinding: dock.binding,
                         activeSpaceID: topology.displays.first?.currentSpace?.id)
        coordinator.lastCommitted = dock.binding
    }
}

/// One row in the per-dock Items editor: icon, name, and a remove button.
private struct ItemRow: View {
    let item: DockItem
    let onRemove: () -> Void

    var body: some View {
        HStack(spacing: 8) {
            icon.frame(width: 20, height: 20)
            Text(label)
            Spacer()
            Button(action: onRemove) {
                Image(systemName: "minus.circle.fill").foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
            .help("Remove from dock")
            .accessibilityLabel("Remove \(label)")
        }
        .contentShape(Rectangle())
    }

    @ViewBuilder private var icon: some View {
        switch item {
        case .app(let path, _), .file(let path, _), .folder(let path, _, _):
            Image(nsImage: NSWorkspace.shared.icon(forFile: path)).resizable()
        case .separator:
            Image(systemName: "poweron").foregroundStyle(.secondary)
        case .spacer:
            Image(systemName: "arrow.left.and.right").foregroundStyle(.secondary)
        case .action(let action) where action.kind == .launchApp && action.symbol == nil:
            Image(nsImage: NSWorkspace.shared.icon(forFile: action.value)).resizable()
        case .action(let action):
            Image(systemName: action.symbol ?? "bolt.circle.fill")
        case .runningAppsZone:
            Image(systemName: "circle.dashed").foregroundStyle(.secondary)
        case .widget(let kind):
            Image(systemName: kind.symbol)
        case .appGroup:
            Image(systemName: "square.grid.2x2")
        }
    }

    private var label: String {
        switch item {
        case .app(let path, let label), .file(let path, let label):
            return label ?? (path as NSString).lastPathComponent.replacingOccurrences(of: ".app", with: "")
        case .folder(let path, let label, _):
            return label ?? (path as NSString).lastPathComponent
        case .separator:
            return "Separator"
        case .spacer(let points):
            return "Spacer (\(Int(points)) pt)"
        case .action(let action) where action.kind == .launchApp:
            let args = (action.arguments ?? []).joined(separator: " ")
            let name = action.label ?? ((action.value as NSString).lastPathComponent as NSString).deletingPathExtension
            return args.isEmpty ? "\(name) (copy)" : "\(name) (\(args))"
        case .action(let action) where QuickLink.isQuickLink(action):
            return "\(action.label ?? action.value) (Quicklink, asks for text)"
        case .action(let action):
            return action.label ?? action.value
        case .runningAppsZone:
            return "Running Apps"
        case .widget(let kind):
            return kind.displayName
        case .appGroup(let name, let apps):
            return "\(name) (\(apps.count) apps)"
        }
    }
}

/// Tiny fallback so we don't depend on macOS 14-only ContentUnavailableView.
private struct ContentUnavailableViewCompat: View {
    let text: String
    var body: some View {
        Text(text).foregroundStyle(.secondary).frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

// MARK: - Hosting window

final class SettingsWindowController {
    static let identifier = NSUserInterfaceItemIdentifier("dockman.settings")
    private var window: NSWindow?

    func show(controller: DockmanController, dockID: UUID? = nil) {
        if let dockID { SettingsTabModel.shared.selection = .dock(dockID) }
        if window == nil {
            let hosting = NSHostingController(rootView: SettingsRootView(controller: controller))
            let w = NSWindow(contentViewController: hosting)
            w.title = "Dockman Settings"
            w.identifier = SettingsWindowController.identifier
            w.styleMask = [.titled, .closable, .miniaturizable, .resizable]
            w.setContentSize(NSSize(width: 700, height: 540))
            w.isReleasedWhenClosed = false
            w.center()
            window = w
        }
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }
}
