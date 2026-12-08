import AppKit
import ConfigKit

extension DockController {
    // MARK: - Auto-hide

    /// Fed the global cursor location (and, for pressure-to-reveal, how far it was pushed);
    /// fades auto-hide windows in and out by edge proximity.
    public func handleMouseMoved(_ location: NSPoint, dx: CGFloat = 0, dy: CGFloat = 0) {
        guard model.enabled, autoHides else { return }
        for (uuid, panel) in windows {
            guard let screen = screen(for: uuid) else { continue }
            let revealedFrame = panel.frame   // window stays put; only visibility changes
            let zone = Self.revealZone(edge: model.appearance.edge, revealed: revealedFrame, screenFrame: screen.frame)
            let inCorner = Intellihide.inCorner(location, corner: model.behavior.hiding.revealCorner, screen: screen.frame)
            if revealed[uuid] == true {
                // Stay revealed while the cursor is over the Dock (or the edge strip), or nothing is in its way.
                let keep = revealedFrame.insetBy(dx: -8, dy: -8).union(zone)
                if keep.contains(location) { cornerRevealedAt[uuid] = nil }
                let travelling = cornerRevealedAt[uuid].map { Date().timeIntervalSince($0) < Intellihide.cornerGrace } ?? false
                if keep.contains(location) || inCorner || travelling || isHeldOpen(uuid) || !hidesWhenIdle(uuid) {
                    hideWork[uuid]?.cancel(); hideWork[uuid] = nil
                } else {
                    scheduleHide(uuid: uuid)
                }
            } else if inCorner {
                pressure[uuid] = nil; cornerRevealedAt[uuid] = Date(); scheduleReveal(uuid: uuid)
            } else if zone.contains(location) {
                guard model.behavior.hiding.pressure else { scheduleReveal(uuid: uuid); continue }
                let total = (pressure[uuid] ?? 0) + Intellihide.push(edge: model.appearance.edge, dx: dx, dy: dy)
                pressure[uuid] = total
                if total >= Intellihide.pressureThreshold { pressure[uuid] = nil; scheduleReveal(uuid: uuid) }
            } else {
                pressure[uuid] = nil
                revealWork[uuid]?.cancel(); revealWork[uuid] = nil   // left the edge before the delay ran out
            }
        }
    }

    /// Whether the Dock on `uuid` should be hidden when the cursor isn't at it: always in
    /// classic auto-hide, only while a window is in its way in the intellihide modes.
    func hidesWhenIdle(_ uuid: String) -> Bool {
        model.behavior.hiding.mode == .always || overlapped.contains(uuid)
    }

    /// Intellihide: re-read which windows are in each Dock's way and show or hide to match.
    /// Called on app switches and a short timer while an intellihide Dock exists.
    public func updateIntellihide(windows found: [Intellihide.Window], frontPID: pid_t?) {
        updateAttach(windows: found)
        guard model.enabled, autoHides, model.behavior.hiding.mode != .always else {
            overlapped.removeAll(); return
        }
        let cursor = NSEvent.mouseLocation
        for (uuid, panel) in windows {
            guard let screen = screen(for: uuid) else { continue }
            let hide = Intellihide.shouldHide(mode: model.behavior.hiding.mode, dock: Intellihide.flipped(panel.frame),
                                              display: Intellihide.flipped(screen.frame), windows: found, frontPID: frontPID)
            if hide { overlapped.insert(uuid) } else { overlapped.remove(uuid) }
            if !hide {
                reveal(uuid: uuid)
            } else if revealed[uuid] == true, !panel.frame.insetBy(dx: -8, dy: -8).contains(cursor) {
                scheduleHide(uuid: uuid)
            }
        }
    }

    /// A Dock floating above its edge (gap > 0, not a free island) with Attach When Touched on.
    var attachEnabled: Bool {
        model.enabled && model.behavior.extras.attachWhenTouched && !model.appearance.floating && model.appearance.edgeGap > 0
    }
    func isAttached(_ uuid: String) -> Bool { attachEnabled && attached.contains(uuid) }
    /// Attach has something to show: on, not collapsed, and not slid away by auto-hide.
    public var wantsAttachCheck: Bool {
        attachEnabled && !model.behavior.collapsed && (!autoHides || revealed.values.contains(true))
    }

