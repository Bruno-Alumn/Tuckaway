import AppKit
import ApplicationServices

struct ManagedMenuBarItem {
    typealias Section = MenuBarSection

    let id: String
    let element: AXUIElement
    let bundleIdentifier: String?
    let appName: String
    let title: String
    let icon: NSImage?
    let position: CGPoint
    let size: CGSize
    let section: Section
    // The app's other icons when one row stands for all of them (macOS 27,
    // see MenuBarItemGrouping), left to right. They move with `element`.
    var siblings: [AXUIElement] = []
    // The last one's.
    var lastCenter: CGPoint?
    // Some of those are in a more hidden section than the one it's listed in.
    var isSplit = false

    var elements: [AXUIElement] { [element] + siblings }

    private var cleanedTitle: String? {
        MenuBarItemNaming.cleanedTitle(title)
    }

    var isSystemMenuExtra: Bool {
        // Not by name: that is in the user's language.
        bundleIdentifier == MenuBarItemNaming.systemExtraOwner || bundleIdentifier == "com.apple.controlcenter"
    }

    var primaryName: String {
        if isSystemMenuExtra, let cleanedTitle = cleanedTitle { return cleanedTitle }
        return appName
    }

    var secondaryName: String? {
        if !siblings.isEmpty { return String(format: "%d icons".localized, elements.count) }
        guard let cleanedTitle = cleanedTitle,
              cleanedTitle.caseInsensitiveCompare(primaryName) != .orderedSame
        else { return nil }
        return isSystemMenuExtra ? appName : cleanedTitle
    }

    var center: CGPoint {
        CGPoint(x: position.x + size.width / 2, y: position.y + size.height / 2)
    }

    // Of the icon furthest to the hidden side.
    func outermostCenter(isLTR: Bool) -> CGPoint { isLTR ? center : lastCenter ?? center }

    func moved(to section: Section) -> ManagedMenuBarItem {
        ManagedMenuBarItem(id: id, element: element, bundleIdentifier: bundleIdentifier, appName: appName,
                           title: title, icon: icon, position: position, size: size, section: section,
                           siblings: siblings, lastCenter: lastCenter)
    }
}

struct MenuBarManagementLayout {
    let separatorFrame: CGRect
    let expandCollapseFrame: CGRect
    // Nil while the always-hidden section is off.
    let alwaysHiddenFrame: CGRect?
    // To place an icon on another display against these frames.
    var displays: [MenuBarDisplay] = []

    // Tuckaway's own item that bounds `section` on the right (Visible: the
    // arrow, on its left).
    func boundaryFrame(of section: MenuBarSection) -> CGRect? {
        switch section {
        case .alwaysHidden: return alwaysHiddenFrame
        case .hidden: return separatorFrame
        case .visible: return expandCollapseFrame
        }
    }
}

final class MenuBarItemManagerViewController: NSViewController {
    private struct AppSnapshot {
        let pid: pid_t
        let bundleIdentifier: String?
        let name: String
        let icon: NSImage?
        // Others are mostly helpers without icons, so they get one try and aren't
        // named when they don't answer.
        let isAppBundle: Bool
    }

    private enum Drag {
        static let type = NSPasteboard.PasteboardType("com.brunoalumn.tuckaway.menu-item")
    }

    // Replaced by tests.
    var currentEventType: () -> NSEvent.EventType? = { NSApp.currentEvent?.type }
    // Replaced by tests, where a menu would wait for the user.
    var popUp: (NSMenu, NSPoint, NSView) -> Void = { menu, point, view in
        menu.popUp(positioning: nil, at: point, in: view)
    }
    let tables: [MenuBarSection: NSTableView] = Dictionary(uniqueKeysWithValues: MenuBarSection.leftToRight.map { ($0, MenuBarItemsTableView()) })
    let countLabels = Dictionary(uniqueKeysWithValues: MenuBarSection.leftToRight.map { ($0, NSTextField(labelWithString: "")) })
    let emptyLabels: [MenuBarSection: NSTextField] = Dictionary(uniqueKeysWithValues: MenuBarSection.leftToRight.map { ($0, PassthroughLabel(labelWithString: "")) })
    private var columnViews: [MenuBarSection: NSView] = [:]
    let statusLabel = NSTextField(wrappingLabelWithString: "")
    let permissionButton = NSButton(title: "Grant Access".localized, target: nil, action: nil)
    let refreshButton = NSButton(title: "", target: nil, action: nil)
    let layoutAccessButton = NSButton(title: "Allow Moving Icons…".localized, target: nil, action: nil)
    // Without access there is nothing to list, so this replaces the lists.
    let accessLabel = NSTextField(wrappingLabelWithString: "")
    let accessView = NSStackView()
    let listsView = NSStackView()
    // Replaced by tests.
    var isTrusted: () -> Bool = { AXIsProcessTrusted() }
    var isAppActive: () -> Bool = { NSApp.isActive }
    var isLTR = Constant.isUsingLTRLanguage
    var requestAccess: () -> Void = Util.requestAccessibilityPermission
    var requestLayoutAccess: (NSWindow?, @escaping (Bool?) -> Void) -> Void = { MenuBarLayoutStore.shared.requestAccess(for: $0, completion: $1) }
    lazy var rescan: () -> Void = { [weak self] in self?.refresh() }
    private var itemsBySection: [MenuBarSection: [ManagedMenuBarItem]] = [:]
    private var busyApps: [String] = []
    // Shown until the next move or refresh. Set by tests.
    var moveFailure: String?
    // The icon it's about, until the bar has been read again.
    private var failedMove: ManagedMenuBarItem?
    // After a move that failed the lists show where the icon was dropped, also
    // while others follow, until the bar has been read.
    private var needsReading = false
    private var wasReadAgain = false
    // The last reading found no bar, so the lists may be wrong.
    private var isBarUnread = false
    // Set by tests.
    var layout: MenuBarManagementLayout?
    // Dragged past the arrow since the bar was read, so not where it found them.
    private var movedIntoVisible: Set<String> = []
    private var isScanning = false
    // One the user is told about, which ends with its own status.
    private var isScanningOpenly = false
    // Asked for during a scan, by leaving and coming back.
    private var needsRefresh = false
    // Something moved during a scan, which may have read the bar before or in the
    // middle of it.
    private var needsQuietRefresh = false
    // A move overtook a scan the user is waiting for, which starts again after it.
    private var needsOpenRescan = false
    // Real menu-bar moves run one at a time, in drop order, off the main thread.
    private let moveQueue = DispatchQueue(label: "com.brunoalumn.tuckaway.item-moves")
    // Moves the real icon. Replaced by tests.
    lazy var moveInBar: (@escaping () -> Void) -> Void = { [moveQueue] in moveQueue.async(execute: $0) }
    var movesInFlight = 0
    // Not the window: on another tab this one is gone while that stays.
    private var isShown = false
    // Replaced by tests, which have no status bar controller.
    var endItemManagement: () -> Void = { (NSApp.delegate as? AppDelegate)?.statusBarController.endItemManagement() }

