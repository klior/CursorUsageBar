import AppKit
import Combine
import SwiftUI

@main
struct CursorUsageBarApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    var body: some Scene {
        Settings {
            EmptyView()
        }
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSPopoverDelegate {
    private static let hoverDelayNanoseconds: UInt64 = 250_000_000

    private let vm = UsageViewModel()
    private var statusItem: NSStatusItem!
    private var popover: NSPopover!
    private var hostingController: NSHostingController<UsagePopoverView>!
    private var lastStatusImageKey: String?
    private var lastAnchorScreenRect: NSRect?
    private var hoverPanel: NSPanel?
    private var hoverShowTask: Task<Void, Never>?
    /// True from the moment a hover-triggered refresh starts until the pointer leaves the status item,
    /// so a click during that same hover opens the popover without a second refresh.
    private var didRefreshForCurrentHover = false
    private var cancellables = Set<AnyCancellable>()

    func applicationDidFinishLaunching(_ notification: Notification) {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)

        if let button = statusItem.button {
            button.target = self
            button.action = #selector(togglePopover(_:))
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
            button.imagePosition = .imageOnly

            let hoverView = StatusButtonHoverView(frame: button.bounds)
            hoverView.autoresizingMask = [.width, .height]
            hoverView.onMouseEntered = { [weak self] in
                self?.scheduleHoverPanel()
            }
            hoverView.onMouseExited = { [weak self] in
                self?.hideHoverPanel()
                self?.didRefreshForCurrentHover = false
            }
            button.addSubview(hoverView)
            button.postsFrameChangedNotifications = true
        }

        let center = NotificationCenter.default
        Publishers.MergeMany(
            center.publisher(for: NSWindow.didMoveNotification),
            center.publisher(for: NSWindow.didResizeNotification),
            center.publisher(for: NSView.frameDidChangeNotification, object: statusItem.button)
        )
        .filter { [weak self] note in
            guard let button = self?.statusItem?.button else { return false }
            if let window = note.object as? NSWindow { return window === button.window }
            return true
        }
        .receive(on: RunLoop.main)
        .sink { [weak self] _ in
            self?.reanchorPopoverAfterLayout()
        }
        .store(in: &cancellables)

        popover = NSPopover()
        popover.behavior = .transient
        popover.animates = true
        popover.delegate = self
        hostingController = NSHostingController(rootView: UsagePopoverView(vm: vm))
        hostingController.sizingOptions = [.preferredContentSize]
        hostingController.view.postsFrameChangedNotifications = true
        popover.contentViewController = hostingController

        NotificationCenter.default.publisher(for: NSView.frameDidChangeNotification, object: hostingController.view)
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                self?.reanchorPopover()
            }
            .store(in: &cancellables)

