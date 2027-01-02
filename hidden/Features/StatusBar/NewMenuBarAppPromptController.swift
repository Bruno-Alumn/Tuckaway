//
//  NewMenuBarAppPromptController.swift
//  Tuckaway
//

import AppKit

// Asks, under the arrow, whether a new app's menu-bar icon should stay visible.
// A panel rather than an alert: it doesn't take focus from what the user is
// doing, and it waits until they answer.
final class NewMenuBarAppPromptController: NSObject {
    private let panel: KeyablePopoverPanel
    private let iconView = NSImageView()
    private let titleLabel = NSTextField(labelWithString: "")
    private let messageLabel = NSTextField(wrappingLabelWithString: "")
    private var onAnswer: ((Bool) -> Void)?
    private(set) var bundleIdentifier: String?
    // Replaced by tests, so no panel shows.
    var present: (NSPanel) -> Void = { $0.orderFrontRegardless() }

    var panelForTesting: NSPanel {
        panel
    }

    var isVisible: Bool {
        panel.isVisible
    }

    override init() {
        panel = KeyablePopoverPanel(
            contentRect: NSRect(x: 0, y: 0, width: 300, height: 100),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: true
        )
        super.init()

        let background = PopoverPanelBackgroundView()

        iconView.imageScaling = .scaleProportionallyUpOrDown
        iconView.hideFromVoiceOver()
        titleLabel.font = .boldSystemFont(ofSize: NSFont.systemFontSize)
        messageLabel.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        messageLabel.textColor = .secondaryLabelColor
        messageLabel.preferredMaxLayoutWidth = 220

        let hide = NSButton(title: "Hide".localized, target: self, action: #selector(hideIt))
        hide.keyEquivalent = "\u{1b}"
        let keep = NSButton(title: "Keep Visible".localized, target: self, action: #selector(keepVisible))
        keep.keyEquivalent = "\r"

        let text = NSStackView(views: [titleLabel, messageLabel])
        text.orientation = .vertical
        text.alignment = .leading
        text.spacing = 2
        let top = NSStackView(views: [iconView, text])
        top.alignment = .top
        top.spacing = 10
        let spacer = NSView()
        spacer.setContentHuggingPriority(.defaultLow, for: .horizontal)
        let buttons = NSStackView(views: [spacer, hide, keep])
        buttons.spacing = 8
        let content = NSStackView(views: [top, buttons])
        content.orientation = .vertical
        content.alignment = .leading
        content.spacing = 10
        content.edgeInsets = NSEdgeInsets(top: 12, left: 12, bottom: 12, right: 12)

        background.addSubview(content)
        content.translatesAutoresizingMaskIntoConstraints = false
        iconView.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            content.leadingAnchor.constraint(equalTo: background.leadingAnchor),
            content.trailingAnchor.constraint(equalTo: background.trailingAnchor),
            content.topAnchor.constraint(equalTo: background.topAnchor),
            content.bottomAnchor.constraint(equalTo: background.bottomAnchor),
            iconView.widthAnchor.constraint(equalToConstant: 32),
            iconView.heightAnchor.constraint(equalToConstant: 32),
            buttons.widthAnchor.constraint(equalTo: top.widthAnchor),
        ])
        buttons.translatesAutoresizingMaskIntoConstraints = false

        panel.contentView = background
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = true
        panel.hidesOnDeactivate = false
        panel.isMovable = false
        panel.isReleasedWhenClosed = false
        panel.level = .statusBar
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.autorecalculatesKeyViewLoop = true
        panel.setAccessibilityRole(.popover)
        panel.setAccessibilityLabel("Keep Visible".localized)
        panel.onCancel = { [weak self] in self?.hideIt() }
    }

    // `onAnswer` gets true for Keep Visible, false for Hide.
    func show(bundleIdentifier: String, below arrowFrame: CGRect, on screen: NSScreen, onAnswer: @escaping (Bool) -> Void) {
        self.onAnswer = onAnswer
        self.bundleIdentifier = bundleIdentifier
        let app = NSRunningApplication.runningApplications(withBundleIdentifier: bundleIdentifier).first
        let name = app?.localizedName ?? bundleIdentifier
        iconView.image = app?.icon
        titleLabel.stringValue = String(format: "Keep %@ visible?".localized, name)
        messageLabel.stringValue = "Its new menu bar icon landed on the hidden side, so Tuckaway is showing it until you choose.".localized
        panel.setAccessibilityLabel(titleLabel.stringValue)

        panel.place(below: arrowFrame, on: screen)
        present(panel)
        VoiceOver.announce(titleLabel.stringValue + " " + messageLabel.stringValue)
    }

    // After the displays changed.
    func move(below arrowFrame: CGRect, on screen: NSScreen) {
        panel.place(below: arrowFrame, on: screen)
    }

    func hide() {
        panel.orderOut(nil)
        onAnswer = nil
        bundleIdentifier = nil
    }

    @objc private func keepVisible() {
        answer(true)
    }

    @objc private func hideIt() {
        answer(false)
    }

    private func answer(_ keep: Bool) {
        let onAnswer = self.onAnswer
        hide()
        onAnswer?(keep)
    }
}

// Borderless panels can't become key by default; allowing key focus lets
// Return, Esc, Tab, and VoiceOver work without stealing focus on appear.
final class KeyablePopoverPanel: NSPanel {
    var onCancel: () -> Void = {}

    override var canBecomeKey: Bool { true }

    override func cancelOperation(_ sender: Any?) {
        onCancel()
    }
}

// Borderless popover background with a 1px adaptive hairline so the panel stays
// separated from dark windows and wallpapers.
final class PopoverPanelBackgroundView: NSVisualEffectView {
    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        material = .popover
        state = .active
        wantsLayer = true
        layer?.cornerRadius = 10
        layer?.masksToBounds = true
        updateBorder()
    }

    required init?(coder: NSCoder) {
        nil
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateBorder()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        updateBorder()
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        updateBorder()
    }

    override func updateLayer() {
        super.updateLayer()
        updateBorder()
    }

    private func updateBorder() {
        let scale = window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 1
        layer?.borderWidth = 1 / max(scale, 1)
        effectiveAppearance.performAsCurrentDrawingAppearance {
            layer?.borderColor = NSColor.separatorColor.cgColor
        }
    }
}
