import AppKit

// Read/write helper for ~/.stack-nudge/config. Preserves comments and
// untouched lines on write — replaces only the line that sets the given key,
// or appends if no uncommented line exists yet.
//
// Pure parsing/applying lives in `parse(_:)` and `apply(_:key:value:)` so
// tests can exercise them without touching disk; `read()` and `write(_:_:)`
// are thin wrappers that pin the on-disk path.
enum ConfigFile {

    static let path = ("~/.stack-nudge/config" as NSString).expandingTildeInPath

    static func read() -> [String: String] {
        guard let contents = try? String(contentsOfFile: path, encoding: .utf8) else {
            return [:]
        }
        return parse(contents)
    }

    // Anything that ends a line for some reader, anywhere in the string, not
    // just inside it: CR, LF, the other CharacterSet.newlines (vertical tab,
    // form feed, NEL, the Unicode line and paragraph separators), and NUL,
    // which ends a C string. Checked before any trimming, because a trim that
    // removes a leading newline is exactly how one slips past a check that
    // runs after it.
    static func containsLineBreak(_ text: String) -> Bool {
        text.unicodeScalars.contains { CharacterSet.newlines.contains($0) || $0 == "\u{0}" }
    }

    static func write(key: String, value: String) {
        guard isWritableKey(key) else { return }
        let contents = (try? String(contentsOfFile: path, encoding: .utf8)) ?? ""
        persist(apply(contents, key: key, value: value))
    }

    // The second half of the fix for an extension manifest writing arbitrary
    // config keys (see ExtensionManifest.isPassableConfigKey). That one closes
    // it where the key enters; this closes it where the key is used, so a
    // future caller that builds a key from anything but a literal can't reopen
    // it. The file is line-based and `apply` writes "key=value", so a key
    // containing a newline writes lines rather than one, and a key containing
    // "=" writes an assignment the reader splits somewhere else.
    //
    // Every existing caller passes a compile-time constant, so nothing
    // legitimate is turned away by this.
    static func isWritableKey(_ key: String) -> Bool {
        // ASCII first: Character.isNumber is true for non-ASCII digits too.
        !key.isEmpty && key.allSatisfy { $0.isASCII && ($0 == "_" || $0.isLetter || $0.isNumber) }
    }

    // Drop a key entirely. Used to scrub a secret that was planted here for
    // provisioning once it has been moved into the Keychain.
    static func remove(key: String) {
        guard isWritableKey(key),
              let contents = try? String(contentsOfFile: path, encoding: .utf8) else { return }
        persist(strip(contents, key: key))
    }

    // An atomic write replaces the file, so the mode has to be reapplied every
    // time or it reverts to the umask default (0644 in practice). Nothing in
    // here benefits from being world-readable, and secrets pass through during
    // provisioning.
    static func persist(_ contents: String, to path: String = ConfigFile.path) {
        // Create the directory first: before Bootstrap has run there is no
        // ~/.stack-nudge, and the write would otherwise fail silently.
        try? FileManager.default.createDirectory(
            atPath: (path as NSString).deletingLastPathComponent,
            withIntermediateDirectories: true)
        try? contents.write(toFile: path, atomically: true, encoding: .utf8)
        try? FileManager.default.setAttributes([.posixPermissions: 0o600],
                                               ofItemAtPath: path)
    }

    static func bool(_ map: [String: String], _ key: String, default defaultValue: Bool) -> Bool {
        guard let value = map[key]?.lowercased() else { return defaultValue }
        return value == "true" || value == "1" || value == "yes"
    }

    // MARK: - Pure helpers (testable)