        vm.objectWillChange
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                self?.updateStatusBarButton()
            }
            .store(in: &cancellables)

        updateStatusBarButton()
    }

    @objc private func togglePopover(_ sender: Any?) {
        hideHoverPanel()
        guard let button = statusItem.button else { return }

        if popover.isShown {
            popover.performClose(sender)
        } else {
            button.superview?.layoutSubtreeIfNeeded()
            hostingController.view.layoutSubtreeIfNeeded()
            let fittingSize = hostingController.view.fittingSize
            if fittingSize.width > 0, fittingSize.height > 0 {
                popover.contentSize = fittingSize
            }

            NSApp.activate(ignoringOtherApps: true)
            popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
            popover.contentViewController?.view.window?.makeKey()
            lastAnchorScreenRect = anchorScreenRect(of: button)
            DispatchQueue.main.async { [weak self] in
                self?.reanchorPopover()
            }
        }
    }

    private func anchorScreenRect(of button: NSStatusBarButton) -> NSRect? {
        guard let window = button.window else { return nil }
        return window.convertToScreen(button.convert(button.bounds, to: nil))
    }

    /// Setting `positioningRect` to an unchanged value is ignored even when the status item window
    /// has moved, so a moved anchor re-issues `show`, which repositions an already-shown popover.
    private func reanchorPopover() {
        guard let popover, popover.isShown, let button = statusItem?.button else { return }
        button.superview?.layoutSubtreeIfNeeded()
        let screenRect = anchorScreenRect(of: button)
        if screenRect != lastAnchorScreenRect {
            lastAnchorScreenRect = screenRect
            popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
            popover.contentViewController?.view.window?.makeKey()
        } else if popover.positioningRect != button.bounds {
            popover.positioningRect = button.bounds
        }
    }

    private func reanchorPopoverAfterLayout() {
        guard popover?.isShown == true else { return }
        reanchorPopover()
        DispatchQueue.main.async { [weak self] in
            self?.reanchorPopover()
        }
    }

    func popoverWillShow(_ notification: Notification) {
        hideHoverPanel()
        guard !vm.isPopoverOpen else { return }
        vm.onPopoverOpen(refresh: !didRefreshForCurrentHover)
        didRefreshForCurrentHover = false
    }

    func popoverDidClose(_ notification: Notification) {
        vm.onPopoverClose()
    }

    private func updateStatusBarButton() {
        guard let button = statusItem?.button else { return }

        let showMenuBarLoader = (vm.isLoading || vm.isSilentSigningIn) && !vm.isPopoverOpen
        let symbolName = showMenuBarLoader ? "arrow.triangle.2.circlepath" : "chart.bar.fill"
        let dailyLevel = vm.dailyWarningLevel
        let mtdLevel = vm.mtdWarningLevel
        let maxLevel = max(dailyLevel, mtdLevel)

        if !vm.isMenuBarMinimized, let usage = vm.usage {
            let dailyText = UsageViewModel.formatCurrency(usage.today.costUSD)
            let mtdText = UsageViewModel.formatCurrency(usage.mtd.costUSD)
            let dailyColor = vm.warningColor(for: dailyLevel)
            let mtdColor = vm.warningColor(for: mtdLevel)
            let key = "full|\(symbolName)|\(dailyText)|\(mtdText)|\(String(describing: dailyColor))|\(String(describing: mtdColor))"
            if key != lastStatusImageKey {
                lastStatusImageKey = key
                button.title = ""
                button.image = MenuBarLabelRenderer.render(
                    symbolName: symbolName,
                    dailyText: dailyText,
                    mtdText: mtdText,
                    dailyColor: dailyColor?.nsColor,
                    mtdColor: mtdColor?.nsColor
                )
                reanchorPopoverAfterLayout()
            }
        } else {
            let iconColor = (vm.isMenuBarMinimized && vm.usage != nil)
                ? vm.warningColor(for: maxLevel)
                : nil
            let key = "icon|\(symbolName)|\(String(describing: iconColor))"
            if key != lastStatusImageKey {
                lastStatusImageKey = key
                button.title = ""
                button.image = MenuBarLabelRenderer.renderIcon(symbolName: symbolName, color: iconColor?.nsColor)
                reanchorPopoverAfterLayout()
            }
        }

        if hoverPanel?.isVisible == true {
            if !vm.isMenuBarMinimized || vm.usage == nil || popover.isShown {
                hideHoverPanel()
            } else {
                showHoverPanelIfNeeded()
            }
        }
    }

    private func scheduleHoverPanel() {
        hoverShowTask?.cancel()
        hoverShowTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: Self.hoverDelayNanoseconds)
            guard !Task.isCancelled else { return }
            self?.showHoverPanelIfNeeded()
        }
    }

    private func showHoverPanelIfNeeded() {
        guard vm.isMenuBarMinimized,
              vm.usage != nil,
              !popover.isShown,
              let button = statusItem.button,
              let buttonWindow = button.window else {
            return
        }

        let wasVisible = hoverPanel?.isVisible == true

        let hostingView = NSHostingView(rootView: MenuBarHoverPreviewView(vm: vm))
        let fittingSize = hostingView.fittingSize
        hostingView.frame = NSRect(origin: .zero, size: fittingSize)

        let panel: NSPanel
        if let existing = hoverPanel {
            panel = existing
        } else {
            panel = NSPanel(
                contentRect: NSRect(origin: .zero, size: fittingSize),
                styleMask: [.borderless, .nonactivatingPanel],
                backing: .buffered,
                defer: false
            )
            panel.isOpaque = false
            panel.backgroundColor = .clear
            panel.hasShadow = true
            panel.level = .statusBar
            panel.ignoresMouseEvents = true
            panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
            hoverPanel = panel
        }

        panel.contentView = hostingView
        panel.setContentSize(fittingSize)

        let buttonRectInWindow = button.convert(button.bounds, to: nil)
        let buttonScreenRect = buttonWindow.convertToScreen(buttonRectInWindow)
        let screenFrame = buttonWindow.screen?.visibleFrame ?? NSScreen.main?.visibleFrame ?? .zero

        var originX = buttonScreenRect.midX - (fittingSize.width / 2)
        let margin: CGFloat = 6
        if screenFrame.width > 0 {
            originX = max(screenFrame.minX + margin, min(originX, screenFrame.maxX - fittingSize.width - margin))
        }
        let originY = buttonScreenRect.minY - fittingSize.height - 4

        panel.setFrameOrigin(NSPoint(x: round(originX), y: round(originY)))
        panel.orderFront(nil)

        if !wasVisible && !didRefreshForCurrentHover {
            didRefreshForCurrentHover = true
            Task { await vm.refresh() }
        }
    }

    private func hideHoverPanel() {
        hoverShowTask?.cancel()
        hoverShowTask = nil
        hoverPanel?.orderOut(nil)
    }
}

