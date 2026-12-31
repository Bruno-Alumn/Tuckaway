//
//  UpdateProgressWindowController.swift
//  Tuckaway
//

#if HIDDENBAR_NATIVE_VISIBILITY
import AppKit

// What an update is doing between Install and Relaunch and the relaunch.
// Without it nothing showed until Tuckaway quit, however slow the connection.
final class UpdateProgressWindowController: NSWindowController {
    private let titleLabel = NSTextField(labelWithString: "")
    private let bar = NSProgressIndicator()
    private var observation: NSKeyValueObservation?
    private let version: String
    private let onCancel: () -> Void

    // Replaced by tests, which can't wait for the main queue.
    static var onMain: (@escaping () -> Void) -> Void = { DispatchQueue.main.async(execute: $0) }

    var title: String { titleLabel.stringValue }
    // nil while it can't be told.
    var fraction: Double? { bar.isIndeterminate ? nil : bar.doubleValue }

    init(version: String, onCancel: @escaping () -> Void) {
        self.version = version
        self.onCancel = onCancel
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 400, height: 120),
                              styleMask: [.titled], backing: .buffered, defer: false)
        window.title = "Tuckaway"
        window.isReleasedWhenClosed = false
        super.init(window: window)
        buildUI()
        showDownloading()
        window.center()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private func buildUI() {
        guard let content = window?.contentView else { return }
        let icon = NSImageView(image: NSApp.applicationIconImage)
        icon.setAccessibilityElement(false)
        titleLabel.font = .boldSystemFont(ofSize: NSFont.systemFontSize)
        titleLabel.lineBreakMode = .byTruncatingTail
        titleLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        bar.style = .bar
        bar.minValue = 0
        bar.maxValue = 1
        let message = NSTextField(labelWithString: "Tuckaway will relaunch when it’s done.".localized)
        message.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        message.textColor = .secondaryLabelColor
        message.lineBreakMode = .byTruncatingTail
        message.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        let cancel = NSButton(title: "Cancel".localized, target: self, action: #selector(cancelPressed))
        cancel.keyEquivalent = "\u{1b}"

        for view in [icon, titleLabel, bar, message, cancel] {
            view.translatesAutoresizingMaskIntoConstraints = false
            content.addSubview(view)
        }
        NSLayoutConstraint.activate([
            content.widthAnchor.constraint(equalToConstant: 400),
            icon.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 20),
            icon.topAnchor.constraint(equalTo: content.topAnchor, constant: 18),
            icon.widthAnchor.constraint(equalToConstant: 48),
            icon.heightAnchor.constraint(equalToConstant: 48),
            titleLabel.leadingAnchor.constraint(equalTo: icon.trailingAnchor, constant: 14),
            titleLabel.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -20),
            titleLabel.topAnchor.constraint(equalTo: icon.topAnchor),
            bar.leadingAnchor.constraint(equalTo: titleLabel.leadingAnchor),
            bar.trailingAnchor.constraint(equalTo: titleLabel.trailingAnchor),
            bar.topAnchor.constraint(equalTo: titleLabel.bottomAnchor, constant: 8),
            message.leadingAnchor.constraint(equalTo: titleLabel.leadingAnchor),
            message.trailingAnchor.constraint(equalTo: titleLabel.trailingAnchor),
            message.topAnchor.constraint(equalTo: bar.bottomAnchor, constant: 6),
            cancel.trailingAnchor.constraint(equalTo: titleLabel.trailingAnchor),
            cancel.topAnchor.constraint(equalTo: message.bottomAnchor, constant: 14),
            cancel.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -18),
        ])
    }

    private func showDownloading() {
        setTitle("Downloading Tuckaway %@…")
        bar.isIndeterminate = true
        bar.startAnimation(nil)
    }

    // Reported on whichever thread the network uses.
    func follow(_ progress: Progress) {
        observation = progress.observe(\.fractionCompleted) { [weak self] progress, _ in
            let fraction = progress.isIndeterminate ? nil : progress.fractionCompleted
            Self.onMain { self?.show(fraction: fraction) }
        }
    }

    func show(fraction: Double?) {
        // Late reports, once it's installing.
        guard observation != nil, let fraction else { return }
        bar.stopAnimation(nil)
        bar.isIndeterminate = false
        bar.doubleValue = fraction
    }

    // How long unpacking and checking take can't be known.
    func showInstalling() {
        observation = nil
        setTitle("Installing Tuckaway %@…")
        bar.isIndeterminate = true
        bar.startAnimation(nil)
        VoiceOver.announce(title)
    }

    private func setTitle(_ format: String) {
        titleLabel.stringValue = String(format: format.localized, version)
        bar.setAccessibilityLabel(titleLabel.stringValue)
    }

    override func close() {
        observation = nil
        super.close()
    }

    @objc private func cancelPressed() {
        onCancel()
    }
}
#endif