    /// Parse a config-file string into a key→value map. Skips comments and
    /// blank lines; strips surrounding single/double quotes from values.
    static func parse(_ contents: String) -> [String: String] {
        var result: [String: String] = [:]
        for raw in contents.split(separator: "\n", omittingEmptySubsequences: false) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            guard !line.isEmpty, !line.hasPrefix("#") else { continue }
            guard let eq = line.firstIndex(of: "=") else { continue }
            let key = String(line[..<eq]).trimmingCharacters(in: .whitespaces)
            let value = String(line[line.index(after: eq)...]).trimmingCharacters(in: .whitespaces)
            result[key] = stripQuotes(value)
        }
        return result
    }

    /// Return `contents` with `key` set to `value`. If an uncommented line
    /// for the key exists, that line is replaced in place (preserving order
    /// and surrounding comments). Otherwise the assignment is appended,
    /// trailing blanks collapsed, and a final newline guaranteed.
    static func apply(_ contents: String, key: String, value: String) -> String {
        // Defence in depth. The file is line-based, so a value holding a line
        // break doesn't set a long value: it sets a short one and appends what
        // followed as an assignment of its own. Every entry point refuses
        // such a value already; this refuses it where the line is written, so
        // a caller that forgot can't write it, and leaves the file unchanged.
        guard !containsLineBreak(key), !containsLineBreak(value) else { return contents }
        var lines = contents.components(separatedBy: "\n")
        let newLine = "\(key)=\(value)"
        var replaced = false
        for index in lines.indices {
            let trimmed = lines[index].trimmingCharacters(in: .whitespaces)
            guard !trimmed.hasPrefix("#"), trimmed.hasPrefix("\(key)=") else { continue }
            lines[index] = newLine
            replaced = true
            break
        }
        if !replaced {
            while lines.last?.isEmpty == true { lines.removeLast() }
            lines.append(newLine)
            lines.append("")
        }
        return lines.joined(separator: "\n")
    }

    /// Return `contents` with every uncommented assignment of `key` removed,
    /// leaving surrounding lines and comments untouched.
    static func strip(_ contents: String, key: String) -> String {
        var lines = contents.components(separatedBy: "\n")
        lines.removeAll { line in
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            return !trimmed.hasPrefix("#") && trimmed.hasPrefix("\(key)=")
        }
        while lines.last?.isEmpty == true { lines.removeLast() }
        lines.append("")
        return lines.joined(separator: "\n")
    }

    private static func stripQuotes(_ value: String) -> String {
        if value.count >= 2,
           let first = value.first, let last = value.last,
           first == last, first == "\"" || first == "'" {
            return String(value.dropFirst().dropLast())
        }
        return value
    }
}

// Menu-bar status item with quick toggles for banner / voice, plus a couple
// of action items. Reads the live config each time the menu opens so changes
// made by editing ~/.stack-nudge/config directly stay in sync.
final class MenuBarController: NSObject, NSMenuDelegate {

    private let statusItem: NSStatusItem
    private weak var panelController: PanelController?
    // Kept here because a menu item does not retain its target.
    private var companionMenu: CompanionMenu?

    init(panelController: PanelController) {
        self.statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        self.panelController = panelController
        super.init()

        if let button = statusItem.button {
            // The default until refreshStatusBadge: the config isn't loaded yet.
            button.image = MenuBarController.brandMarkImage()
        }

        let menu = NSMenu()
        menu.delegate = self
        statusItem.menu = menu
    }

    // The companion's right-click shows this same menu at the pointer;
    // menuWillOpen fills it either way.
    func popUpMenu(for event: NSEvent, in view: NSView) {
        guard let menu = statusItem.menu else { return }
        NSMenu.popUpContextMenu(menu, with: event, for: view)
    }

    // MARK: - Menu bar icon

    // StackOne brand green (#00AF66), taken from the official icon SVG and
    // pinned to sRGB so the mark renders identically regardless of the display's
    // colour space.
    private static let brandGreen = NSColor(srgbRed: 0, green: 0xAF / 255.0, blue: 0x66 / 255.0, alpha: 1)

