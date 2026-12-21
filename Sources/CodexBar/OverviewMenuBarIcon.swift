import AppKit
import CodexBarCore

/// One fixed slot per provider, in overview order. Missing readings are distinct from exhausted quotas.
struct OverviewMenuBarIcon {
    struct Row {
        let name: String
        let remaining: Double?

        init(model: UsageMenuCardView.Model) {
            let lead = model.overviewLeadMetric
            self.init(name: model.providerName, remaining: lead?.statusText == nil ? lead?.remainingPercent : nil)
        }

        init(name: String, remaining: Double?) {
            self.name = name
            self.remaining = remaining.flatMap { $0.isFinite ? min(100, max(0, $0)) : nil }
        }
    }

    let rows: [Row]
    let showsPercent: Bool

    var minimum: Double? {
        self.rows.compactMap(\.remaining).min()
    }

    var title: String? {
        guard self.showsPercent else { return nil }
        return self.minimum.map(Self.percentText) ?? "—"
    }

    private static func percentText(_ value: Double) -> String {
        UsageFormatter.percentText(value, suffix: "").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    var summary: String {
        self.rows.map { row in
            let text = row.remaining.map { L("%@ remaining", Self.percentText($0)) } ?? "—"
            return "\(row.name)  \(text)"
        }.joined(separator: "\n")
    }

    var signature: String {
        let values = self.rows.map { "\($0.name)=\($0.remaining?.description ?? "-")" }
        return "overview|\(self.showsPercent)|" + values.joined(separator: "|")
    }

    @MainActor
    func image() -> NSImage {
        let values = self.rows.map(\.remaining)
        let image = NSImage(size: NSSize(width: 18, height: 18), flipped: false) { bounds in
            let height: CGFloat = values.count <= 3 ? 3 : 2
            let gap: CGFloat = switch values.count {
            case 2: 4
            case 3, 4: 2
            default: 1
            }
            let pitch = height + gap
            let top = bounds.midY + (CGFloat(values.count) * pitch - gap) / 2
            for (index, value) in values.enumerated() {
                let y = top - CGFloat(index) * pitch - height
                let track = NSRect(x: 0, y: y, width: bounds.width, height: height)
                let radius = height / 2
                NSColor.black.withAlphaComponent(0.28).setFill()
                guard let value else {
                    // A broken track means no data. An uninterrupted empty track means 0%.
                    for x in stride(from: 0, to: 18, by: 5) {
                        let dash = NSRect(x: CGFloat(x), y: y, width: 3, height: height)
                        NSBezierPath(roundedRect: dash, xRadius: radius, yRadius: radius).fill()
                    }
                    continue
                }
                NSBezierPath(roundedRect: track, xRadius: radius, yRadius: radius).fill()
                guard value > 0 else { continue }
                var fill = track
                fill.size.width = max(1, bounds.width * value / 100)
                NSColor.black.setFill()
                NSBezierPath(roundedRect: fill, xRadius: min(radius, fill.width / 2), yRadius: radius).fill()
            }
            return true
        }
        image.isTemplate = true
        return image
    }
}

extension StatusItemController {
    func overviewIconProviders() -> [UsageProvider]? {
        guard self.shouldMergeIcons, self.settings.unifiedIconSource == .currentSelection,
              self.settings.mergedMenuLastSelectedWasOverview,
              self.settings.menuBarIconStyle == .iconAndPercent, !self.settings.mergeIconsStacked
        else { return nil }
        let providers = self.settings.resolvedMergedOverviewProviders(
            activeProviders: self.store.enabledFirstPartyProvidersForDisplay())
        guard providers.count > 1, let first = providers.first else { return nil }
        let layout = self.settings.menuBarLayout(for: first)
        guard layout == .defaultLayout || layout == MenuBarLayoutPreset.iconOnly.layout else { return nil }
        return providers
    }

    func overviewMenuBarIcon() -> OverviewMenuBarIcon? {
        guard let providers = self.overviewIconProviders(), let first = providers.first else { return nil }
        let now = Date()
        let rows = providers.map { provider in
            OverviewMenuBarIcon.Row(model: self.store.menuCardModel(for: provider, now: now))
        }
        return OverviewMenuBarIcon(rows: rows, showsPercent: self.settings.menuBarLayout(for: first) == .defaultLayout)
    }
}