    init() {
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func loadView() {
        view = NSView(frame: NSRect(x: 0, y: 0, width: 480, height: 420))
        preferredContentSize = preferredSize
        buildUI()
    }

    // Three lists need more room than two.
    private var preferredSize: NSSize {
        NSSize(width: Preferences.alwaysHiddenSectionEnabled ? 640 : 480, height: 420)
    }

    override func viewWillAppear() {
        super.viewWillAppear()
        preferredContentSize = preferredSize
        columnViews[.alwaysHidden]?.isHidden = !Preferences.alwaysHiddenSectionEnabled
    }

    override func viewDidAppear() {
        super.viewDidAppear()
        isShown = true
        refresh()
        NotificationCenter.default.addObserver(self, selector: #selector(profileChanged), name: .profileChanged, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(accessMayHaveChanged), name: .accessibilityPermissionChanged, object: nil)
        // For coming back after allowing it.
        NotificationCenter.default.addObserver(self, selector: #selector(accessMayHaveChanged), name: NSApplication.didBecomeActiveNotification, object: nil)
    }

    @objc private func accessMayHaveChanged() {
        // Opening the bar can bring Tuckaway to the front, so not while the user
        // is still in System Settings.
        if !accessView.isHidden, isAppActive(), isTrusted() { rescan() }
    }

    @objc private func profileChanged() {
        guard !isScanningOpenly, !allItems.isEmpty else { return }
        showStatus(idleStatus)
    }

    // These lists are the arrow's layout; a profile replaces it while
    // collapsed, so say which one is in effect. Icons missing from them matter more.
    private var idleStatus: String {
        if isBarUnread { return "The menu bar couldn’t be read, so the lists may be wrong. Refresh to try again.".localized }
        if !busyApps.isEmpty {
            return String(format: "No answer from %@, so some icons may be missing. Refresh to try again.".localized,
                          ListFormatter.localizedString(byJoining: busyApps))
        }
        let profile = (NSApp.delegate as? AppDelegate)?.statusBarController?.activeProfileName
        return profile.map { String(format: "Profile “%@” decides what shows while collapsed. These lists are for Use the Arrow.".localized, $0) }
            ?? ""
    }

    override func viewWillDisappear() {
        super.viewWillDisappear()
        isShown = false
        needsRefresh = false
        needsQuietRefresh = false
        needsOpenRescan = false
        for name in [.profileChanged, .accessibilityPermissionChanged, NSApplication.didBecomeActiveNotification] {
            NotificationCenter.default.removeObserver(self, name: name, object: nil)
        }
        // Hiding the bar would take an icon being moved out from under the drag.
        if movesInFlight == 0 { endItemManagement() }
    }

    private func buildUI() {
        let contentView = view

        let help = NSTextField(wrappingLabelWithString: "Drag items within a list to reorder them, or between lists to change visibility.".localized)
        help.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        help.textColor = .secondaryLabelColor

        let symbols: [MenuBarSection: String] = [.alwaysHidden: "eye.slash.circle", .hidden: "eye.slash", .visible: "eye"]
        for section in MenuBarSection.leftToRight {
            let table = tables[section]!
            configure(table: table, identifier: "\(section)")
            table.setAccessibilityLabel(Self.title(of: section))
            let header = makeHeader(title: Self.title(of: section), symbol: symbols[section]!, countLabel: countLabels[section]!)
            columnViews[section] = makeColumn(header: header, table: table, emptyLabel: emptyLabels[section]!)
        }
        columnViews[.alwaysHidden]?.isHidden = !Preferences.alwaysHiddenSectionEnabled
        let columns = NSStackView(views: MenuBarSection.leftToRight.map { columnViews[$0]! })
        columns.orientation = .horizontal
        columns.spacing = 12
        columns.distribution = .fillEqually

        refreshButton.image = NSImage(systemSymbolName: "arrow.clockwise", accessibilityDescription: "Refresh".localized)
        refreshButton.setAccessibilityLabel("Refresh".localized)
        refreshButton.toolTip = "Refresh".localized
        refreshButton.keyEquivalent = "r"
        refreshButton.keyEquivalentModifierMask = .command
        refreshButton.bezelStyle = .rounded
        refreshButton.controlSize = .small
        refreshButton.target = self
        refreshButton.action = #selector(refreshPressed)
        permissionButton.bezelStyle = .rounded
        permissionButton.target = self
        permissionButton.action = #selector(permissionPressed)
        layoutAccessButton.controlSize = .small
        layoutAccessButton.bezelStyle = .rounded
        layoutAccessButton.target = self
        layoutAccessButton.action = #selector(layoutAccessPressed)
        layoutAccessButton.toolTip = "Lets Tuckaway reorder the menu bar directly, so moves land every time and can cross the arrow.".localized
        updateLayoutAccessButton()
        statusLabel.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        statusLabel.textColor = .secondaryLabelColor
        // With the button next to it showing, the label is narrow; let it
        // wrap rather than cut a message short.
        statusLabel.maximumNumberOfLines = 0
        // Gravity keeps the buttons at the edge when the label is short.
        let footer = NSStackView()
        footer.setViews([statusLabel], in: .leading)
        footer.setViews([layoutAccessButton, refreshButton], in: .trailing)
        footer.orientation = .horizontal
        footer.alignment = .centerY
        footer.spacing = 8
        statusLabel.setContentHuggingPriority(.defaultLow, for: .horizontal)
        statusLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        layoutAccessButton.setContentHuggingPriority(.required, for: .horizontal)
        refreshButton.setContentHuggingPriority(.required, for: .horizontal)

        accessLabel.alignment = .center
        accessView.setViews([accessLabel, permissionButton], in: .center)
        accessView.orientation = .vertical
        accessView.spacing = 12
        accessView.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(accessView)

        let root = listsView
        root.setViews([help, columns, footer], in: .top)
        root.orientation = .vertical
        root.alignment = .leading
        root.spacing = 10
        root.translatesAutoresizingMaskIntoConstraints = false
        columns.translatesAutoresizingMaskIntoConstraints = false
        footer.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(root)
        showAccess(needed: false)

        NSLayoutConstraint.activate([
            accessView.centerXAnchor.constraint(equalTo: contentView.centerXAnchor),
            accessView.centerYAnchor.constraint(equalTo: contentView.safeAreaLayoutGuide.centerYAnchor),
            accessLabel.widthAnchor.constraint(equalToConstant: 320),
            root.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 20),
            root.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -20),
            root.topAnchor.constraint(equalTo: contentView.safeAreaLayoutGuide.topAnchor, constant: 14),
            root.bottomAnchor.constraint(equalTo: contentView.bottomAnchor, constant: -14),
            help.widthAnchor.constraint(equalTo: root.widthAnchor),
            columns.widthAnchor.constraint(equalTo: root.widthAnchor),
            footer.widthAnchor.constraint(equalTo: root.widthAnchor)
        ])
        columns.setContentHuggingPriority(.defaultLow, for: .vertical)
    }

    private static func title(of section: MenuBarSection) -> String {
        switch section {
        case .alwaysHidden: return "Always Hidden".localized
        case .hidden: return "Hidden".localized
        case .visible: return "Visible".localized
        }
    }

    private func configure(table: NSTableView, identifier: String) {
        table.identifier = NSUserInterfaceItemIdentifier(identifier)
        table.headerView = nil
        table.style = .inset
        table.rowHeight = 30
        table.backgroundColor = .clear
        table.allowsMultipleSelection = false
        table.dataSource = self
        table.delegate = self
        table.registerForDraggedTypes([Drag.type])
        table.setDraggingSourceOperationMask(.move, forLocal: true)
        table.draggingDestinationFeedbackStyle = .gap
        let menu = NSMenu()
        menu.delegate = self
        table.menu = menu
        let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("item"))
        column.resizingMask = .autoresizingMask
        table.addTableColumn(column)
        if let itemsTable = table as? MenuBarItemsTableView {
            itemsTable.onMoveSelection = { [weak self, weak table] step in
                guard let self, let table else { return }
                self.moveSelectedItem(in: table, step)
            }
            itemsTable.onOpenMenu = { [weak self, weak table] in
                guard let self, let table else { return }
                self.showMenuForSelectedRow(in: table)
            }
        }
    }