    // The StackOne interlocking-"S" logomark, reproduced from the official 16×16
    // icon SVG (stackone-logos.com) as a resolution-independent vector: pixel-exact
    // to the brand, point-symmetric by construction, crisp at any menu bar height
    // and on Retina, and with no raster asset to ship. The source places the mark
    // in y∈[3.5, 12.4744] of a 16-unit box (the top-right / bottom-left corners are
    // the transparent cut-outs); we map that into the icon rect, flipping y for
    // AppKit's bottom-left origin. By default a *coloured* (non-template) icon —
    // the brand green is the point — so it does not tint for light/dark; the
    // negative space is transparent and shows the menu bar through, reading on both.
    // `.monochrome` makes the same shape a template, so macOS tints it like the
    // icons around it, whatever the wallpaper behind the menu bar.
    static func brandMarkImage(height: CGFloat = 15, style: MenuBarIconStyle = .color) -> NSImage {
        let svgTop: CGFloat = 3.5, svgBottom: CGFloat = 12.4744
        let markSpan = svgBottom - svgTop
        let aspect = 16.0 / markSpan
        let size = NSSize(width: (height * aspect).rounded(), height: height)
        let image = NSImage(size: size, flipped: false) { rect in
            let width = rect.width, boxHeight = rect.height
            // Official SVG coords (x∈[0,16], y-down) → icon rect (y-up).
            func point(_ svgX: CGFloat, _ svgY: CGFloat) -> NSPoint {
                NSPoint(x: svgX / 16.0 * width, y: (svgBottom - svgY) / markSpan * boxHeight)
            }
            brandGreen.set()

            // Upper half: the solid top-left path plus the top-centre fill; their
            // union is the complete upper block of the mark.
            let top = NSBezierPath()
            top.move(to: point(10.6666, 3.5))
            top.line(to: point(0, 3.5))
            top.line(to: point(0, 9.48291))
            top.line(to: point(5.35111, 9.48291))
            top.line(to: point(5.35111, 6.49199))
            top.line(to: point(5.35037, 6.36528))
            top.curve(to: point(8.31328, 3.5), controlPoint1: point(5.34098, 4.78548), controlPoint2: point(6.67026, 3.5))
            top.close()
            top.fill()

            let topInner = NSBezierPath()
            topInner.move(to: point(5.33325, 6.49145))
            topInner.line(to: point(10.6666, 6.49145))
            topInner.line(to: point(10.6666, 3.5))
            topInner.line(to: point(8.11901, 3.5))
            topInner.curve(to: point(5.33325, 5.06865), controlPoint1: point(6.58047, 3.5), controlPoint2: point(5.33325, 3.5))
            topInner.close()
            topInner.fill()

            // Lower half: 180°-symmetric to the upper half.
            let bottom = NSBezierPath()
            bottom.move(to: point(5.33325, 12.4741))
            bottom.line(to: point(15.9999, 12.4741))
            bottom.line(to: point(15.9999, 6.49121))
            bottom.line(to: point(10.6488, 6.49121))
            bottom.line(to: point(10.6488, 9.48212))
            bottom.line(to: point(10.6496, 9.60883))
            bottom.curve(to: point(7.68664, 12.4741), controlPoint1: point(10.6589, 11.1886), controlPoint2: point(9.32965, 12.4741))
            bottom.close()
            bottom.fill()

            let bottomInner = NSBezierPath()
            bottomInner.move(to: point(10.6666, 9.48291))
            bottomInner.line(to: point(5.33325, 9.48291))
            bottomInner.line(to: point(5.33325, 12.4743))
            bottomInner.line(to: point(7.88081, 12.4743))
            bottomInner.curve(to: point(10.6666, 10.9057), controlPoint1: point(9.41933, 12.4743), controlPoint2: point(10.6666, 12.4743))
            bottomInner.close()
            bottomInner.fill()
            return true
        }
        image.isTemplate = style == .monochrome
        return image
    }

    func menuWillOpen(_ menu: NSMenu) {
        rebuildMenu(menu)
        watchOption(in: menu)
    }

    func menuDidClose(_ menu: NSMenu) {
        optionWatch?.invalidate()
        optionWatch = nil
    }

    private var optionWatch: Timer?

    // An open menu runs its own tracking loop, which event monitors never see,
    // so a short timer in the tracking run loop mode reads the Option key and
    // shows or hides the Debug item. It exists only while the menu is open.
    private func watchOption(in menu: NSMenu) {
        optionWatch?.invalidate()
        guard menu.items.contains(where: { $0.tag == CompanionMenu.optionOnlyTag }) else { return }
        var held = NSEvent.modifierFlags.contains(.option)
        let timer = Timer(timeInterval: 0.05, repeats: true) { [weak menu] _ in
            let now = NSEvent.modifierFlags.contains(.option)
            guard now != held, let menu else { return }
            held = now
            CompanionMenu.applyOption(now, to: menu)
        }
        RunLoop.main.add(timer, forMode: .eventTracking)
        optionWatch = timer
    }

