import AppKit
import SwiftUI

/// The settings panel under the menu bar icon. A plain panel and not an NSPopover: the popover grew
/// upward, off the top of the screen, when its content changed size after it opened.
final class Dropdown {
    private let panel = KeyPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
    private weak var button: NSStatusBarButton?
    private var anchor = NSRect.zero                    // what it hangs from: the icon, or Tidewall's menu-bar button
    private var monitors: [Any] = [], closedAt = 0.0
    private var size = CGSize(width: Panel.width, height: 420)
    private(set) var isOpen = false
    var onShow: ((Bool) -> Void)?                       // opened (true) or closed (false)

    init<V: View>(_ content: V) {
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.level = .popUpMenu
        panel.isReleasedWhenClosed = false
        panel.hidesOnDeactivate = false
        panel.animationBehavior = .none
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]
        panel.title = "Afterglow"

        let back = NSVisualEffectView()
        back.material = .popover
        back.state = .active
        back.wantsLayer = true
        back.layer?.cornerRadius = 14
        back.layer?.cornerCurve = .continuous
        back.layer?.masksToBounds = true
        let host = NSHostingView(rootView: content.fixedSize().onGeometryChange(for: CGSize.self) { $0.size } action: { [weak self] s in
            guard let self, s.width > 10, s != self.size else { return }
            self.size = s
            if self.isOpen { self.place() }                     // content grew or shrank: the top edge stays put
        })
        host.sizingOptions = []
        host.autoresizingMask = [.width, .height]
        back.addSubview(host)
        host.frame = back.bounds
        panel.contentView = back
        size = NSHostingController(rootView: content.fixedSize()).sizeThatFits(in: CGSize(width: 2000, height: 2000))
        panel.onCancel = { [weak self] in self?.close() }
    }

    func toggle(from b: NSStatusBarButton) {
        // The click that closes the panel by landing outside it can be the click on the icon itself.
        if isOpen || CACurrentMediaTime() - closedAt < 0.25 { return close() }
        guard let w = b.window else { return }
        show(from: w.frame, how: "from its icon")
        guard !Addon.isTestCopy else { return }
        button = b
        b.highlight(true)
    }

    /// Opened from elsewhere (Tidewall's menu): drops from that rect, in screen coordinates, as if from the icon. If it
    /// is open already, it moves there.
    func open(from rect: NSRect) {
        button?.highlight(false)
        button = nil
        if isOpen {
            anchor = rect
            return place()
        }
        show(from: rect, how: "from an anchor")
    }

    private func show(from rect: NSRect, how: String) {
        anchor = rect
        if Addon.isTestCopy, let screen = screen {       // a test copy shows nothing: it says where it would drop
            let f = Dropdown.frame(size: size, under: anchor, in: screen.visibleFrame)
            return Addon.log("[panel] opens \(how): mid \(Int(f.midX)) top \(Int(f.maxY)) right \(Int(f.maxX)) screen right \(Int(screen.visibleFrame.maxX)) top \(Int(screen.visibleFrame.maxY))")
        }
        isOpen = true
        onShow?(true)
        place()
        panel.alphaValue = 0
        panel.makeKeyAndOrderFront(nil)
        NSAnimationContext.runAnimationGroup { $0.duration = 0.12; panel.animator().alphaValue = 1 }
        let clicks: NSEvent.EventTypeMask = [.leftMouseDown, .rightMouseDown, .otherMouseDown]
        monitors = [NSEvent.addGlobalMonitorForEvents(matching: clicks) { [weak self] _ in self?.close() }].compactMap { $0 }
    }

    func close() {
        guard isOpen else { return }
        isOpen = false
        closedAt = CACurrentMediaTime()
        onShow?(false)
        monitors.forEach(NSEvent.removeMonitor)
        monitors = []
        button?.highlight(false)
        NSAnimationContext.runAnimationGroup({ $0.duration = 0.10; panel.animator().alphaValue = 0 }) { [weak self] in
            if let self, !self.isOpen { self.panel.orderOut(nil) }
        }
    }

    /// The screen it drops on: the one its anchor is on.
    private var screen: NSScreen? {
        let middle = NSPoint(x: anchor.midX, y: anchor.midY)
        return NSScreen.screens.first(where: { NSMouseInRect(middle, $0.frame, false) }) ?? NSScreen.main
    }

    private func place() {
        guard let screen else { return }
        panel.setFrame(Dropdown.frame(size: size, under: anchor, in: screen.visibleFrame), display: true)
        panel.invalidateShadow()
    }

    /// Centred under what it hangs from, just below the menu bar, and always fully on screen.
    static func frame(size: CGSize, under anchor: NSRect, in area: NSRect) -> NSRect {
        let gap: CGFloat = 6
        let height = min(size.height, area.height - gap * 2)
        let x = min(max(anchor.midX - size.width / 2, area.minX + gap), area.maxX - size.width - gap)
        return NSRect(x: x.rounded(), y: (area.maxY - gap - height).rounded(), width: size.width, height: height)
    }

    private final class KeyPanel: NSPanel {
        var onCancel: (() -> Void)?
        override var canBecomeKey: Bool { true }
        override func cancelOperation(_ sender: Any?) { onCancel?() }
    }
}