private final class StatusButtonHoverView: NSView {
    var onMouseEntered: (() -> Void)?
    var onMouseExited: (() -> Void)?
    private var trackingArea: NSTrackingArea?

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let trackingArea {
            removeTrackingArea(trackingArea)
        }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        trackingArea = area
    }

    override func mouseEntered(with event: NSEvent) {
        onMouseEntered?()
    }

    override func mouseExited(with event: NSEvent) {
        onMouseExited?()
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        nil
    }
}

private struct MenuBarHoverPreviewView: View {
    @ObservedObject var vm: UsageViewModel
    @Environment(\.colorScheme) private var colorScheme

    private var primaryColor: Color {
        colorScheme == .dark ? .white : .black
    }

    private var secondaryColor: Color {
        colorScheme == .dark ? Color(white: 0.78) : Color(white: 0.30)
    }

    private var backgroundColor: Color {
        colorScheme == .dark
            ? Color(red: 0.16, green: 0.16, blue: 0.17)
            : Color(red: 0.96, green: 0.96, blue: 0.97)
    }

    private var borderColor: Color {
        colorScheme == .dark ? Color.white.opacity(0.18) : Color.black.opacity(0.14)
    }

    var body: some View {
        if let usage = vm.usage {
            let dailyColor = vm.warningColor(for: vm.dailyWarningLevel)?.swiftUIColor
            let mtdColor = vm.warningColor(for: vm.mtdWarningLevel)?.swiftUIColor

            VStack(alignment: .center, spacing: 3) {
                HStack(spacing: 6) {
                    HStack(alignment: .firstTextBaseline, spacing: 3) {
                        Text(UsageViewModel.formatCurrency(usage.today.costUSD))
                            .font(.system(size: 13, weight: .semibold))
                            .monospacedDigit()
                            .foregroundStyle(dailyColor ?? primaryColor)
                        if let pct = vm.dailyLimitPercentLabel {
                            Text("(\(pct))")
                                .font(.system(size: 11, weight: .medium))
                                .monospacedDigit()
                                .foregroundStyle(dailyColor ?? secondaryColor)
                        }
                    }

                    Text("/")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(secondaryColor)

                    HStack(alignment: .firstTextBaseline, spacing: 3) {
                        Text(UsageViewModel.formatCurrency(usage.mtd.costUSD))
                            .font(.system(size: 13, weight: .semibold))
                            .monospacedDigit()
                            .foregroundStyle(mtdColor ?? primaryColor)
                        if let pct = vm.mtdLimitPercentLabel {
                            Text("(\(pct))")
                                .font(.system(size: 11, weight: .medium))
                                .monospacedDigit()
                                .foregroundStyle(mtdColor ?? secondaryColor)
                        }
                    }
                }

                Text("Updated \(usage.lastUpdated.formatted(.relative(presentation: .named)))")
                    .font(.system(size: 11))
                    .foregroundStyle(secondaryColor)
            }
            .fixedSize()
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(
                RoundedRectangle(cornerRadius: 8)
                    .fill(backgroundColor)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 8)
                    .strokeBorder(borderColor, lineWidth: 1)
            )
        }
    }
}

