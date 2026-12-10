import AppKit
import ConfigKit

/// The card a tool widget opens into: on a press and hold, or a click for the widgets with no quick job.
extension WidgetTools {
    static func card(for kind: WidgetKind, close: @escaping () -> Void) -> NSView? {
        typealias Row = WidgetPopovers.ActionRow
        switch kind {
        case .timer:
            let presets = [5, 10, 25, 45, 60].map { m in Row(title: "\(m) minutes", symbol: "timer") { Countdown.set(minutes: m) } }
            return WidgetPopovers.list(title: "Timer", rows: [
                Live(.timer, size: 28) { Countdown.text },
                Row(title: "Start or pause", symbol: "playpause") { Countdown.toggle() },
                Row(title: "Reset", symbol: "arrow.counterclockwise") { Countdown.reset() },
            ] + presets)
        case .keepAwake:
            let options: [(String, Int?)] = [("Until I turn it off", 0), ("For 30 minutes", 30), ("For 1 hour", 60),
                                             ("For 2 hours", 120), ("Turn off", nil)]
            return WidgetPopovers.list(title: "Keep Awake", rows: [Live(.keepAwake) { keepAwakeStatus }]
                + options.map { name, minutes in Row(title: name, symbol: minutes == nil ? "moon" : "cup.and.saucer") {
                    KeepAwake.set(minutes: minutes); close()
                } })
        case .micCamera:
            MicCamera.refresh()
            return WidgetPopovers.list(title: "Mic & Camera", rows: [
                Live(.micCamera) { "Microphone: " + (MicCamera.micInUse ? "in use" : "not in use") },
                Live(.micCamera) { "Camera: " + (MicCamera.cameraInUse ? "in use" : "not in use") },
                Row(title: "Which apps may use them…", symbol: "hand.raised") {
                    NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone")!)
                    close()
                },
            ])
        case .nowPlaying:
            NowPlaying.refresh()
            return WidgetPopovers.list(title: "Now Playing", rows: [
                Live(.nowPlaying) { NowPlaying.current.map { $0.title + ($0.artist.isEmpty ? "" : " — \($0.artist)") } ?? "Nothing playing" },
                Row(title: "Previous", symbol: "backward.fill") { NowPlaying.send(.previous) },
                Row(title: "Play or pause", symbol: "playpause.fill") { NowPlaying.send(.playPause) },
                Row(title: "Next", symbol: "forward.fill") { NowPlaying.send(.next) },
            ])
        case .colorPicker:
            let recent = ColorPick.recent.map { hex in
                let row = Row(title: hex, symbol: nil, help: "Copy \(hex)") { WidgetTools.copy(hex); close() }
                row.image = swatch(hex)
                return row
            }
            return WidgetPopovers.list(title: "Color Picker", rows: [
                Row(title: "Pick a colour on screen", symbol: "eyedropper") { close(); ColorPick.sample() },
            ] + (recent.isEmpty ? [WidgetPopovers.note("Colours you pick are copied as hex and listed here.")] : recent))
        case .calculator:
            return WidgetPopovers.list(title: "Calculator", rows: [CalculatorField()])
        default:
            return nil
        }
    }

    private static var keepAwakeStatus: String {
        guard KeepAwake.isOn else { return "Off: your Mac sleeps as usual" }
        guard let end = KeepAwake.endsAt else { return "On until you turn it off" }
        return "On until " + DateFormatter.localizedString(from: end, dateStyle: .none, timeStyle: .short)
    }

    private static func swatch(_ hex: String) -> NSImage {
        NSImage(size: NSSize(width: 14, height: 14), flipped: false) { rect in
            (NSColor(hex: hex) ?? .clear).setFill()
            NSBezierPath(roundedRect: rect.insetBy(dx: 1, dy: 1), xRadius: 3, yRadius: 3).fill()
            return true
        }
    }

    /// A label that follows one widget's changes while the card is open.
    final class Live: NSTextField {
        private var token: NSObjectProtocol?
        convenience init(_ kind: WidgetKind, size: CGFloat = 13, _ text: @escaping () -> String) {
            self.init(labelWithString: text())
            font = .monospacedDigitSystemFont(ofSize: size, weight: size > 13 ? .medium : .regular)
            token = DockWidgets.observe(kind) { [weak self] in self?.stringValue = text() }
        }
        deinit { token.map(NotificationCenter.default.removeObserver) }
    }

    /// Type a sum and press Return; the answer replaces it and is copied.
    final class CalculatorField: NSStackView {
        private let field = NSTextField()
        private let result = NSTextField(labelWithString: "Try 12 × 4 + 10%")

        init() {
            super.init(frame: .zero)
            orientation = .vertical
            alignment = .leading
            field.placeholderString = "Type a sum, then press Return"
            field.font = .monospacedDigitSystemFont(ofSize: 15, weight: .regular)
            field.widthAnchor.constraint(equalToConstant: 296).isActive = true
            field.target = self
            field.action = #selector(calculate)
            result.textColor = .secondaryLabelColor
            result.font = .monospacedDigitSystemFont(ofSize: 13, weight: .regular)
            addArrangedSubview(field)
            addArrangedSubview(result)
        }
        required init?(coder: NSCoder) { fatalError() }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            window?.makeFirstResponder(field)
        }

        @objc private func calculate() {
            let text = field.stringValue.trimmingCharacters(in: .whitespaces)
            guard !text.isEmpty else { return }
            guard let value = Calc.evaluate(text) else { result.stringValue = "Can't work that out"; NSSound.beep(); return }
            let answer = Calc.format(value)
            result.stringValue = "\(text) = \(answer)  ·  copied"
            field.stringValue = answer
            WidgetTools.copy(answer)
        }
    }
}