    private func makeHeader(title: String, symbol: String, countLabel: NSTextField) -> NSView {
        let icon = NSImageView(image: NSImage(systemSymbolName: symbol, accessibilityDescription: nil) ?? NSImage())
        icon.contentTintColor = .secondaryLabelColor
        // macOS names the symbol "hide" or "show", read out before the title.
        icon.hideFromVoiceOver()
        icon.symbolConfiguration = .init(pointSize: 11, weight: .medium)
        let label = NSTextField(labelWithString: title)
        label.font = .systemFont(ofSize: NSFont.systemFontSize, weight: .semibold)
        countLabel.font = .monospacedDigitSystemFont(ofSize: NSFont.smallSystemFontSize, weight: .regular)
        countLabel.textColor = .secondaryLabelColor
        // The count is folded into the table's accessibility label so VoiceOver
        // doesn't stop on a bare digit.
        countLabel.hideFromVoiceOver()
        let spacer = NSView()
        let stack = NSStackView(views: [icon, label, spacer, countLabel])
        stack.orientation = .horizontal
        stack.alignment = .centerY
        stack.spacing = 5
        stack.edgeInsets = NSEdgeInsets(top: 0, left: 4, bottom: 0, right: 4)
        return stack
    }

    // Each list sits in a rounded, grouped-form style box; an empty list shows
    // a drop hint instead of blank rows.
    private func makeColumn(header: NSView, table: NSTableView, emptyLabel: NSTextField) -> NSView {
        let scroll = NSScrollView()
        scroll.documentView = table
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.borderType = .noBorder
        scroll.drawsBackground = false

        let box = NSBox()
        box.boxType = .custom
        box.cornerRadius = 8
        box.borderWidth = 1
        box.borderColor = .separatorColor
        box.fillColor = .controlBackgroundColor
        box.contentViewMargins = .zero
        box.contentView = scroll

        emptyLabel.stringValue = "Drop items here".localized
        emptyLabel.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        emptyLabel.textColor = .secondaryLabelColor
        emptyLabel.isHidden = true

        // The hint floats above the box rather than inside it, so the box's
        // content view can never draw over it.
        let list = NSView()
        for subview in [box, emptyLabel] as [NSView] {
            subview.translatesAutoresizingMaskIntoConstraints = false
            list.addSubview(subview)
        }

        let stack = NSStackView(views: [header, list])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 6
        list.translatesAutoresizingMaskIntoConstraints = false
        header.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            header.widthAnchor.constraint(equalTo: stack.widthAnchor),
            list.widthAnchor.constraint(equalTo: stack.widthAnchor),
            list.heightAnchor.constraint(greaterThanOrEqualToConstant: 200),
            box.topAnchor.constraint(equalTo: list.topAnchor),
            box.bottomAnchor.constraint(equalTo: list.bottomAnchor),
            box.leadingAnchor.constraint(equalTo: list.leadingAnchor),
            box.trailingAnchor.constraint(equalTo: list.trailingAnchor),
            emptyLabel.centerXAnchor.constraint(equalTo: list.centerXAnchor),
            emptyLabel.centerYAnchor.constraint(equalTo: list.centerYAnchor)
        ])
        return stack
    }

    @objc private func refreshPressed() {
        refresh()
    }

    private func showStatus(_ status: String) {
        statusLabel.stringValue = [moveFailure, status].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " ")
    }

    private func announceStatus() {
        VoiceOver.announce((accessView.isHidden ? statusLabel : accessLabel).stringValue)
    }

    private func showAccess(needed: Bool) {
        accessView.isHidden = !needed
        listsView.isHidden = needed
        permissionButton.keyEquivalent = needed ? "\r" : ""
        accessLabel.stringValue = Util.hasRenamedAccessibilityPane
            ? "Device Control and Data Access is required to list and move menu bar items.".localized
            : "Accessibility permission is required to list and move menu bar items.".localized
    }

    @objc func permissionPressed() {
        guard !isTrusted() else { return rescan() }
        requestAccess()
        accessLabel.stringValue = "Enable Tuckaway in System Settings, then come back here.".localized
        VoiceOver.announce(accessLabel.stringValue)
    }

    // On macOS 27, moves rewrite MenuBarAgent's order once the user lets
    // Tuckaway into it; until then they fall back to synthesized drags.
    private func updateLayoutAccessButton() {
        let store = MenuBarLayoutStore.shared
        layoutAccessButton.isHidden = !store.isSupported || store.hasAccess
    }

    @objc func layoutAccessPressed() {
        requestLayoutAccess(view.window) { [weak self] granted in
            // Cancelled: nothing went wrong.
            guard let self, let granted else { return }
            self.updateLayoutAccessButton()
            self.statusLabel.stringValue = granted
                ? "Tuckaway can now arrange your menu bar.".localized
                : "Choose the “com.apple.MenuBar” folder to let Tuckaway arrange your menu bar.".localized
            VoiceOver.announce(self.statusLabel.stringValue)
        }
    }

    private func refresh() {
        // Now, not once a scan already running is done: a move that fails until
        // then still has something to say.
        forgetFailedMove()
        wasReadAgain = false
        scan(quiet: false)
    }

    // What the lists show may still be wrong.
    func forgetFailedMove() {
        moveFailure = nil
        failedMove = nil
    }

    // `quiet` re-checks the real menu bar after a move without the scanning
    // status, and leaves the lists alone unless they turned out to be wrong.
    private func scan(quiet: Bool) {
        guard !isScanning else {
            // Leaving ended item management, so the bar needs readying again.
            if quiet { needsQuietRefresh = true } else { needsRefresh = true }
            return
        }
        guard let read = barReader() else { return }
        isScanning = true
        isScanningOpenly = !quiet
        if !quiet {
            showAccess(needed: !isTrusted())
            refreshButton.isEnabled = false
            statusLabel.stringValue = "Scanning menu bar items…".localized
        }
        read { [weak self] scan in
            guard let self else { return }
            // A drop that landed while scanning makes this result stale, and so does one
            // before the user left and came back.
            if self.movesInFlight > 0 || self.needsQuietRefresh || self.needsRefresh {
                if !quiet && self.isShown { self.needsOpenRescan = true }
                return self.endScan()
            }
            // Behind a full-screen app every app says it has no icons.
            guard let scan, !scan.items.isEmpty || self.allItems.isEmpty || !self.isTrusted() else {
                self.barWasNotRead(quiet: quiet)
                return self.endScan()
            }
            self.apply(found: scan.items, busyApps: scan.busyApps, accessibilityTrusted: self.isTrusted(), onlyIfChanged: quiet)
        }
    }

    // After moves that worked the lists still stand. After one that failed the bar
    // gets a second try.
    private func barWasNotRead(quiet: Bool) {
        guard isShown else { return }
        if needsReading, !wasReadAgain {
            wasReadAgain = true
            if quiet { needsQuietRefresh = true } else { needsOpenRescan = true }
            return
        }
        guard !quiet || needsReading else { return }
        wasReadAgain = false
        isBarUnread = true
        showStatus(idleStatus)
        // The failed move has been read out already.
        if accessView.isHidden { VoiceOver.announce(idleStatus) } else { announceStatus() }
    }

    // Reads the real bar, or gives nil when it has no place for the arrow. Nil
    // itself without a status bar controller, as in tests, which replace it.
    lazy var barReader: () -> ((@escaping (Scan?) -> Void) -> Void)? = { [weak self] in
        guard let controller = (NSApp.delegate as? AppDelegate)?.statusBarController else { return nil }
        return { self?.readBar(controller, completion: $0) }
    }

    private func readBar(_ controller: StatusBarController, completion: @escaping (Scan?) -> Void) {
        controller.prepareForItemManagement { [weak self] layout in
            guard let self else { return }
            guard let layout else { return completion(nil) }
            self.layout = layout
            let ownPID = ProcessInfo.processInfo.processIdentifier
            let apps = NSWorkspace.shared.runningApplications
                .filter { $0.processIdentifier != ownPID }
                .map {
                    AppSnapshot(
                        pid: $0.processIdentifier,
                        bundleIdentifier: $0.bundleIdentifier,
                        name: $0.localizedName ?? "Unknown".localized,
                        icon: $0.icon,
                        isAppBundle: $0.bundleURL?.pathExtension == "app"
                    )
                }

            let kept = controller.keptVisibleApps
            DispatchQueue.global(qos: .userInitiated).async {
                let scan = Self.scanItems(layout: layout, apps: apps, kept: kept)
                DispatchQueue.main.async { completion(scan) }
            }
        }
    }

    struct Scan {
        var items: [ManagedMenuBarItem] = []
        // Names of apps that didn't answer, and may have icons.
        var busyApps: [String] = []
    }

    private static func scanItems(layout: MenuBarManagementLayout, apps: [AppSnapshot], kept: Set<String>) -> Scan {
        var perApp = [AccessibilityAnswer<[ManagedMenuBarItem]>](repeating: .nothing, count: apps.count)
        let lock = NSLock()
        DispatchQueue.concurrentPerform(iterations: apps.count) { index in
            let answer = AccessibilityAnswer.asking(limits: apps[index].isAppBundle ? [0.25, 1] : [0.25],
                                                    fuller: { $0.count > $1.count ? $0 : $1 }) {
                scanItems(of: apps[index], layout: layout, kept: kept, limit: $0)
            }
            lock.lock()
            perApp[index] = answer
            lock.unlock()
        }
        var scan = Scan()
        for (app, answer) in zip(apps, perApp) {
            switch answer {
            case .value(let items): scan.items += items
            case .busy(let items):
                scan.items += items ?? []
                if app.isAppBundle { scan.busyApps.append(app.name) }
            case .nothing: break
            }
        }
        return scan
    }

    // An app kept visible (see NewMenuBarAppTracker) is listed as Visible
    // wherever its icons sit.
    private static func scanItems(of app: AppSnapshot, layout: MenuBarManagementLayout, kept: Set<String>,
                                  limit: Float) -> AccessibilityAnswer<[ManagedMenuBarItem]> {
        var found: [ManagedMenuBarItem] = []
        var isBusy = false
        func read(_ attribute: String, of element: AXUIElement) -> AnyObject? {
            guard !isBusy else { return nil }
            // The limit holds for one element, not for those read from it. Moving
            // an icon reads it again, with the usual one.
            AXUIElementSetMessagingTimeout(element, limit)
            defer { AXUIElementSetMessagingTimeout(element, 0) }
            let asked = ProcessInfo.processInfo.systemUptime
            var value: AnyObject?
            let error = AXUIElementCopyAttributeValue(element, attribute as CFString, &value)
            if error == .success { return value }
            if case .busy = AccessibilityAnswer<Never>(error, took: ProcessInfo.processInfo.systemUptime - asked, limit: limit) {
                isBusy = true
            }
            return nil
        }

        guard let extras = read("AXExtrasMenuBar", of: AXUIElementCreateApplication(app.pid)),
              CFGetTypeID(extras) == AXUIElementGetTypeID(),
              let children = read(kAXChildrenAttribute, of: extras as! AXUIElement) as? [AXUIElement]
        else { return isBusy ? .busy(nil) : .nothing }

        for (index, element) in children.enumerated() where !isBusy {
            guard let position = point(from: read(kAXPositionAttribute, of: element)),
                  let size = size(from: read(kAXSizeAttribute, of: element)),
                  size.width > 2, size.height > 2
            else { continue }
            let title = read(kAXTitleAttribute, of: element) as? String
                ?? read(kAXDescriptionAttribute, of: element) as? String
                ?? ""
            let isLTR = Constant.isUsingLTRLanguage
            let section = app.bundleIdentifier.map(kept.contains) == true ? .visible
                : MenuBarSection.of(centerX: MenuBarLayoutResolver.x(of: CGRect(origin: position, size: size),
                                                                       alignedWith: layout.separatorFrame,
                                                                       displays: layout.displays,
                                                                       isLTR: isLTR),
                                    hiddenBoundaryX: isLTR ? layout.separatorFrame.minX : layout.separatorFrame.maxX,
                                    alwaysHiddenBoundaryX: isLTR ? layout.alwaysHiddenFrame?.minX : layout.alwaysHiddenFrame?.maxX,
                                    isLTR: isLTR)
            found.append(ManagedMenuBarItem(
                id: "\(app.pid)-\(index)",
                element: element,
                bundleIdentifier: app.bundleIdentifier,
                appName: app.name,
                title: title,
                icon: app.icon,
                position: position,
                size: size,
                section: section
            ))
        }
        return isBusy ? .busy(found.isEmpty ? nil : found) : .value(found)
    }

    func apply(found: [ManagedMenuBarItem], busyApps: [String] = [], accessibilityTrusted: Bool, onlyIfChanged: Bool = false) {
        let ordered = found.sorted { $0.position.x < $1.position.x }
        let rows = MenuBarEngineFactory.usesNativeVisibility ? Self.groupedByApp(ordered) : ordered
        var newItems: [MenuBarSection: [ManagedMenuBarItem]] = [:]
        for section in MenuBarSection.leftToRight {
            newItems[section] = rows.filter { $0.section == section }
        }
        let changed = MenuBarSection.leftToRight.contains { section in
            newItems[section, default: []].map(\.id) != itemsBySection[section, default: []].map(\.id)
        }
        let selected = tables.values.compactMap { table in
            items(for: table).indices.contains(table.selectedRow) ? (items(for: table)[table.selectedRow].id, table) : nil
        }
        // Fresh frames either way, so the next move aims at where items really are.
        itemsBySection = newItems
        if changed || !onlyIfChanged {
            tables.values.forEach {
                $0.reloadData()
                $0.deselectAll(nil)
            }
            // Two may end up in one list; the one in focus goes last and stays.
            let focused = view.window?.firstResponder
            selected.filter { $0.1 !== focused }.forEach { select($0, insteadOfIn: $1) }
            selected.filter { $0.1 === focused }.forEach { select($0, insteadOfIn: $1) }
        }
        updateCounts()
        // Allowed during the scan, which found nothing without it: scan again
        // below, or once the user is back.
        let allowedMeanwhile = found.isEmpty && accessibilityTrusted && !accessView.isHidden
        let needsAccess = found.isEmpty && !accessibilityTrusted
        // Already asking: Grant Access, pressed during the scan, changed what it says.
        if !allowedMeanwhile, needsAccess == accessView.isHidden { showAccess(needed: needsAccess) }
        let failed = failedMove, wasUnread = isBarUnread
        failedMove = nil
        movedIntoVisible = []
        needsReading = false
        wasReadAgain = false
        isBarUnread = false
        // Not if its app is too busy to answer.
        if let failed, found.contains(where: { $0.id == failed.id }) {
            moveFailure = String(format: "Couldn’t place %@ exactly; the lists show where it ended up.".localized, failed.primaryName)
        }
        // A quiet re-check keeps any message a failed move just showed.
        let busyChanged = busyApps != self.busyApps
        self.busyApps = busyApps
        if !onlyIfChanged || found.isEmpty || busyChanged || failed != nil || wasUnread {
            let status = found.isEmpty && busyApps.isEmpty
                ? "No manageable menu bar items were found.".localized
                : idleStatus
            showStatus(status)
        }
        if !onlyIfChanged, found.isEmpty || !busyApps.isEmpty, !allowedMeanwhile { announceStatus() }
        // The failed move has been read out already.
        if onlyIfChanged, busyChanged, !busyApps.isEmpty { VoiceOver.announce(idleStatus) }
        endScan()
        if allowedMeanwhile, isShown { accessMayHaveChanged() }
    }

    private func endScan() {
        isScanning = false
        isScanningOpenly = false
        refreshButton.isEnabled = true
        // While icons move, only leaving and coming back needs one now, to ready
        // the bar again. The last move to end asks for the others.
        guard needsRefresh || movesInFlight == 0 && (needsOpenRescan || needsQuietRefresh) else {
            needsQuietRefresh = false
            return
        }
        startOver()
    }

    private func startOver() {
        let quiet = !needsRefresh && !needsOpenRescan
        needsRefresh = false
        needsQuietRefresh = false
        needsOpenRescan = false
        scan(quiet: quiet)
    }

    // One row per app, standing for its leftmost icon. macOS's own items are
    // kept visible one by one, so they aren't grouped.
    private static func groupedByApp(_ items: [ManagedMenuBarItem]) -> [ManagedMenuBarItem] {
        let groups = MenuBarItemGrouping.grouped(items, key: { item in
            guard let bundle = item.bundleIdentifier,
                  !item.isSystemMenuExtra,
                  !MenuBarLayoutResolver.systemItemOwners.contains(bundle) else { return nil }
            return bundle
        }, section: { $0.section })
        return groups.map { group in
            var row = group.items[0].moved(to: group.section)
            row.siblings = group.items.dropFirst().map(\.element)
            row.lastCenter = group.items.last?.center
            row.isSplit = group.items.contains { $0.section != group.section }
            return row
        }
    }

    private static func point(from value: AnyObject?) -> CGPoint? {
        guard let value, CFGetTypeID(value) == AXValueGetTypeID() else { return nil }
        var point = CGPoint.zero
        return AXValueGetValue(value as! AXValue, .cgPoint, &point) ? point : nil
    }

    private static func size(from value: AnyObject?) -> CGSize? {
        guard let value, CFGetTypeID(value) == AXValueGetTypeID() else { return nil }
        var size = CGSize.zero
        return AXValueGetValue(value as! AXValue, .cgSize, &size) ? size : nil
    }

    private func section(of table: NSTableView) -> MenuBarSection {
        tables.first { $0.value === table }!.key
    }

    private func items(for table: NSTableView) -> [ManagedMenuBarItem] {
        itemsBySection[section(of: table), default: []]
    }

    private var allItems: [ManagedMenuBarItem] {
        MenuBarSection.leftToRight.flatMap { itemsBySection[$0, default: []] }
    }

    private func updateCounts() {
        for section in MenuBarSection.leftToRight {
            let count = itemsBySection[section, default: []].count
            countLabels[section]?.stringValue = "\(count)"
            tables[section]?.setAccessibilityLabel("\(Self.title(of: section)), \(count)")
            emptyLabels[section]?.isHidden = count > 0 || allItems.isEmpty
        }
    }

    // Keys act on the selected row of the list in focus, so both follow the icon.
    private func select(_ id: String, insteadOfIn table: NSTableView) {
        for list in tables.values {
            guard let row = items(for: list).firstIndex(where: { $0.id == id }) else { continue }
            list.selectRowIndexes([row], byExtendingSelection: false)
            if list !== table, let window = table.window, window.firstResponder === table { window.makeFirstResponder(list) }
        }
    }

    // Updates the lists at once, then makes the real menu bar match in the
    // background. A quiet re-scan afterwards corrects the lists if macOS put
    // the item somewhere else.
    private func move(_ item: ManagedMenuBarItem, to table: NSTableView, row: Int) {
        let toSection = section(of: table)
        let fromTable = tables[item.section]!
        let controller = (NSApp.delegate as? AppDelegate)?.statusBarController
        var pid: pid_t = 0
        AXUIElementGetPid(item.element, &pid)
        let bundle = NSRunningApplication(processIdentifier: pid)?.bundleIdentifier
        let action = MenuBarItemMovePlan.action(from: item.section, to: toSection,
                                                isKept: bundle.map { controller?.keptVisibleApps.contains($0) == true } ?? false,
                                                marksVisibleApps: MenuBarEngineFactory.usesNativeVisibility && bundle != nil
                                                    && !MenuBarLayoutStore.shared.hasAccess)
        let destinationIDs = MenuBarItemMovePlan.inserting(item.id, into: items(for: table).map(\.id), aboveRow: row)
        guard let newIndex = destinationIDs.firstIndex(of: item.id) else { return }
        let oldIndex = items(for: fromTable).firstIndex { $0.id == item.id }
        let wasSelected = oldIndex == fromTable.selectedRow
        if fromTable === table && oldIndex == newIndex { return }

        let movedItem = item.moved(to: toSection)
        let lookup = Dictionary(allItems.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let destination = destinationIDs.compactMap { $0 == item.id ? movedItem : lookup[$0] }
        let onHiddenSideOfArrow = visibleByName(in: destination.filter { $0.id != item.id })
        let anchor = MenuBarItemMovePlan.anchor(for: item.id, in: destinationIDs, excluding: onHiddenSideOfArrow,
                                                split: splitApps(in: destination), isLTR: isLTR)
        // Of the arrow or the separator: into another list, or, kept by name or split,
        // from the hidden side.
        let changesSide = item.section != toSection || item.isSplit || !visibleByName(in: [item], anyIcon: true).isEmpty
        let anchorElement: AXUIElement? = {
            switch anchor {
            case .before(let id): return lookup[id]?.element
            // A grouped row ends at its app's rightmost icon.
            case .after(let id): return lookup[id]?.elements.last
            case .emptyList: return nil
            }
        }()

        if fromTable === table {
            setItems(destination, for: table)
            if let oldIndex { table.moveRow(at: oldIndex, to: newIndex) }
        } else {
            setItems(items(for: fromTable).filter { $0.id != item.id }, for: fromTable)
            setItems(destination, for: table)
            if let oldIndex { fromTable.removeRows(at: IndexSet(integer: oldIndex), withAnimation: .effectFade) }
            table.insertRows(at: IndexSet(integer: newIndex), withAnimation: .effectGap)
        }
        if wasSelected {
            select(item.id, insteadOfIn: fromTable)
            table.scrollRowToVisible(newIndex)
        }
        updateCounts()
        // An earlier move's failure says nothing about this one.
        forgetFailedMove()
        statusLabel.stringValue = idleStatus
        // With no action the bar stays as it is, and so will the list.
        if action != .none {
            VoiceOver.announce(fromTable === table ? "\(item.primaryName), \(newIndex + 1)/\(destination.count)"
                               : "\(item.primaryName), \(Self.title(of: toSection))")
        }

        switch action {
        case .keepVisible:
            if let bundle { controller?.keepVisible(bundle) }
            // A scan going on still counts it as hidden.
            if isScanning { needsQuietRefresh = true }
            return
        case .none:
            return
        case .stopKeepingAndDrag:
            if let bundle { controller?.stopKeepingVisible(bundle, changingProfile: !MenuBarLayoutStore.shared.hasAccess) }
        case .drag:
            break
        }

        movesInFlight += 1
        let isNewlyVisible = toSection == .visible && movedIntoVisible.insert(item.id).inserted
        // An empty list has no neighbour; aim at Tuckaway's own boundary item
        // instead: the always-hidden separator for Always Hidden, the separator
        // (or, on macOS 27, the arrow) for Hidden, the arrow for Visible.
        let edge = (side: toSection.emptyListSide(isLTR: isLTR),
                    autosaveName: toSection == .alwaysHidden ? "hiddenbar_terminate" : "hiddenbar_expandcollapse")
        let side: MenuBarDropSide
        let anchorNames: [String]
        switch anchor {
        case .before(let id):
            side = .before
            anchorNames = lookup[id].map { Self.appNames(of: $0.element) } ?? []
        case .after(let id):
            side = .after
            anchorNames = lookup[id].map { Self.appNames(of: $0.element) } ?? []
        case .emptyList:
            side = edge.side
            anchorNames = []
        }
        let placements = MenuBarItemMovePlan.placements(of: item.elements, side, of: anchorElement)
        let movingNames = Self.appNames(of: item.element)
        moveInBar { [weak self] in
            // Rewriting MenuBarAgent's order places the whole app at once; the
            // drags below then only check it, or take over if it didn't land.
            // Read now: an earlier move may have placed it since the last scan.
            let origin = MenuBarItemDragger.frame(of: item.element)?.origin ?? item.position
            if Self.writePosition(of: movingNames, side, of: anchorNames, orBeside: changesSide || anchorNames.isEmpty ? edge : nil) {
                Self.waitForMove(of: item.element, from: origin)
            }
            var settled = true
            for placement in placements {
                settled = MenuBarItemDragger.move(placement.element, side, of: placement.anchor) {
                    DispatchQueue.main.sync {
                        let layout = (NSApp.delegate as? AppDelegate)?.statusBarController.currentManagementLayout()
                        return layout?.boundaryFrame(of: toSection)
                    }
                } && settled
            }
            DispatchQueue.main.async {
                guard let self else { return }
                if !settled { self.moveDidFail(item, wasNewlyVisible: isNewlyVisible) }
                self.moveDidFinish()
            }
        }
    }

    // An icon an earlier move brought into Visible is still there, unless another
    // took it out again.
    func moveDidFail(_ item: ManagedMenuBarItem, wasNewlyVisible: Bool = false) {
        let failure = String(format: "Couldn’t place %@ exactly.".localized, item.primaryName)
        moveFailure = failure
        failedMove = item
        if wasNewlyVisible || item.section != .visible { movedIntoVisible.remove(item.id) }
        needsReading = true
        wasReadAgain = false
        showStatus(idleStatus)
        VoiceOver.announce(failure)
    }

    func moveDidFinish() {
        movesInFlight -= 1
        guard movesInFlight == 0 else { return }
        // A refresh puts the bar back into item management (expanded,
        // no auto-collapse); once this tab is left nothing would
        // end that again.
        if isShown {
            if isScanning { needsQuietRefresh = true } else { startOver() }
        } else {
            endItemManagement()
        }
    }

    // The names MenuBarAgent may key an app's items by: its bundle identifier
    // and executable name. Nil is Tuckaway itself.
    private static func appNames(of element: AXUIElement?) -> [String] {
        var pid = ProcessInfo.processInfo.processIdentifier
        if let element { AXUIElementGetPid(element, &pid) }
        guard let app = NSRunningApplication(processIdentifier: pid) else { return [] }
        return [app.bundleIdentifier, app.executableURL?.lastPathComponent].compactMap { $0 }
    }

    private static func writePosition(of movingNames: [String], _ side: MenuBarDropSide, of anchorNames: [String],
                                      orBeside edge: (side: MenuBarDropSide, autosaveName: String)?) -> Bool {
        let store = MenuBarLayoutStore.shared
        guard store.hasAccess, let table = store.table() else { return false }
        let moving = MenuBarPositionPlan.keys(in: table, forAppsNamed: movingNames)
        let anchor = MenuBarPositionPlan.keys(in: table, forAppsNamed: anchorNames)
        let own = MenuBarPositionPlan.keys(in: table, forAppsNamed: appNames(of: nil))
        guard !moving.isEmpty,
              let weights = MenuBarPositionPlan.weights(moving: moving, side, of: anchor, orBeside: edge.map { edge in
                  (edge.side, own.filter { $0.hasSuffix("::" + edge.autosaveName) })
              }, in: table)
        else { return false }
        return store.write(weights)
    }

    // MenuBarAgent slides the icons over; the drags' own check must not read
    // the bar before that starts.
    private static func waitForMove(of element: AXUIElement, from origin: CGPoint) {
        let deadline = Date().addingTimeInterval(1)
        while Date() < deadline {
            if let frame = MenuBarItemDragger.frame(of: element), abs(frame.minX - origin.x) > 1 { return }
            usleep(30_000)
        }
    }

    private func setItems(_ items: [ManagedMenuBarItem], for table: NSTableView) {
        itemsBySection[section(of: table)] = items
    }

    // MARK: Moving without dragging

    private var shownSections: [MenuBarSection] {
        MenuBarSection.leftToRight.filter { $0 != .alwaysHidden || Preferences.alwaysHiddenSectionEnabled }
    }

    // By identifier: the lists may have been read again since the menu opened.
    private func moveItem(id: String, to section: MenuBarSection) {
        guard let item = allItems.first(where: { $0.id == id }), item.section != section, let table = tables[section] else { return }
        move(item, to: table, row: MenuBarItemMovePlan.row(movingFrom: item.section, to: section, count: items(for: table).count,
                                                              isLTR: Constant.isUsingLTRLanguage))
    }

    @objc private func movePicked(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? String, let section = MenuBarSection(rawValue: sender.tag) else { return }
        moveItem(id: id, to: section)
    }

    // Listed as Visible while their icons sit on the hidden side of the arrow.
    // Judged by the icon a row stands for, or with `anyIcon` by the most hidden one:
    // right to left an app's first icon may be past the arrow and others not.
    private func visibleByName(in items: [ManagedMenuBarItem], anyIcon: Bool = false) -> Set<String> {
        guard let arrowFrame = layout?.expandCollapseFrame else { return [] }
        let isLTR = isLTR
        let centers = items.filter { $0.section == .visible && !movedIntoVisible.contains($0.id) }.map { item in
            (item.id, MenuBarLayoutResolver.x(of: CGRect(origin: anyIcon ? item.outermostCenter(isLTR: isLTR) : item.center, size: .zero), alignedWith: arrowFrame,
                                              displays: layout?.displays ?? [], isLTR: isLTR))
        }
        return MenuBarItemMovePlan.visibleByName(Dictionary(centers, uniquingKeysWith: { first, _ in first }), arrow: arrowFrame,
                                                 marksVisibleApps: MenuBarEngineFactory.usesNativeVisibility, isLTR: isLTR)
    }

    // Also those kept by name, whose icons all count as visible.
    func splitApps(in items: [ManagedMenuBarItem]) -> Set<String> {
        Set(items.filter(\.isSplit).map(\.id)).union(visibleByName(in: items, anyIcon: true))
    }

    private func row(moving step: MenuBarItemMovePlan.Step, _ item: ManagedMenuBarItem) -> Int? {
        let items = itemsBySection[item.section, default: []]
        return MenuBarItemMovePlan.row(moving: step, item.id, in: items.map(\.id),
                                       skipping: visibleByName(in: items.filter { $0.id != item.id }))
    }

    // Within its list. An app kept visible by name has its icon on the hidden
    // side of the arrow, so its place among the visible ones can't be changed
    // unless Tuckaway may arrange the bar.
    private func steps(for item: ManagedMenuBarItem) -> [MenuBarItemMovePlan.Step] {
        if MenuBarEngineFactory.usesNativeVisibility, item.section == .visible, let bundle = item.bundleIdentifier,
           (NSApp.delegate as? AppDelegate)?.statusBarController?.keptVisibleApps.contains(bundle) == true,
           !MenuBarLayoutStore.shared.hasAccess { return [] }
        return [.up, .down].filter { row(moving: $0, item) != nil }
    }

    private static func title(of step: MenuBarItemMovePlan.Step) -> String {
        step == .up ? "Move Up".localized : "Move Down".localized
    }

    private func moveItem(id: String, _ step: MenuBarItemMovePlan.Step) {
        guard let item = allItems.first(where: { $0.id == id }), steps(for: item).contains(step), let table = tables[item.section],
              let row = row(moving: step, item) else { return }
        move(item, to: table, row: row)
    }

    @objc private func stepPicked(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? String, let step = MenuBarItemMovePlan.Step(rawValue: sender.tag) else { return }
        moveItem(id: id, step)
    }

    private func moveSelectedItem(in table: NSTableView, _ step: MenuBarItemMovePlan.Step) {
        let items = items(for: table)
        guard items.indices.contains(table.selectedRow) else { return }
        moveItem(id: items[table.selectedRow].id, step)
    }

    private func showMenuForSelectedRow(in table: NSTableView) {
        let row = table.selectedRow
        guard items(for: table).indices.contains(row), let menu = table.menu else { return }
        menuNeedsUpdate(menu)
        guard !menu.items.isEmpty else { return }
        let rect = table.rect(ofRow: row)
        popUp(menu, NSPoint(x: rect.minX + 8, y: rect.maxY), table)
    }

    func moveActions(for item: ManagedMenuBarItem) -> [NSAccessibilityCustomAction] {
        let stepActions = steps(for: item).map { step in
            NSAccessibilityCustomAction(name: Self.title(of: step)) { [weak self] in
                DispatchQueue.main.async { self?.moveItem(id: item.id, step) }
                return true
            }
        }
        return stepActions + shownSections.filter { $0 != item.section }.map { section in
            NSAccessibilityCustomAction(name: Self.title(of: section)) { [weak self] in
                guard let self else { return false }
                // Not from inside the Accessibility request: it changes the row.
                DispatchQueue.main.async { self.moveItem(id: item.id, to: section) }
                return true
            }
        }
    }
}

