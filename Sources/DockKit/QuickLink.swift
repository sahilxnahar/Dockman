import AppKit
import ConfigKit

/// Quicklinks: an `.openURL` action whose value holds `{query}` asks for text, then opens the URL with it.
public enum QuickLink {
    public static let placeholder = "{query}"

    public static func isQuickLink(_ action: DockAction) -> Bool {
        action.kind == .openURL && action.value.contains(placeholder)
    }

    /// RFC 3986 unreserved characters only, so `&`, `=`, `#`, `/` or `:` in the text can't reshape the URL.
    static let unreserved = CharacterSet(charactersIn:
        "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")

    /// `template` with `query` percent-encoded into every `{query}`. Nil for empty text, an unparsable
    /// result, or a scheme the template itself doesn't start with (so the text can never pick `file:`).
    public static func fill(_ template: String, query: String) -> URL? {
        let text = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, let encoded = text.addingPercentEncoding(withAllowedCharacters: unreserved) else { return nil }
        let template = template.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: template.replacingOccurrences(of: placeholder, with: encoded)),
              let scheme = url.scheme?.lowercased(), !scheme.isEmpty,
              template.lowercased().hasPrefix(scheme + ":") else { return nil }
        return url
    }
}

/// The small text prompt a Quicklink shows above its icon: Return submits, Esc cancels.
final class QuickLinkPrompt: NSStackView, NSTextFieldDelegate {
    private let field = NSTextField()
    private let onSubmit: (String) -> Void
    private let onCancel: () -> Void

    init(title: String, onSubmit: @escaping (String) -> Void, onCancel: @escaping () -> Void) {
        self.onSubmit = onSubmit
        self.onCancel = onCancel
        super.init(frame: .zero)
        orientation = .vertical
        alignment = .leading
        spacing = 6
        edgeInsets = NSEdgeInsets(top: 10, left: 12, bottom: 12, right: 12)
        let label = NSTextField(labelWithString: title)
        label.font = .boldSystemFont(ofSize: NSFont.systemFontSize)
        field.placeholderString = "Type, then press Return"
        field.setAccessibilityLabel(title)
        field.delegate = self
        field.widthAnchor.constraint(equalToConstant: 240).isActive = true
        addArrangedSubview(label)
        addArrangedSubview(field)
    }

    required init?(coder: NSCoder) { nil }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        window?.makeFirstResponder(field)
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        switch selector {
        case #selector(NSResponder.insertNewline(_:)): onSubmit(field.stringValue); return true
        case #selector(NSResponder.cancelOperation(_:)): onCancel(); return true
        default: return false
        }
    }
}
