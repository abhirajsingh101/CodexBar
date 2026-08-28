import AppKit

extension StatusItemController {
    static let resetAnnouncementMenuItemID = "menuCardResetAnnouncement"

    func makeResetAnnouncementMenuItem(
        presentation: ResetAnnouncementPresentation,
        width: CGFloat) -> NSMenuItem
    {
        self.makeMenuCardItem(
            ResetAnnouncementMenuRowView(presentation: presentation, width: width),
            id: Self.resetAnnouncementMenuItemID,
            width: width,
            heightCacheScope: presentation.provider.rawValue,
            heightCacheFingerprint: "\(presentation.eventID):\(presentation.kind.rawValue)",
            submenu: self.makeResetAnnouncementSubmenu(presentation: presentation, width: width))
    }

    func makeResetAnnouncementSubmenu(
        presentation: ResetAnnouncementPresentation,
        width: CGFloat) -> NSMenu
    {
        let menu = NSMenu()
        menu.addItem(self.makeMenuCardItem(
            ResetAnnouncementDetailView(presentation: presentation, width: width),
            id: "resetAnnouncementDetail",
            width: width,
            heightCacheScope: presentation.provider.rawValue,
            heightCacheFingerprint: [
                presentation.eventID,
                presentation.kind.rawValue,
                presentation.summary,
                presentation.scope ?? "",
                presentation.freshnessText,
            ].joined(separator: "|")))
        menu.addItem(.separator())

        if let sourceURL = presentation.sourceURL {
            menu.addItem(self.makeResetAnnouncementURLItem(
                title: L("View original post"),
                url: sourceURL))
        }

        let trackerTitle = presentation.provider == .claude
            ? L("Open Claude Reset Tracker")
            : L("Open Codex Reset Tracker")
        menu.addItem(self.makeResetAnnouncementURLItem(
            title: trackerTitle,
            url: presentation.trackerURL))
        return menu
    }

    private func makeResetAnnouncementURLItem(title: String, url: URL) -> NSMenuItem {
        let item = NSMenuItem(
            title: title,
            action: #selector(self.openResetAnnouncementURL(_:)),
            keyEquivalent: "")
        item.target = self
        item.representedObject = url
        return item
    }
}
