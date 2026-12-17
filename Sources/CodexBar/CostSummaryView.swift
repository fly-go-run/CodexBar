import SwiftUI

struct CodexCostScopeHeader: View {
    let scope: CodexCostScope
    let title: String
    @Environment(\.menuItemHighlighted) private var isHighlighted

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(self.title)
                .font(.subheadline.weight(.medium))
                .foregroundStyle(MenuHighlightStyle.primary(self.isHighlighted))
            Spacer(minLength: 0)
            Text(self.scope.menuLabel)
                .font(.caption)
                .foregroundStyle(MenuHighlightStyle.secondary(self.isHighlighted))
                .layoutPriority(1)
                .accessibilityLabel(self.scope.title)
        }
        .lineLimit(1)
        .minimumScaleFactor(0.8)
        .accessibilityElement(children: .combine)
        .accessibilityHint(self.scope.explanation)
        .help(self.scope.explanation)
    }
}

/// The card's spend block, the same for every provider: today, the current quota window and the history
/// period side by side, each with its token count. Codex adds which sessions the figures cover.
struct CostSummaryView: View {
    let items: [InlineUsageDashboardModel.KPI]
    var scope: CodexCostScope?
    var notes: [String] = []
    var help: String?
    let tint: Color
    @Environment(\.menuItemHighlighted) private var isHighlighted

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let scope = self.scope {
                CodexCostScopeHeader(scope: scope, title: L("Estimated cost"))
            } else {
                Text(L("Estimated cost"))
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(MenuHighlightStyle.primary(self.isHighlighted))
                    .lineLimit(1)
            }
            HStack(alignment: .top, spacing: 6) {
                ForEach(Array(self.items.enumerated()), id: \.offset) { index, item in
                    let alignment: HorizontalAlignment = index == 0 ? .leading :
                        (index == self.items.count - 1 ? .trailing : .center)
                    VStack(alignment: alignment, spacing: 3) {
                        Text(item.title)
                            .font(.caption)
                        Text(item.value)
                            .font(.system(size: 16, weight: .semibold, design: .rounded))
                            .frame(height: 20)
                            .foregroundStyle(MenuHighlightStyle.primary(self.isHighlighted))
                        if let detail = item.detail {
                            Text(detail)
                                .font(.caption)
                        }
                    }
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
                    .frame(maxWidth: .infinity, alignment: Alignment(horizontal: alignment, vertical: .top))
                    .accessibilityElement(children: .combine)
                }
            }
            .foregroundStyle(MenuHighlightStyle.secondary(self.isHighlighted))
            ForEach(Array(self.notes.enumerated()), id: \.offset) { _, note in
                Text(note)
                    .font(.caption)
                    .foregroundStyle(MenuHighlightStyle.secondary(self.isHighlighted))
                    .lineLimit(1)
            }
        }
        .padding(10)
        .background(
            MenuHighlightStyle.progressTint(self.isHighlighted, fallback: self.tint).opacity(0.09),
            in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .padding(.horizontal, -10)
        .help([self.scope?.explanation, self.help].compactMap { $0?.isEmpty == false ? $0 : nil }
            .joined(separator: "\n"))
    }
}