/// Every menu bar variant draws the icon through `drawIcon(_:in:)` into the same fixed slot,
/// so the icon's size and position never change between states; only its color does.
enum MenuBarLabelRenderer {
    private static let iconPointSize: CGFloat = 13
    private static let iconSlotSize = NSSize(width: 20, height: 18)
    private static let textSpacing: CGFloat = 4

    static func renderIcon(symbolName: String, color: NSColor?) -> NSImage {
        let icon = symbolImage(symbolName, color: color ?? .black)
        let image = NSImage(size: iconSlotSize, flipped: false) { _ in
            drawIcon(icon, in: NSRect(origin: .zero, size: iconSlotSize))
            return true
        }
        image.isTemplate = color == nil
        return image
    }

    static func render(
        symbolName: String,
        dailyText: String,
        mtdText: String,
        dailyColor: NSColor?,
        mtdColor: NSColor?
    ) -> NSImage {
        let hasWarning = dailyColor != nil || mtdColor != nil
        let normalColor: NSColor = hasWarning ? .labelColor : .black
        let font = NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .medium)

        let attributed = NSMutableAttributedString()
        attributed.append(NSAttributedString(
            string: dailyText,
            attributes: [.font: font, .foregroundColor: dailyColor ?? normalColor]
        ))
        attributed.append(NSAttributedString(
            string: " / ",
            attributes: [.font: font, .foregroundColor: normalColor]
        ))
        attributed.append(NSAttributedString(
            string: mtdText,
            attributes: [.font: font, .foregroundColor: mtdColor ?? normalColor]
        ))

        let icon = symbolImage(symbolName, color: normalColor)
        let textSize = attributed.size()
        let height = iconSlotSize.height
        let totalWidth = ceil(iconSlotSize.width + textSpacing + textSize.width + 2)

        let image = NSImage(size: NSSize(width: totalWidth, height: height), flipped: false) { _ in
            drawIcon(icon, in: NSRect(origin: .zero, size: iconSlotSize))
            let textY = (height - textSize.height) / 2
            attributed.draw(at: NSPoint(x: iconSlotSize.width + textSpacing, y: textY))
            return true
        }
        image.isTemplate = !hasWarning
        return image
    }

    private static func symbolImage(_ name: String, color: NSColor) -> NSImage? {
        let config = NSImage.SymbolConfiguration(pointSize: iconPointSize, weight: .medium)
            .applying(.init(paletteColors: [color]))
        return NSImage(systemSymbolName: name, accessibilityDescription: "Cursor Usage")?
            .withSymbolConfiguration(config)
    }

    private static func drawIcon(_ icon: NSImage?, in slot: NSRect) {
        guard let icon else { return }
        let size = icon.size
        let rect = NSRect(
            x: round(slot.midX - size.width / 2),
            y: round(slot.midY - size.height / 2),
            width: size.width,
            height: size.height
        )
        icon.draw(in: rect)
    }
}
