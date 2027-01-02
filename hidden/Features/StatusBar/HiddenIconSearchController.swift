//
//  HiddenIconSearchController.swift
//  Tuckaway
//

import AppKit

// Find Hidden Icon: a small panel under the arrow that lists the hidden icons
// by name. Typing filters the list, the arrow keys move the selection, Return
// opens the selected icon and Esc closes the panel. It shows names and app
// icons rather than captures, so it needs no Screen Recording.
class HiddenIconSearchController: NSObject, NSSearchFieldDelegate, NSWindowDelegate {
    struct Entry {
        let name: String
        let icon: NSImage?
        // The icon's Accessibility frame, where the click goes.
        let frame: CGRect
    }

    private static let maxRows = 8
    private static let rowHeight: CGFloat = 26
    private static let width: CGFloat = 280

    private let panel: KeyablePopoverPanel
    private let searchField = NSSearchField()
    private let rows = NSStackView()
    private let emptyLabel = NSTextField(labelWithString: "")
    private var entries: [Entry] = []
    // Every match; the list shows `maxRows` of them, from `firstRow`.
    private var matches: [Entry] = []
    private var firstRow = 0
    private var selection = 0
    private var lastQuery = ""
    private var onOpen: ((Entry) -> Void)?
    // Replaced by tests, so no panel shows.
    var present: (NSPanel) -> Void = { $0.makeKeyAndOrderFront(nil) }

    var panelForTesting: NSPanel {
        panel
    }

    var searchFieldForTesting: NSSearchField {
        searchField
    }

    var rowButtonsForTesting: [NSButton] {
        rows.arrangedSubviews.compactMap { $0 as? NSButton }
    }

    var selectedIndexForTesting: Int {
        selection
    }

    var rowTitles: [String] {
        rowButtonsForTesting.map(\.title)
    }

    var isVisible: Bool {
        panel.isVisible
    }