    private func rebuildMenu(_ menu: NSMenu) {
        menu.removeAllItems()
        addPreviewBanner(to: menu)
        addGlances(to: menu)

        let config = ConfigFile.read()
        let banner = ConfigFile.bool(config, "STACKNUDGE_BANNER", default: true)
        let voice  = ConfigFile.bool(config, "STACKNUDGE_VOICE",  default: false)
        let mute   = ConfigFile.bool(config, "STACKNUDGE_MUTE_WHEN_FOCUSED", default: true)
        // Source of truth is nav.hotkeyDisplay so Settings recordings and
        // unset-default fallback agree. Reading raw config here used to
        // show a different default ("cmd+shift+n") than what Settings
        // displayed ("cmd+opt+n") and never reflected new combos until
        // the user manually edited the config file.
        let hotkey = panelController?.nav.hotkeyDisplay ?? "cmd+opt+n"

        let status = NSMenuItem(title: "Hotkey · \(hotkey)", action: nil, keyEquivalent: "")
        status.isEnabled = false
        menu.addItem(status)
        menu.addItem(.separator())

        menu.addItem(toggle("Show banners",        state: banner, key: "STACKNUDGE_BANNER"))
        menu.addItem(toggle("Voice notifications", state: voice,  key: "STACKNUDGE_VOICE"))
        menu.addItem(toggle("Mute when focused",   state: mute,   key: "STACKNUDGE_MUTE_WHEN_FOCUSED"))
        menu.addItem(.separator())

        addMuteSection(to: menu)
        menu.addItem(.separator())

        // A development aid: built always, shown only while Option is held.
        let debug = NSMenu()
        if let nav = panelController?.nav, nav.companionEnabled {
            let entries = companionMenu ?? CompanionMenu(nav: nav)
            companionMenu = entries
            entries.addItems(to: menu)
            entries.addDebugItems(to: debug)
        }
        for menu in panelController?.extensionDebugMenus ?? [] {
            if !debug.items.isEmpty { debug.addItem(.separator()) }
            let heading = NSMenuItem(title: ExtensionManifest.clippedDebugHeading(menu.name), action: nil, keyEquivalent: "")
            heading.isEnabled = false
            debug.addItem(heading)
            for entry in menu.entries {
                let item = NSMenuItem(title: "    " + entry.label, action: #selector(extensionDebugAction(_:)), keyEquivalent: "")
                item.target = self
                item.representedObject = [menu.id, entry.id]
                debug.addItem(item)
            }
        }
        if !debug.items.isEmpty {
            menu.addItem(CompanionMenu.debugItem(debug, optionHeld: NSEvent.modifierFlags.contains(.option)))
        }
        let optionHeld = NSEvent.modifierFlags.contains(.option)
        switch CompanionMenu.debugSeparator(companionEnabled: panelController?.nav.companionEnabled == true,
                                            hasDebugEntries: !debug.items.isEmpty) {
        case .none: break
        case .always: menu.addItem(.separator())
        case .optionOnly:
            let separator = NSMenuItem.separator()
            separator.tag = CompanionMenu.optionOnlyTag
            separator.isHidden = CompanionMenu.isDebugHidden(optionHeld: optionHeld)
            menu.addItem(separator)
        }

        menu.addItem(action("Show panel",         #selector(showPanelAction)))
        menu.addItem(action("Settings…",          #selector(showSettingsAction), keyEquivalent: ","))
        menu.addItem(action("Check permissions…", #selector(showPermissionsAction)))
        menu.addItem(action("Open config file…",  #selector(openConfigAction)))
        menu.addItem(.separator())

        menu.addItem(action("Quit StackNudge panel", #selector(quitAction), keyEquivalent: "q"))
    }

    // A forced pose hides the real state, so say so at the top and make it
    // one click to undo.
    private func addPreviewBanner(to menu: NSMenu) {
        guard let pose = panelController?.nav.companionPreviewPose else { return }
        menu.addItem(action("Previewing \(pose.label.lowercased()). Click to stop", #selector(stopPreviewsAction)))
        menu.addItem(.separator())
    }

    // MARK: - Extension badges

    // The badges shown beside the icon, in full: there is only room for one
    // there. Clicking one opens its tab.
    private func addGlances(to menu: NSMenu) {
        guard let glances = panelController?.nav.menuBarGlances, !glances.isEmpty else { return }
        for glance in glances {
            let item = NSMenuItem(title: CompactView.glanceDescription(glance),
                                  action: #selector(openGlanceAction(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = glance.id
            menu.addItem(item)
        }
        menu.addItem(.separator())
    }

    @objc private func openGlanceAction(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? String else { return }
        panelController?.openExtensionTab(id)
    }

    // Longest badge drawn beside the icon, count included. An extension's text
    // can be any length, there is little room beside a notch, and macOS hides
    // the whole item, icon included, when it doesn't fit.
    static let maxGlanceText = 24

    // "2 DUE · 14m", or "Pylon 2 DUE · 14m +1" when `named`: the widget's pick
    // of the most severe, and how many more are behind it. Too long, it sheds
    // detail in the widget's order: the name, then the countdown, and only then
    // is the text itself clipped. Pure, so the wording is testable.
    static func glanceTitle(_ glances: [ExtensionGlance], named: Bool) -> String? {
        guard let shown = CompactView.glanceToShow(glances) else { return nil }
        let glance = shown.glance
        let count = shown.more > 0 ? " +\(shown.more)" : ""
        let room = maxGlanceText - count.count
        let timed = glance.trailing.map { "\(glance.text) · \($0)" } ?? glance.text
        let candidates = (named ? ["\(glance.label) \(timed)"] : []) + [timed, glance.text]
        let text = candidates.first { $0.count <= room } ?? String(glance.text.prefix(room - 1)) + "…"
        return text + count
    }

    static func tooltip(pendingPrompts: Int, glances: [ExtensionGlance]) -> String? {
        var lines = glances.map(CompactView.glanceDescription)
        if pendingPrompts > 0 {
            lines.insert("\(pendingPrompts) prompt\(pendingPrompts == 1 ? "" : "s") waiting for you", at: 0)
        }
        return lines.isEmpty ? nil : lines.joined(separator: "\n")
    }

    // MARK: - Timed mute

    // Read from the panel's transient nav.muteUntil. The menu rebuilds on
    // every open, so this is always current: a countdown + Resume while muted,
    // a duration submenu otherwise.
    private func addMuteSection(to menu: NSMenu) {
        guard let panel = panelController else { return }
        if let until = panel.nav.muteUntil, until > Date() {
            let info = NSMenuItem(
                title: "Muted · \(PanelNav.muteRemainingLabel(until: until)) left",
                action: nil, keyEquivalent: "")
            info.isEnabled = false
            menu.addItem(info)
            menu.addItem(action("Resume notifications", #selector(resumeMuteAction)))
        } else {
            let parent = NSMenuItem(title: "Mute notifications", action: nil, keyEquivalent: "")
            let submenu = NSMenu()
            for minutes in PanelNav.muteDurationOptions {
                let item = NSMenuItem(title: "For \(muteDurationLabel(minutes))",
                                      action: #selector(muteMinutesAction(_:)), keyEquivalent: "")
                item.target = self
                item.representedObject = minutes
                submenu.addItem(item)
            }
            parent.submenu = submenu
            menu.addItem(parent)
        }
    }

    private func muteDurationLabel(_ minutes: Int) -> String {
        minutes % 60 == 0 ? "\(minutes / 60)h" : "\(minutes)m"
    }

    // Sole owner of the status item's appearance. Three independent signals
    // share it: the mute countdown takes the icon while muted, and the count of
    // permission prompts still blocking an agent rides alongside either way —
    // that count is the only trace left once a banner has expired into
    // Notification Center, so it must survive a mute. So do the badges of
    // extensions switched on in Settings: they're something to look at, not a
    // nudge.
    func refreshStatusBadge(muteUntil: Date?, pendingPrompts: Int, glances: [ExtensionGlance] = [],
                            nameGlances: Bool = false) {
        guard let button = statusItem.button else { return }
        let muted = muteUntil.map { $0 > Date() } ?? false
        var parts: [String] = []

        if muted, let muteUntil {
            let img = NSImage(systemSymbolName: "bell.slash.fill",
                              accessibilityDescription: "StackNudge (muted)")
            img?.isTemplate = true
            button.image = img
            parts.append(PanelNav.muteRemainingLabel(until: muteUntil))
        } else {
            button.image = MenuBarController.brandMarkImage(style: panelController?.nav.menuBarIcon ?? .color)
        }

        if pendingPrompts > 0 {
            parts.append("\(pendingPrompts)⏳")
        }
        button.imagePosition = .imageLeft
        let plain = parts.isEmpty ? "" : " " + parts.joined(separator: " ")
        if let title = Self.glanceTitle(glances, named: nameGlances), let shown = CompactView.glanceToShow(glances) {
            // An attributed title replaces the button's own colour and font, so
            // the plain part has to name them.
            let font = NSFont.menuBarFont(ofSize: 0)
            let text = NSMutableAttributedString(
                string: plain + " ", attributes: [.font: font, .foregroundColor: NSColor.labelColor])
            let tint: NSColor = shown.glance.tone == .danger ? .systemRed : .systemOrange
            text.append(NSAttributedString(string: title, attributes: [
                .font: NSFont.monospacedDigitSystemFont(ofSize: font.pointSize, weight: .semibold),
                .foregroundColor: shown.glance.stale ? tint.withAlphaComponent(0.5) : tint,
            ]))
            button.attributedTitle = text
        } else {
            // Clears the attributed title too, colours included.
            button.attributedTitle = NSAttributedString(string: "")
            button.title = plain
        }
        button.toolTip = Self.tooltip(pendingPrompts: pendingPrompts, glances: glances)
    }

    private func toggle(_ title: String, state: Bool, key: String) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: #selector(toggleAction(_:)), keyEquivalent: "")
        item.target = self
        item.state = state ? .on : .off
        item.representedObject = key
        return item
    }

    private func action(_ title: String, _ selector: Selector, keyEquivalent: String = "") -> NSMenuItem {
        let item = NSMenuItem(title: title, action: selector, keyEquivalent: keyEquivalent)
        item.target = self
        return item
    }

    @objc private func toggleAction(_ sender: NSMenuItem) {
        guard let key = sender.representedObject as? String else { return }
        let enabling = sender.state == .off
        ConfigFile.write(key: key, value: enabling ? "true" : "false")
        guard enabling else { return }
        switch key {
        case "STACKNUDGE_BANNER": fireBanner(message: "Banner notifications enabled")
        case "STACKNUDGE_VOICE":  speak("Voice notifications enabled")
        default:                  break
        }
    }

    // Confirmation banner via the existing notifier app — same channel a real
    // nudge would use, so the user sees exactly what's being enabled.
    private func fireBanner(message: String) {
        let appPath = "\(NSHomeDirectory())/Applications/StackNudge.app"
        guard FileManager.default.fileExists(atPath: appPath) else { return }
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/usr/bin/open")
        task.arguments = [
            "-a", appPath, "--args",
            "--title",   "StackNudge",
            "--message", message,
            "--sound",   "Glass",
        ]
        try? task.run()
    }

    private func speak(_ text: String) {
        Speaker.speak(text)
    }

    @objc private func muteMinutesAction(_ sender: NSMenuItem) {
        guard let minutes = sender.representedObject as? Int else { return }
        panelController?.muteFor(minutes: minutes)
    }

    @objc private func resumeMuteAction() {
        panelController?.resumeNotifications()
    }

    @objc private func stopPreviewsAction() {
        panelController?.nav.companionPreviewPose = nil
    }

    @objc private func extensionDebugAction(_ sender: NSMenuItem) {
        guard let pair = sender.representedObject as? [String], pair.count == 2 else { return }
        panelController?.performExtensionDebug(pair[1], on: pair[0])
    }

    @objc private func showPanelAction() {
        panelController?.showPanel()
    }

    @objc private func showSettingsAction() {
        panelController?.showSettings()
    }

    @objc private func showPermissionsAction() {
        panelController?.showPermissions()
    }

    @objc private func openConfigAction() {
        NSWorkspace.shared.open(URL(fileURLWithPath: ConfigFile.path))
    }

    @objc private func quitAction() {
        Bootstrap.userQuit()
    }
}
