import AppKit
import CodexBarCore

/// The merged menu's first row, which picks what the menu shows: the tab bar, or the overview's slim header.
@MainActor
protocol ProviderNavigationRow: NSView {
    func updateSelection(_ selection: ProviderSwitcherSelection)
    func updateQuotaIndicators()
    func handleMenuTrackingMouseDown(_ event: NSEvent) -> Bool
    func handleMenuTrackingMouseUp(_ event: NSEvent) -> Bool
    func handleKeyboardSelection(at index: Int) -> Bool
}

extension ProviderSwitcherView: ProviderNavigationRow {}

/// Header of a menu whose home is the overview. On the overview it names the page; on a provider's page,
/// reached by clicking its overview row, it offers "‹ Overview" on the left and names the provider on the right.
/// The provider shortcuts still select pages in the overview-then-providers order of the tab bar.
final class OverviewNavigationHeaderView: NSView, ProviderNavigationRow {
    private static let height: CGFloat = 30
    private static let backInset: CGFloat = 10
    /// A label field draws its text this far inside its frame; offset by it so the text lines up with the rows.
    private static let labelTextInset: CGFloat = 2

    private let selections: [ProviderSwitcherSelection]
    private let titles: [ProviderSwitcherSelection: String]
    private let onSelect: (ProviderSwitcherSelection) -> Void
    private var selection: ProviderSwitcherSelection
    private let backIcon = NSImageView()
    private let backLabel = NSTextField(labelWithString: L("Overview"))
    private let titleLabel = NSTextField(labelWithString: "")
    private var backIsHovered = false
    private var backIsPressed = false
    private var hoverTrackingArea: NSTrackingArea?

    init(
        providers: [UsageProvider],
        selected: ProviderSwitcherSelection,
        width: CGFloat,
        onSelect: @escaping (ProviderSwitcherSelection) -> Void)
    {
        let providerSelections = providers.map { ProviderSwitcherSelection.provider($0.instanceID) }
        self.selections = [.overview] + providerSelections
        var titles: [ProviderSwitcherSelection: String] = [.overview: L("Overview")]
        for (provider, selection) in zip(providers, providerSelections) {
            titles[selection] = ProviderDescriptorRegistry.descriptor(for: provider).metadata.displayName
        }
        self.titles = titles
        self.onSelect = onSelect
        self.selection = selected
        super.init(frame: NSRect(x: 0, y: 0, width: width, height: Self.height))
        self.wantsLayer = true

        self.backIcon.image = NSImage(systemSymbolName: "chevron.backward", accessibilityDescription: nil)
        self.backIcon.symbolConfiguration = NSImage.SymbolConfiguration(pointSize: 11, weight: .semibold)
        self.backLabel.font = .systemFont(ofSize: NSFont.systemFontSize)
        self.titleLabel.font = .systemFont(ofSize: NSFont.systemFontSize, weight: .semibold)
        self.titleLabel.lineBreakMode = .byTruncatingTail
        for view in [self.backIcon, self.backLabel, self.titleLabel] {
            self.addSubview(view)
        }
        self.updateSelection(selected)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        nil
    }

    override var intrinsicContentSize: NSSize {
        NSSize(width: self.frame.width, height: Self.height)
    }

    private var showsBack: Bool {
        self.selection != .overview
    }

    /// The pill drawn behind "‹ Overview" on hover, which is also its click target.
    private var backRect: NSRect {
        let iconWidth: CGFloat = 10
        let width = Self.backInset + iconWidth + 4 + Self.fittedSize(of: self.backLabel).width + Self.backInset
        return NSRect(
            x: UsageMenuCardLayout.horizontalPadding - Self.backInset,
            y: 3,
            width: width,
            height: Self.height - 6)
    }

    override func layout() {
        super.layout()
        let padding = UsageMenuCardLayout.horizontalPadding
        let titleSize = Self.fittedSize(of: self.titleLabel)
        let titleY = ((Self.height - titleSize.height) / 2).rounded()
        if self.showsBack {
            let back = self.backRect
            let labelSize = Self.fittedSize(of: self.backLabel)
            self.backIcon.frame = NSRect(
                x: back.minX + Self.backInset,
                y: (Self.height - 14) / 2,
                width: 10,
                height: 14)
            self.backLabel.frame = NSRect(
                x: self.backIcon.frame.maxX + 4,
                y: ((Self.height - labelSize.height) / 2).rounded(),
                width: labelSize.width,
                height: labelSize.height)
            let titleWidth = min(titleSize.width, max(0, self.bounds.width - padding - back.maxX - 8))
            self.titleLabel.frame = NSRect(
                x: self.bounds.width - padding - titleWidth + Self.labelTextInset,
                y: titleY,
                width: titleWidth,
                height: titleSize.height)
        } else {
            self.titleLabel.frame = NSRect(
                x: padding - Self.labelTextInset,
                y: titleY,
                width: min(titleSize.width, self.bounds.width - padding * 2),
                height: titleSize.height)
        }
    }

