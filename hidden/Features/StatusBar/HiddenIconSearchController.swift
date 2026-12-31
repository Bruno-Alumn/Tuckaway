//
//  HiddenIconSearchController.swift
//  Tuckaway
//

import AppKit

// Find Hidden Icon: a small panel under the arrow that lists the hidden icons
// by name. Typing filters the list, the arrow keys move the selection, Return
// opens the selected icon and Esc closes the panel. It shows names and app
// icons rather than captures, so it needs no Screen Recording.
final class HiddenIconSearchController: NSObject, NSSearchFieldDelegate, NSWindowDelegate {
    struct Entry {
        let name: String
        let icon: NSImage?
        // The icon's Accessibility frame, where the click goes.
        let frame: CGRect
    }

    private static let maxRows = 8
    private static let rowHeight: CGFloat = 26
    private static let width: CGFloat = 280

    private let panel: SearchPanel
    private let searchField = NSSearchField()
    private let content = NSStackView()
    private let rows = NSStackView()
    // Shown when there are more matches than rows, like the arrows of a long menu.
    private(set) lazy var moreAbove = moreButton("chevron.compact.up", #selector(showAbove))
    private(set) lazy var moreBelow = moreButton("chevron.compact.down", #selector(showBelow))
    private let emptyLabel = NSTextField(labelWithString: "")
    private var entries: [Entry] = []
    // Every match; the list shows `maxRows` of them, from `firstRow`.
    private var matches: [Entry] = []
    private var firstRow = 0
    private var selection = 0
    private var onOpen: ((Entry) -> Void)?
    // Replaced by tests, so no panel shows.
    var present: (NSPanel) -> Void = { $0.makeKeyAndOrderFront(nil) }

    var rowTitles: [String] {
        rows.arrangedSubviews.compactMap { ($0 as? NSButton)?.title }
    }

    var isVisible: Bool {
        panel.isVisible
    }

    override init() {
        panel = SearchPanel(
            contentRect: NSRect(x: 0, y: 0, width: Self.width, height: 100),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: true
        )
        super.init()

        let background = NSVisualEffectView()
        background.material = .popover
        background.state = .active
        background.wantsLayer = true
        background.layer?.cornerRadius = 10
        background.layer?.masksToBounds = true

        searchField.placeholderString = "Search hidden icons".localized
        searchField.delegate = self
        searchField.sendsSearchStringImmediately = true
        rows.orientation = .vertical
        rows.alignment = .leading
        rows.spacing = 0
        emptyLabel.textColor = .secondaryLabelColor
        emptyLabel.font = .systemFont(ofSize: NSFont.smallSystemFontSize)

        content.setViews([searchField, moreAbove, rows, moreBelow, emptyLabel], in: .leading)
        content.orientation = .vertical
        content.alignment = .leading
        content.spacing = 8
        content.edgeInsets = NSEdgeInsets(top: 10, left: 10, bottom: 10, right: 10)
        content.setCustomSpacing(0, after: moreAbove)
        content.setCustomSpacing(0, after: rows)
        background.addSubview(content)
        content.translatesAutoresizingMaskIntoConstraints = false
        searchField.translatesAutoresizingMaskIntoConstraints = false
        rows.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            content.leadingAnchor.constraint(equalTo: background.leadingAnchor),
            content.trailingAnchor.constraint(equalTo: background.trailingAnchor),
            content.topAnchor.constraint(equalTo: background.topAnchor),
            content.bottomAnchor.constraint(equalTo: background.bottomAnchor),
            // Said here too: without rows, nothing else would keep the right margin.
            content.widthAnchor.constraint(equalToConstant: Self.width),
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
        matches = HiddenIconSearch.matches(entries, query: searchField.stringValue, name: \.name)
        selection = min(selection, max(matches.count - 1, 0))
        // Scroll just enough to keep the selection in the list.
        firstRow = min(max(firstRow, selection - Self.maxRows + 1), selection)
        rows.arrangedSubviews.forEach { $0.removeFromSuperview() }
        for (index, entry) in matches.enumerated().dropFirst(firstRow).prefix(Self.maxRows) {
            rows.addArrangedSubview(row(for: entry, index: index))
        }
        rows.isHidden = matches.isEmpty
        // Both keep their place, so the rows don't jump while scrolling.
        let fits = matches.count <= Self.maxRows
        [moreAbove, moreBelow].forEach { $0.isHidden = fits }
        content.setCustomSpacing(fits ? 8 : 0, after: searchField)
        moreAbove.isEnabled = firstRow > 0
        moreBelow.isEnabled = firstRow + Self.maxRows < matches.count
        [moreAbove, moreBelow].forEach { $0.alphaValue = $0.isEnabled ? 1 : 0 }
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
        let button = RowButton(title: entry.name, image: entry.icon ?? NSImage(), target: self, action: #selector(rowClicked(_:)))
        button.tag = index
        button.isBordered = false
        button.imagePosition = entry.icon == nil ? .noImage : .imageLeading
        button.imageScaling = .scaleProportionallyDown
        button.alignment = .natural
        button.lineBreakMode = .byTruncatingTail
        button.wantsLayer = true
        button.layer?.cornerRadius = 5
        button.layer?.backgroundColor = index == selection ? NSColor.selectedContentBackgroundColor.cgColor : nil
        button.contentTintColor = index == selection ? .alternateSelectedControlTextColor : .labelColor
        button.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            button.heightAnchor.constraint(equalToConstant: Self.rowHeight),
            button.widthAnchor.constraint(equalToConstant: Self.width - 20),
        ])
        button.image?.size = NSSize(width: 18, height: 18)
        return button
    }

    private func moreButton(_ symbol: String, _ action: Selector) -> NSButton {
        let button = NSButton(image: NSImage(systemSymbolName: symbol, accessibilityDescription: nil) ?? NSImage(), target: self, action: action)
        button.isBordered = false
        button.refusesFirstResponder = true
        // The arrow keys reach every match; VoiceOver has no use for these.
        button.setAccessibilityElement(false)
        button.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            button.heightAnchor.constraint(equalToConstant: 12),
            button.widthAnchor.constraint(equalToConstant: Self.width - 20),
        ])
        return button
    }

    // A listful at a time.
    @objc private func showAbove() {
        scroll(selecting: max(firstRow - Self.maxRows, 0))
    }

    @objc private func showBelow() {
        scroll(selecting: min(firstRow + 2 * Self.maxRows, matches.count) - 1)
    }

    private func scroll(selecting index: Int) {
        selection = index
        // A row with the keyboard is about to be replaced. Taking it selects the
        // text, and the next letter would replace what was typed.
        if searchField.currentEditor() == nil {
            panel.makeFirstResponder(searchField)
            searchField.currentEditor()?.selectedRange = NSRange(location: (searchField.stringValue as NSString).length, length: 0)
        }
        update()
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
            selection = min(selection + 1, max(matches.count - 1, 0))
            update()
            announceSelection()
        case #selector(NSResponder.moveUp(_:)):
            selection = max(selection - 1, 0)
            update()
            announceSelection()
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

// Room between the highlight's edge and the icon.
private final class RowButton: NSButton {
    private final class Cell: NSButtonCell {
        override func drawInterior(withFrame cellFrame: NSRect, in controlView: NSView) {
            super.drawInterior(withFrame: cellFrame.insetBy(dx: 5, dy: 0), in: controlView)
        }
    }

    override class var cellClass: AnyClass? {
        get { Cell.self }
        set {}
    }
}

// Borderless panels can't become key by default, and the search field needs
// the keyboard.
private final class SearchPanel: NSPanel {
    var onCancel: () -> Void = {}
    override var canBecomeKey: Bool { true }

    // Esc with a row focused; in the search field the delegate gets it.
    override func cancelOperation(_ sender: Any?) {
        onCancel()
    }
}
