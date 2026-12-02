import AppKit

// The companion's submenu in the shared menu (menu bar icon and the
// character's right-click): size and Reset position, plus a Debug submenu that
// only shows while Option is held.
final class CompanionMenu: NSObject {

    private let nav: PanelNav

    init(nav: PanelNav) {
        self.nav = nav
    }

    // One "Companion" entry, so the character's settings sit together rather
    // than spread among the app's own items.
    func addItems(to menu: NSMenu) {
        let companion = NSMenu()
        companion.addItem(sizeItem())
        companion.addItem(outfitItem())
        companion.addItem(.separator())
        let reset = NSMenuItem(title: "Reset position", action: #selector(resetPosition), keyEquivalent: "")
        reset.target = self
        companion.addItem(reset)
        let item = NSMenuItem(title: "Companion", action: nil, keyEquivalent: "")
        item.submenu = companion
        menu.addItem(item)
    }

    // The companion's entries in the Debug submenu. The previews are views
    // only: nothing here appends an event or writes a log.
    func addDebugItems(to debug: NSMenu) {
        debug.addItem(heading("Pose preview"))
        let off = entry("Off (show real state)", #selector(previewPose(_:)))
        off.tag = -1
        off.state = nav.companionPreviewPose == nil ? .on : .off
        debug.addItem(off)
        for (index, mode) in SkinMode.allCases.enumerated() {
            let item = entry("    " + mode.label, #selector(previewPose(_:)))
            item.tag = index
            item.state = nav.companionPreviewPose == mode ? .on : .off
            debug.addItem(item)
        }
        debug.addItem(entry("    Info (nod)", #selector(previewNod)))
    }

    // The Debug item, holding `debug`. Always built and hidden unless Option
    // is held; MenuBarController shows and hides it live while the menu is open.
    static func debugItem(_ debug: NSMenu, optionHeld: Bool) -> NSMenuItem {
        let item = NSMenuItem(title: "Debug", action: nil, keyEquivalent: "")
        item.submenu = debug
        item.tag = optionOnlyTag
        item.isHidden = isDebugHidden(optionHeld: optionHeld)
        return item
    }

    static let optionOnlyTag = 0x0F7

    static func isDebugHidden(optionHeld: Bool) -> Bool { !optionHeld }

    // The separator under the Debug item. With the companion on it follows the
    // companion's own items and always shows; with it off the Debug item is all
    // that sits above it, so it is ⌥-only too or it doubles the gap.
    enum DebugSeparator: Equatable { case none, always, optionOnly }

    static func debugSeparator(companionEnabled: Bool, hasDebugEntries: Bool) -> DebugSeparator {
        if companionEnabled { return .always }
        return hasDebugEntries ? .optionOnly : .none
    }

    static func applyOption(_ held: Bool, to menu: NSMenu) {
        for item in menu.items where item.tag == Self.optionOnlyTag { item.isHidden = Self.isDebugHidden(optionHeld: held) }
    }

    private func heading(_ title: String) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        item.isEnabled = false
        return item
    }

    private func entry(_ title: String, _ action: Selector) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
        item.target = self
        return item
    }

    private func sizeItem() -> NSMenuItem {
        let sizes = NSMenu()
        for size in CompanionSize.allCases {
            let item = NSMenuItem(title: size.label, action: #selector(selectSize(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = size.rawValue
            item.state = nav.companionSize == size ? .on : .off
            sizes.addItem(item)
        }
        let item = NSMenuItem(title: "Size", action: nil, keyEquivalent: "")
        item.submenu = sizes
        return item
    }

    private func outfitItem() -> NSMenuItem {
        let outfits = NSMenu()
        for outfit in CompanionOutfit.all {
            let item = NSMenuItem(title: outfit.label, action: #selector(selectOutfit(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = outfit.rawValue
            item.state = nav.companionOutfit == outfit ? .on : .off
            outfits.addItem(item)
        }
        let item = NSMenuItem(title: "Seasonal costumes", action: nil, keyEquivalent: "")
        item.submenu = outfits
        return item
    }

    @objc private func resetPosition() {
        nav.actions?.resetCompanionPosition()
    }

    @objc private func previewPose(_ sender: NSMenuItem) {
        nav.companionPreviewPose = SkinMode.allCases.indices.contains(sender.tag) ? SkinMode.allCases[sender.tag] : nil
    }

    @objc private func previewNod() {
        nav.companionInputs.nodRequests &+= 1
    }

    @objc private func selectOutfit(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String, CompanionOutfit.all.contains(where: { $0.rawValue == raw }) else { return }
        nav.setCompanionOutfit(CompanionOutfit(config: raw))
    }

    @objc private func selectSize(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String, let size = CompanionSize(rawValue: raw) else { return }
        nav.setCompanionSize(size)
    }
}
