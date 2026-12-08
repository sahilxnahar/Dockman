import AppKit
import ApplicationServices

/// Accessibility lists only the current desktop's windows, but every window still has an
/// Accessibility element. This finds the one for a window-server id on another desktop
/// through two private HIServices calls bound at run time
/// (if a macOS update removes them, lookups return nil and callers fall back to activating the app).
enum RemoteWindows {
    private typealias CreateFn = @convention(c) (CFData) -> Unmanaged<AXUIElement>?
    private typealias GetWindowFn = @convention(c) (AXUIElement, UnsafeMutablePointer<CGWindowID>) -> AXError

    private static let image = dlopen(nil, RTLD_NOW)
    private static let create = dlsym(image, "_AXUIElementCreateWithRemoteToken").map { unsafeBitCast($0, to: CreateFn.self) }
    private static let getWindow = dlsym(image, "_AXUIElementGetWindow").map { unsafeBitCast($0, to: GetWindowFn.self) }

    /// The window-server id of an Accessibility window element, or nil.
    static func windowID(of el: AXUIElement) -> CGWindowID? {
        var wid: CGWindowID = 0
        return getWindow?(el, &wid) == .success && wid != 0 ? wid : nil
    }

    /// A remote element token: the app's pid, a zero, the 'coco' marker, then the element id.
    static func token(pid: pid_t, elementID: UInt64) -> Data {
        var data = Data()
        withUnsafeBytes(of: pid.littleEndian) { data.append(contentsOf: $0) }
        withUnsafeBytes(of: Int32(0)) { data.append(contentsOf: $0) }
        withUnsafeBytes(of: Int32(0x636f_636f).littleEndian) { data.append(contentsOf: $0) }
        withUnsafeBytes(of: elementID.littleEndian) { data.append(contentsOf: $0) }
        return data
    }

    /// The window element of `windowID` in the app `pid`, or nil. Call off the main thread:
    /// it may try up to `maxID` element ids. A hung app stops the search at the first timeout.
    static func element(pid: pid_t, windowID: CGWindowID, maxID: UInt64 = 1000) -> AXUIElement? {
        guard let create, let getWindow else { return nil }
        for id in 0..<maxID {
            guard let el = create(token(pid: pid, elementID: id) as CFData)?.takeRetainedValue() else { continue }
            AXUIElementSetMessagingTimeout(el, 0.25)
            var wid: CGWindowID = 0
            let err = getWindow(el, &wid)
            if err == .cannotComplete { return nil }
            if err == .success, wid == windowID { return el }
        }
        return nil
    }
}
