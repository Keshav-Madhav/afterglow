import AppKit
import SwiftUI

/// The settings panel under the menu bar icon. A plain panel and not an NSPopover: the popover grew
/// upward, off the top of the screen, when its content changed size after it opened.
final class Dropdown {
    private let panel = KeyPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
    private weak var button: NSStatusBarButton?
    private var monitors: [Any] = [], closedAt = 0.0
    private var size = CGSize(width: 290, height: 560)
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
        button = b
        isOpen = true
        onShow?(true)
        place()
        panel.alphaValue = 0
        panel.makeKeyAndOrderFront(nil)
        b.highlight(true)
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

    /// Centred under the icon, just below the menu bar, and always fully on screen.
    private func place() {
        guard let w = button?.window, let screen = w.screen ?? NSScreen.main else { return }
        let area = screen.visibleFrame, gap: CGFloat = 6
        let height = min(size.height, area.height - gap * 2)
        let x = min(max(w.frame.midX - size.width / 2, area.minX + gap), area.maxX - size.width - gap)
        panel.setFrame(NSRect(x: x.rounded(), y: (area.maxY - gap - height).rounded(), width: size.width, height: height), display: true)
        panel.invalidateShadow()
    }

    private final class KeyPanel: NSPanel {
        var onCancel: (() -> Void)?
        override var canBecomeKey: Bool { true }
        override func cancelOperation(_ sender: Any?) { onCancel?() }
    }
}