    /// Attach when touched (KDE Plasma's floating panels): drop flush with square corners while a
    /// window reaches the Dock's area, float back once none does. Fed by the intellihide window read.
    func updateAttach(windows found: [Intellihide.Window]) {
        let a = model.appearance
        for (uuid, panel) in windows {
            guard let screen = screen(for: uuid) else { continue }
            let home = Self.frame(for: a, size: panel.frame.size, screenFrame: screen.frame)
            let on = attachEnabled && Intellihide.touches(dock: Intellihide.flipped(home), gap: CGFloat(a.edgeGap), windows: found)
            guard on != attached.contains(uuid) else { continue }
            if on { attached.insert(uuid) } else { attached.remove(uuid) }
            let target = Self.frame(for: a, size: panel.frame.size, screenFrame: screen.frame, attached: on)
            let corner = on ? 0 : CGFloat(a.cornerRadius)
            let restyle: () -> Void = { [weak self] in   // squares or rounds the corners only: no rebuild
                // An interrupted slide's completion still runs: skip it if the state flipped since.
                guard let self, self.attached.contains(uuid) == on else { return }
                self.views[uuid]?.setSlabCorner(corner)
            }
            guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else {
                panel.setFrame(target, display: true); restyle(); continue
            }
            NSAnimationContext.runAnimationGroup({ context in
                context.duration = 0.2
                context.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
                panel.animator().setFrame(target, display: true)
            }, completionHandler: restyle)
        }
    }

    /// Like the macOS Dock: stay up while one of its stacks, menus or window previews is
    /// open, or while something is being dragged, so there is always somewhere to drop it.
    private func isHeldOpen(_ uuid: String) -> Bool {
        views[uuid]?.folderPopover?.isShown == true || views[uuid]?.folderLoad != nil || NSEvent.pressedMouseButtons & 1 != 0
            || MainActor.assumeIsolated { WindowPreview.shared.isShowing(from: views[uuid]) }
    }

    func scheduleReveal(uuid: String) {
        let delay = model.behavior.revealDelay
        guard delay > 0 else { reveal(uuid: uuid); return }
        guard revealWork[uuid] == nil else { return }
        let work = DispatchWorkItem { [weak self] in
            self?.revealWork[uuid] = nil
            self?.reveal(uuid: uuid)
        }
        revealWork[uuid] = work
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }

    func reveal(uuid: String) {
        hideWork[uuid]?.cancel(); hideWork[uuid] = nil
        guard revealed[uuid] != true, let panel = windows[uuid] else { return }
        revealed[uuid] = true
        setVisible(panel, true)
    }

    func scheduleHide(uuid: String) {
        guard revealed[uuid] == true, hideWork[uuid] == nil else { return }
        let work = DispatchWorkItem { [weak self] in
            guard let self, let panel = self.windows[uuid] else { return }
            self.hideWork[uuid] = nil
            guard self.autoHides, !self.isHeldOpen(uuid), self.hidesWhenIdle(uuid) else { return }
            self.revealed[uuid] = false
            self.setVisible(panel, false)
        }
        hideWork[uuid] = work
        DispatchQueue.main.asyncAfter(deadline: .now() + model.behavior.hiding.hideDelay, execute: work)
    }

    /// Slide the Dock's contents toward its screen edge while fading. Only the contents
    /// move — the window itself stays in place, so it never crosses onto another display.
    private func setVisible(_ panel: NSPanel, _ visible: Bool) {
        panel.ignoresMouseEvents = !visible
        let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        if let layer = panel.contentView?.layer, !reduceMotion {
            let hidden = Self.hiddenOffset(edge: model.appearance.edge, size: panel.frame.size)
            let from = visible ? hidden : CATransform3DIdentity
            let to = visible ? CATransform3DIdentity : hidden
            let anim = CABasicAnimation(keyPath: "sublayerTransform")
            anim.fromValue = NSValue(caTransform3D: from)
            anim.toValue = NSValue(caTransform3D: to)
            anim.duration = visible ? 0.22 : 0.28
            anim.timingFunction = CAMediaTimingFunction(name: visible ? .easeOut : .easeIn)
            layer.sublayerTransform = to
            layer.add(anim, forKey: "autohide-slide")
        } else if let layer = panel.contentView?.layer {
            // Reduce Motion only fades, so contents left offset by an earlier slide must return to rest.
            layer.removeAnimation(forKey: "autohide-slide")
            layer.sublayerTransform = CATransform3DIdentity
        }
        NSAnimationContext.runAnimationGroup { context in
            context.duration = visible ? 0.18 : 0.28
            panel.animator().alphaValue = visible ? 1 : 0
        }
    }
}