private final class PassthroughLabel: NSTextField {
    override func hitTest(_ point: NSPoint) -> NSView? {
        nil
    }
}

private final class MenuBarItemsTableView: NSTableView {
    var onMoveSelection: ((MenuBarItemMovePlan.Step) -> Void)?
    var onOpenMenu: (() -> Void)?

    override func keyDown(with event: NSEvent) {
        guard selectedRow >= 0 else {
            super.keyDown(with: event)
            return
        }
        let mods = event.modifierFlags.intersection([.command, .option, .control, .shift])
        if mods == .option {
            switch event.keyCode {
            case 126: // Up Arrow
                onMoveSelection?(.up)
                return
            case 125: // Down Arrow
                onMoveSelection?(.down)
                return
            default:
                break
            }
        } else if mods.isEmpty {
            let isReturn = event.keyCode == 36 || event.keyCode == 76 || event.charactersIgnoringModifiers == "\r"
            let isSpace = event.keyCode == 49 || event.charactersIgnoringModifiers == " "
            if isReturn || isSpace {
                onOpenMenu?()
                return
            }
        }
        super.keyDown(with: event)
    }
}

private final class MenuBarItemCell: NSTableCellView {
    // Name and detail, shown on pointing at the row when they don't fit.
    var fullName = ""
    weak var content: NSStackView?