    override init() {
        panel = KeyablePopoverPanel(
            contentRect: NSRect(x: 0, y: 0, width: Self.width, height: 100),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: true
        )
        super.init()

        let background = PopoverPanelBackgroundView()

        searchField.placeholderString = "Search hidden icons".localized
        searchField.setAccessibilityLabel("Search hidden icons".localized)
        searchField.delegate = self
        searchField.target = self
        searchField.action = #selector(searchFieldAction)
        searchField.sendsSearchStringImmediately = true
        rows.orientation = .vertical
        rows.alignment = .leading
        rows.spacing = 0
        emptyLabel.textColor = .secondaryLabelColor
        emptyLabel.font = .systemFont(ofSize: NSFont.smallSystemFontSize)

        let content = NSStackView(views: [searchField, rows, emptyLabel])
        content.orientation = .vertical
        content.alignment = .leading
        content.spacing = 8
        content.edgeInsets = NSEdgeInsets(top: 10, left: 10, bottom: 10, right: 10)
        background.addSubview(content)
        content.translatesAutoresizingMaskIntoConstraints = false
        searchField.translatesAutoresizingMaskIntoConstraints = false
        rows.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            content.leadingAnchor.constraint(equalTo: background.leadingAnchor),
            content.trailingAnchor.constraint(equalTo: background.trailingAnchor),
            content.topAnchor.constraint(equalTo: background.topAnchor),
            content.bottomAnchor.constraint(equalTo: background.bottomAnchor),
            searchField.widthAnchor.constraint(equalToConstant: Self.width - 20),
            rows.widthAnchor.constraint(equalTo: searchField.widthAnchor),
        ])

        panel.contentView = background
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = true
        panel.hidesOnDeactivate = false
        panel.isMovable = false
        panel.isReleasedWhenClosed = false
        panel.level = .statusBar
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        panel.autorecalculatesKeyViewLoop = true
        panel.initialFirstResponder = searchField
        panel.setAccessibilityRole(.popover)
        panel.setAccessibilityLabel("Find Hidden Icon".localized)
        panel.delegate = self
        panel.onCancel = { [weak self] in self?.hide() }
    }

    func show(entries: [Entry], below arrowFrame: CGRect, on screen: NSScreen, onOpen: @escaping (Entry) -> Void) {
        self.entries = entries
        self.onOpen = onOpen
        // Setting the text in code doesn't call controlTextDidChange.
        searchField.stringValue = ""
        selection = 0
        emptyLabel.stringValue = "No hidden icons".localized
        update()
        panel.place(below: arrowFrame, on: screen)
        present(panel)
        panel.makeFirstResponder(searchField)
        announceSelection()
    }

    func hide() {
        panel.orderOut(nil)
        onOpen = nil
    }

    private func update() {
        let query = searchField.stringValue
        lastQuery = query
        matches = HiddenIconSearch.matches(entries, query: query, name: \.name)
        selection = min(selection, max(matches.count - 1, 0))
        // Scroll just enough to keep the selection in the list.
        firstRow = min(max(firstRow, selection - Self.maxRows + 1), selection)
        let hadRowFocus = rows.arrangedSubviews.contains { $0 === panel.firstResponder }
        rows.arrangedSubviews.forEach { $0.removeFromSuperview() }
        for (index, entry) in matches.enumerated().dropFirst(firstRow).prefix(Self.maxRows) {
            rows.addArrangedSubview(row(for: entry, index: index))
        }
        if hadRowFocus {
            let target = rowButtonsForTesting.first { $0.tag == selection } ?? searchField
            panel.makeFirstResponder(target)
        }
        emptyLabel.isHidden = !matches.isEmpty
        if !entries.isEmpty {
            emptyLabel.stringValue = "No matches".localized
        }
        // Keep the top edge under the menu bar while the list changes height.
        if panel.isVisible {
            let top = panel.frame.maxY
            panel.contentView?.layoutSubtreeIfNeeded()
            let size = panel.contentView?.fittingSize ?? panel.frame.size
            panel.setFrame(NSRect(x: panel.frame.minX, y: top - size.height, width: size.width, height: size.height), display: true)
        }
    }

    private func row(for entry: Entry, index: Int) -> NSView {
        // Copy before resizing so the shared NSRunningApplication icon isn't mutated.
        let icon = entry.icon?.copy() as? NSImage
        icon?.size = NSSize(width: 18, height: 18)
        let button = SearchRowButton(title: entry.name, image: icon ?? NSImage(), target: self, action: #selector(rowClicked(_:)))
        button.tag = index
        button.isBordered = false
        button.imagePosition = icon == nil ? .noImage : .imageLeading
        button.imageScaling = .scaleProportionallyDown
        button.alignment = .natural
        button.lineBreakMode = .byTruncatingTail
        button.toolTip = entry.name
        button.wantsLayer = true
        button.layer?.cornerRadius = 5
        button.isSelectedRow = index == selection
        button.onFocus = { [weak self, weak button] in
            guard let self, let button else { return }
            self.selection = button.tag
            for view in self.rows.arrangedSubviews {
                if let rowButton = view as? SearchRowButton {
                    rowButton.isSelectedRow = rowButton.tag == button.tag
                }
            }
        }
        button.onMoveSelection = { [weak self, weak button] delta in
            guard let self else { return }
            if let button, self.panel.firstResponder === button {
                self.selection = button.tag
            }
            self.moveSelection(by: delta)
        }
        button.onConfirm = { [weak self, weak button] in
            guard let self else { return }
            if let button, self.panel.firstResponder === button {
                self.selection = button.tag
            }
            self.open()
        }
        button.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            button.heightAnchor.constraint(equalToConstant: Self.rowHeight),
            button.widthAnchor.constraint(equalToConstant: Self.width - 20),
        ])
        return button
    }

    @objc private func searchFieldAction() {
        // Clearing with the cancel button while a row has focus skips controlTextDidChange.
        guard searchField.stringValue != lastQuery else { return }
        selection = 0
        update()
        announceSelection()
    }

    private func moveSelection(by delta: Int) {
        selection = min(max(selection + delta, 0), max(matches.count - 1, 0))
        update()
        announceSelection()
    }

    @objc private func rowClicked(_ sender: NSButton) {
        selection = sender.tag
        open()
    }

    private func open() {
        guard matches.indices.contains(selection) else { return }
        let entry = matches[selection]
        let onOpen = self.onOpen
        hide()
        onOpen?(entry)
    }

    // MARK: NSSearchFieldDelegate

    func controlTextDidChange(_ obj: Notification) {
        selection = 0
        update()
        announceSelection()
    }

    // The keyboard stays in the search field, so VoiceOver doesn't follow the
    // highlighted row by itself.
    private func announceSelection() {
        VoiceOver.announce(matches.indices.contains(selection) ? matches[selection].name : emptyLabel.stringValue)
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
        switch commandSelector {
        case #selector(NSResponder.moveDown(_:)):
            moveSelection(by: 1)
        case #selector(NSResponder.moveUp(_:)):
            moveSelection(by: -1)
        case #selector(NSResponder.insertNewline(_:)):
            open()
        case #selector(NSResponder.cancelOperation(_:)):
            hide()
        default:
            return false
        }
        return true
    }

    // MARK: NSWindowDelegate

    // Clicking anywhere else closes it, like a menu.
    func windowDidResignKey(_ notification: Notification) {
        hide()
    }
}

private final class SearchRowButton: NSButton {
    var isSelectedRow = false {
        didSet {
            contentTintColor = isSelectedRow ? .alternateSelectedControlTextColor : nil
            updateLayerBackground()
        }
    }
    var onFocus: (() -> Void)?
    var onMoveSelection: ((Int) -> Void)?
    var onConfirm: (() -> Void)?

    override func becomeFirstResponder() -> Bool {
        let became = super.becomeFirstResponder()
        if became {
            onFocus?()
        }
        return became
    }

    override func updateLayer() {
        super.updateLayer()
        updateLayerBackground()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateLayerBackground()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        updateLayerBackground()
    }

    private func updateLayerBackground() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            layer?.backgroundColor = isSelectedRow ? NSColor.selectedContentBackgroundColor.cgColor : nil
        }
    }

    override func keyDown(with event: NSEvent) {
        let mods = event.modifierFlags.intersection([.command, .option, .control])
        guard mods.isEmpty else {
            super.keyDown(with: event)
            return
        }
        switch event.keyCode {
        case 125: // Down Arrow
            onMoveSelection?(1)
        case 126: // Up Arrow
            onMoveSelection?(-1)
        case 36, 76: // Return, Enter
            onConfirm?()
        default:
            if event.charactersIgnoringModifiers == "\r" {
                onConfirm?()
            } else {
                super.keyDown(with: event)
            }
        }
    }
}