    /// A label's single-line size, whatever width it was last laid out at.
    private static func fittedSize(of label: NSTextField) -> NSSize {
        let size = label.cell?.cellSize ?? label.intrinsicContentSize
        return NSSize(width: ceil(size.width), height: ceil(size.height))
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        guard self.showsBack, self.backIsHovered || self.backIsPressed else { return }
        let alpha: CGFloat = self.backIsPressed ? 0.16 : 0.09
        NSColor.labelColor.withAlphaComponent(alpha).setFill()
        NSBezierPath(roundedRect: self.backRect, xRadius: 6, yRadius: 6).fill()
    }

    func updateSelection(_ selection: ProviderSwitcherSelection) {
        self.selection = selection
        self.backIcon.isHidden = !self.showsBack
        self.backLabel.isHidden = !self.showsBack
        self.backIcon.contentTintColor = .controlAccentColor
        self.backLabel.textColor = .controlAccentColor
        self.titleLabel.stringValue = self.titles[selection] ?? ""
        self.titleLabel.textColor = self.showsBack ? .secondaryLabelColor : .labelColor
        self.backIsHovered = false
        self.backIsPressed = false
        self.needsLayout = true
        self.needsDisplay = true
    }

    func updateQuotaIndicators() {}

    func handleKeyboardSelection(at index: Int) -> Bool {
        guard self.selections.indices.contains(index) else { return false }
        self.select(self.selections[index])
        return true
    }

    private func select(_ selection: ProviderSwitcherSelection) {
        let changed = selection != self.selection
        self.updateSelection(selection)
        if changed {
            self.onSelect(selection)
        }
    }

    // MARK: - Pointer

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        self.window?.acceptsMouseMovedEvents = true
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let hoverTrackingArea {
            self.removeTrackingArea(hoverTrackingArea)
        }
        let area = NSTrackingArea(
            rect: .zero,
            options: [.activeAlways, .inVisibleRect, .mouseEnteredAndExited, .mouseMoved],
            owner: self,
            userInfo: nil)
        self.addTrackingArea(area)
        self.hoverTrackingArea = area
    }

    override func mouseMoved(with event: NSEvent) {
        self.setBackHovered(self.isOnBack(self.convert(event.locationInWindow, from: nil)))
    }

    override func mouseExited(with event: NSEvent) {
        self.setBackHovered(false)
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool {
        true
    }

    override func mouseDown(with event: NSEvent) {
        _ = self.handleMenuTrackingMouseDown(event)
    }

    override func mouseUp(with event: NSEvent) {
        _ = self.handleMenuTrackingMouseUp(event)
    }

    @discardableResult
    func handleMenuTrackingMouseDown(_ event: NSEvent) -> Bool {
        guard event.type == .leftMouseDown, self.isOnBack(self.locationInView(for: event)) else { return false }
        self.backIsPressed = true
        self.needsDisplay = true
        return true
    }

    @discardableResult
    func handleMenuTrackingMouseUp(_ event: NSEvent) -> Bool {
        guard event.type == .leftMouseUp, self.backIsPressed else { return false }
        self.backIsPressed = false
        self.needsDisplay = true
        // Commit only on a release over the same control; the controller rebuilds the menu afterwards.
        if self.isOnBack(self.locationInView(for: event)) {
            self.select(.overview)
        }
        return true
    }

    private func isOnBack(_ location: NSPoint) -> Bool {
        self.showsBack && self.backRect.contains(location)
    }

    private func setBackHovered(_ hovered: Bool) {
        guard hovered != self.backIsHovered else { return }
        self.backIsHovered = hovered
        self.needsDisplay = true
    }

    private func locationInView(for event: NSEvent) -> NSPoint {
        guard let eventWindow = event.window,
              let viewWindow = self.window,
              eventWindow !== viewWindow
        else {
            return self.convert(event.locationInWindow, from: nil)
        }
        let screenLocation = eventWindow.convertPoint(toScreen: event.locationInWindow)
        return self.convert(viewWindow.convertPoint(fromScreen: screenLocation), from: nil)
    }
}

#if DEBUG
extension OverviewNavigationHeaderView {
    var _test_titleText: String {
        self.titleLabel.stringValue
    }

    var _test_backText: String {
        self.backLabel.stringValue
    }

    var _test_showsBack: Bool {
        self.showsBack
    }

    /// A press on "‹ Overview", or with `onBack: false` on the provider title beside it.
    func _test_mouseEvent(_ type: NSEvent.EventType, onBack: Bool = true) -> NSEvent? {
        self.layoutSubtreeIfNeeded()
        let point = onBack
            ? NSPoint(x: self.backRect.midX, y: self.backRect.midY)
            : NSPoint(x: self.titleLabel.frame.midX, y: self.titleLabel.frame.midY)
        return NSEvent.mouseEvent(
            with: type,
            location: point,
            modifierFlags: [],
            timestamp: 0,
            windowNumber: 0,
            context: nil,
            eventNumber: type == .leftMouseDown ? 1 : 2,
            clickCount: 1,
            pressure: type == .leftMouseDown ? 1 : 0)
    }

    /// Clicks "‹ Overview" through the parent-view event path used while NSMenu owns mouse tracking.
    @discardableResult
    func _test_simulateBackClick() -> Bool {
        guard let down = self._test_mouseEvent(.leftMouseDown),
              self.handleMenuTrackingMouseDown(down),
              let up = self._test_mouseEvent(.leftMouseUp)
        else { return false }
        return self.handleMenuTrackingMouseUp(up) && self.selection == .overview
    }
}
#endif