    override func layout() {
        super.layout()
        guard let content else { return }
        toolTip = content.fittingSize.width > bounds.width - 4 ? fullName : nil
    }

    var moveActions: () -> [NSAccessibilityCustomAction] = { [] }

    override func accessibilityCustomActions() -> [NSAccessibilityCustomAction]? {
        moveActions()
    }
}

// The row's menu, also for the keyboard and VoiceOver: the list it's in is
// checked, and picking another one moves it there.
extension MenuBarItemManagerViewController: NSMenuDelegate {
    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        guard let table = tables.values.first(where: { $0.menu === menu }) else { return }
        let isClick = [.leftMouseDown, .rightMouseDown].contains(currentEventType())
        let row = MenuBarItemMovePlan.menuRow(clicked: table.clickedRow, selected: table.selectedRow, isClick: isClick)
        let items = items(for: table)
        guard items.indices.contains(row) else { return }
        for section in shownSections {
            let entry = NSMenuItem(title: Self.title(of: section), action: #selector(movePicked(_:)), keyEquivalent: "")
            entry.target = self
            entry.tag = section.rawValue
            entry.representedObject = items[row].id
            entry.state = section == items[row].section ? .on : .off
            menu.addItem(entry)
        }
        let steps = steps(for: items[row])
        if !steps.isEmpty { menu.addItem(.separator()) }
        for step in steps {
            let entry = NSMenuItem(title: Self.title(of: step), action: #selector(stepPicked(_:)), keyEquivalent: "")
            entry.target = self
            entry.tag = step.rawValue
            entry.representedObject = items[row].id
            menu.addItem(entry)
        }
    }
}

extension MenuBarItemManagerViewController: NSTableViewDataSource, NSTableViewDelegate {
    func numberOfRows(in tableView: NSTableView) -> Int {
        items(for: tableView).count
    }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        let item = items(for: tableView)[row]
        let cell = MenuBarItemCell()
        cell.moveActions = { [weak self] in
            // Its row, and what it can do, change without a new cell.
            guard let self, let current = self.allItems.first(where: { $0.id == item.id }) else { return [] }
            return self.moveActions(for: current)
        }
        let imageView = NSImageView()
        imageView.image = item.icon
        imageView.imageScaling = .scaleProportionallyDown
        imageView.hideFromVoiceOver()
        let label = NSTextField(labelWithString: item.primaryName)
        label.lineBreakMode = .byTruncatingTail
        label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        let detail = NSTextField(labelWithString: item.secondaryName ?? "")
        detail.textColor = .secondaryLabelColor
        detail.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        detail.lineBreakMode = .byTruncatingTail
        detail.setContentCompressionResistancePriority(.defaultLow - 1, for: .horizontal)
        detail.isHidden = item.secondaryName == nil
        let stack = NSStackView(views: [imageView, label, detail])
        stack.orientation = .horizontal
        stack.alignment = .centerY
        stack.spacing = 6
        stack.translatesAutoresizingMaskIntoConstraints = false
        cell.addSubview(stack)
        cell.content = stack
        cell.fullName = [item.primaryName, item.secondaryName].compactMap { $0 }.joined(separator: "\n")
        NSLayoutConstraint.activate([
            imageView.widthAnchor.constraint(equalToConstant: 18),
            imageView.heightAnchor.constraint(equalToConstant: 18),
            stack.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 2),
            stack.trailingAnchor.constraint(lessThanOrEqualTo: cell.trailingAnchor, constant: -2),
            stack.centerYAnchor.constraint(equalTo: cell.centerYAnchor)
        ])
        return cell
    }

    func tableView(_ tableView: NSTableView, pasteboardWriterForRow row: Int) -> NSPasteboardWriting? {
        let pasteboardItem = NSPasteboardItem()
        pasteboardItem.setString(items(for: tableView)[row].id, forType: Drag.type)
        return pasteboardItem
    }

    func tableView(_ tableView: NSTableView, validateDrop info: NSDraggingInfo, proposedRow row: Int, proposedDropOperation dropOperation: NSTableView.DropOperation) -> NSDragOperation {
        tableView.setDropRow(row, dropOperation: .above)
        return .move
    }

    func tableView(_ tableView: NSTableView, acceptDrop info: NSDraggingInfo, row: Int, dropOperation: NSTableView.DropOperation) -> Bool {
        guard let id = info.draggingPasteboard.string(forType: Drag.type),
              let item = allItems.first(where: { $0.id == id })
        else { return false }
        move(item, to: tableView, row: row)
        return true
    }
}
