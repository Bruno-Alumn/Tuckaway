//
//  ArrowLostNoticeController.swift
//  Tuckaway
//

import AppKit

// Shown when Tuckaway's arrow has been off screen enough times that repairing it
// can't be trusted: the app is running but its only control is somewhere the user
// can't click. A panel rather than an alert, like the other notices under the
// arrow, so it appears where the arrow should have been.
class ArrowLostNoticeController: NSObject {
    struct Actions {
        let repair: () -> Void
        let openSettings: () -> Void
        let quit: () -> Void
        let notNow: () -> Void
    }

    private let panel: KeyablePopoverPanel
    private let titleLabel = NSTextField(labelWithString: "Tuckaway can't be reached".localized)
    private let messageLabel = NSTextField(wrappingLabelWithString: "")
    private var actions: Actions?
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
            contentRect: NSRect(x: 0, y: 0, width: 320, height: 120),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: true
        )
        super.init()

        let background = PopoverPanelBackgroundView()

        let icon = NSImageView(image: NSImage(systemSymbolName: "exclamationmark.triangle.fill",
                                              accessibilityDescription: nil) ?? NSImage())
        icon.contentTintColor = .systemOrange
        icon.hideFromVoiceOver()
        let title = titleLabel
        title.font = .boldSystemFont(ofSize: NSFont.systemFontSize)
        let message = messageLabel
        message.stringValue =
            "The menu bar left no room for the arrow, so it is off screen. Repair Menu Bar puts it back near the right side of the bar.".localized
        message.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        message.textColor = .secondaryLabelColor
        message.preferredMaxLayoutWidth = 240

        let repair = NSButton(title: "Repair Menu Bar".localized, target: self, action: #selector(repairPressed))
        let settings = NSButton(title: "Settings…".localized, target: self, action: #selector(settingsPressed))
        let quit = NSButton(title: "Quit Tuckaway".localized, target: self, action: #selector(quitPressed))
        let notNow = NSButton(title: "Later".localized, target: self, action: #selector(notNowPressed))
        notNow.keyEquivalent = "\u{1b}"
        for button in [repair, settings, quit, notNow] {
            button.bezelStyle = .rounded
            button.controlSize = .small
        }
        repair.keyEquivalent = "\r"

        let text = NSStackView(views: [title, message])
        text.orientation = .vertical
        text.alignment = .leading
        text.spacing = 4
        let top = NSStackView(views: [icon, text])
        top.alignment = .top
        top.spacing = 10
        let buttons = NSStackView(views: [repair, settings, quit, notNow])
        buttons.spacing = 8
        let content = NSStackView(views: [top, buttons])
        content.orientation = .vertical
        content.alignment = .leading
        content.spacing = 10
        content.edgeInsets = NSEdgeInsets(top: 12, left: 12, bottom: 12, right: 12)

        background.addSubview(content)
        content.translatesAutoresizingMaskIntoConstraints = false
        icon.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            content.leadingAnchor.constraint(equalTo: background.leadingAnchor),
            content.trailingAnchor.constraint(equalTo: background.trailingAnchor),
            content.topAnchor.constraint(equalTo: background.topAnchor),
            content.bottomAnchor.constraint(equalTo: background.bottomAnchor),
            // The buttons can be wider than the text; the stack alone lets them
            // run to the edge.
            buttons.trailingAnchor.constraint(lessThanOrEqualTo: content.trailingAnchor, constant: -12),
            icon.widthAnchor.constraint(equalToConstant: 20),
            icon.heightAnchor.constraint(equalToConstant: 20),
        ])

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
        panel.setAccessibilityLabel(titleLabel.stringValue)
        panel.onCancel = { [weak self] in self?.notNowPressed() }
    }

    func show(below arrowFrame: CGRect, on screen: NSScreen, actions: Actions) {
        self.actions = actions
        panel.place(below: arrowFrame, on: screen)
        present(panel)
        VoiceOver.announce(titleLabel.stringValue + " " + messageLabel.stringValue)
    }

    func hide() {
        panel.orderOut(nil)
        actions = nil
    }

    @objc private func repairPressed() {
        let repair = actions?.repair
        hide()
        repair?()
    }

    @objc private func settingsPressed() {
        let openSettings = actions?.openSettings
        hide()
        openSettings?()
    }

    @objc private func notNowPressed() {
        let notNow = actions?.notNow
        hide()
        notNow?()
    }

    @objc private func quitPressed() {
        let quit = actions?.quit
        hide()
        quit?()
    }
}
