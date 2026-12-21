import AppKit
import CodexBarCore

extension StatusItemController {
    /// Hovering an overview row opens the provider's detail: every quota, then each model's speed.
    func makeOverviewRowSubmenu(
        provider: UsageProvider,
        model: UsageMenuCardView.Model,
        width: CGFloat) -> NSMenu?
    {
        guard !model.metrics.isEmpty || model.tokenSpeed != nil else { return nil }
        return self.makeHostedSubviewPlaceholderMenu(chartID: Self.overviewDetailID, provider: provider, width: width)
    }

    func appendOverviewDetailItem(to submenu: NSMenu, provider: UsageProvider, width: CGFloat) -> Bool {
        guard let model = self.menuCardModel(for: provider) else { return false }
        let item = NSMenuItem()
        item.isEnabled = true
        item.representedObject = Self.overviewDetailID
        item.toolTip = provider.rawValue
        if self.menuCardRenderingEnabledForController {
            let hosting = MenuHostingView(rootView: OverviewProviderDetailView(model: model, width: width))
            hosting.applyMeasuredHeight(
                width: width,
                height: self.hostedSubviewFittingHeight(for: hosting, width: width))
            item.view = hosting
        }
        submenu.addItem(item)
        return true
    }

    func overviewDetailRenderSignature(for provider: UsageProvider) -> String {
        guard let model = self.menuCardModel(for: provider) else { return "none" }
        let metrics = model.metrics.map { "\($0.id)=\($0.percent)|\($0.resetText ?? "")|\($0.detailText ?? "")" }
        let speed = model.tokenSpeed?.rows.map { "\($0.model)=\($0.rateText)|\($0.firstTokenSeconds ?? -1)" } ?? []
        return ([model.subtitleText] + metrics + speed).joined(separator: ";")
    }

    @objc func selectOverviewProvider(_ sender: NSMenuItem) {
        guard let represented = sender.representedObject as? String,
              represented.hasPrefix(Self.overviewRowIdentifierPrefix)
        else {
            return
        }
        let rawProvider = String(represented.dropFirst(Self.overviewRowIdentifierPrefix.count))
        guard let provider = UsageProvider(rawValue: rawProvider),
              let menu = sender.menu
        else {
            return
        }

        self.selectOverviewProvider(provider, menu: menu)
    }

    func selectOverviewProvider(_ provider: UsageProvider, menu: NSMenu) {
        if !self.settings.mergedMenuLastSelectedWasOverview, self.selectedMenuProvider == provider.instanceID { return }
        self.preservingMergedSwitcherContentCachesDuringInvalidation {
            self.settings.mergedMenuLastSelectedWasOverview = false
            self.lastMergedSwitcherSelection = .provider(provider.instanceID)
            self.selectedMenuProvider = provider.instanceID
            self.lastMenuProvider = provider.instanceID
            self.refreshProviderSelectionDependentUI(deferRendering: true)
        }
        // Offer the way back at once; the rebuild below fills in the provider's page.
        (menu.items.first?.view as? any ProviderNavigationRow)?.updateSelection(.provider(provider.instanceID))
        // Custom-view clicks stay open and rebuild next turn. Standard menu-item activation can close;
        // menuWillOpen then renders the saved provider without doing structural work inside the action.
        self.requestProviderSwitcherMenuRebuild(menu, provider: provider)
    }
}
