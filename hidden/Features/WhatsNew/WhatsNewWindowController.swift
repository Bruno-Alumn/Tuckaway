//
//  WhatsNewWindowController.swift
//  Tuckaway
//

import AppKit

// The "What's New" window, shown once after an update. It is a plain window
// rather than an alert so the notes can be read at leisure and copied.
final class WhatsNewWindowController: NSWindowController {
    private static var sharedInstance: WhatsNewWindowController?
    private static let didShowKey = "lastSeenWhatsNewVersion"

    private let (bodyView, textView) = WhatsNewWindowController.notesView()

    private init(title: String) {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 460, height: 380),
                              styleMask: [.titled, .closable],
                              backing: .buffered,
                              defer: false)
        window.title = title
        window.isReleasedWhenClosed = false
        super.init(window: window)
        buildUI()
        window.center()
        Self.sharedInstance = self
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    // Shows the notes once per version. Called at launch; the version is
    // recorded as seen even if the window is closed straight away, so it never
    // comes back for the same release.
    static func showIfNeeded(isFirstLaunch: Bool,
                             running: String? = Bundle.main.releaseVersionNumber,
                             defaults: UserDefaults = .standard) {
        let plan = WhatsNew.plan(notes: bundledNotes(), running: running,
                                 lastSeen: defaults.string(forKey: didShowKey),
                                 isFirstLaunch: isFirstLaunch)
        if let seen = plan.recordSeen {
            defaults.set(seen, forKey: didShowKey)
        }
        guard !plan.show.isEmpty else { return }
        let title = String(format: "What's New in Tuckaway %@".localized, running ?? "")
        let controller = sharedInstance ?? WhatsNewWindowController(title: title)
        controller.window?.title = title
        controller.setText(attributedText(WhatsNew.lines(plan.show)))
        controller.window?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    // The notes baked into this build; none in a Debug build.
    static func bundledNotes(bundle: Bundle = .main) -> [ReleaseNotes] {
        guard let url = bundle.url(forResource: WhatsNew.resourceName, withExtension: "md"),
              let text = try? String(contentsOf: url, encoding: .utf8) else { return [] }
        return WhatsNew.parse(text)
    }

    // Also used by the update alert.
    static func notesView() -> (scroll: NSScrollView, text: NSTextView) {
        let scroll = NSScrollView(), text = NSTextView()
        text.isEditable = false
        text.isSelectable = true
        text.drawsBackground = false
        text.autoresizingMask = .width
        text.isVerticallyResizable = true
        text.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: .greatestFiniteMagnitude)
        text.textContainerInset = NSSize(width: 12, height: 10)
        scroll.documentView = text
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.borderType = .noBorder
        scroll.drawsBackground = false
        return (scroll, text)
    }

    private func buildUI() {
        guard let content = window?.contentView else { return }

        let done = NSButton(title: "Done".localized, target: self, action: #selector(closeWindow))
        let all = NSButton(title: "All Release Notes".localized, target: self, action: #selector(openReleases))
        all.bezelStyle = .rounded
        done.keyEquivalent = "\r"
        done.bezelStyle = .rounded

        bodyView.translatesAutoresizingMaskIntoConstraints = false
        done.translatesAutoresizingMaskIntoConstraints = false
        all.translatesAutoresizingMaskIntoConstraints = false
        content.addSubview(bodyView)
        content.addSubview(all)
        content.addSubview(done)
        NSLayoutConstraint.activate([
            bodyView.topAnchor.constraint(equalTo: content.topAnchor),
            bodyView.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            bodyView.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            bodyView.bottomAnchor.constraint(equalTo: done.topAnchor, constant: -10),
            all.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 16),
            all.centerYAnchor.constraint(equalTo: done.centerYAnchor),
            done.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -16),
            done.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -14),
        ])
    }

    func setText(_ text: NSAttributedString) {
        textView.textStorage?.setAttributedString(text)
        textView.scrollToBeginningOfDocument(nil)
    }

    static func attributedText(_ lines: [WhatsNew.Line]) -> NSAttributedString {
        let text = NSMutableAttributedString()
        for line in lines {
            let style = NSMutableParagraphStyle()
            style.paragraphSpacing = 6
            style.paragraphSpacingBefore = 0
            var size = NSFont.systemFontSize, weight = NSFont.Weight.regular, color = NSColor.labelColor
            var prefix = "", markdown: String
            switch line {
            case .release(let heading):
                (size, weight, markdown) = (NSFont.systemFontSize + 3, .bold, heading)
                style.paragraphSpacingBefore = text.length == 0 ? 0 : 16
            case .section(let title):
                (weight, markdown) = (.bold, title)
                style.paragraphSpacingBefore = text.length == 0 ? 0 : 10
            case .item(let item):
                (prefix, markdown) = ("•\t", item)
                style.headIndent = 14
                style.tabStops = [NSTextTab(textAlignment: .natural, location: 14)]
            case .text(let plain):
                markdown = plain
            case .moreFixes(let count):
                (color, markdown) = (.secondaryLabelColor, String(format: "More fixes: %d".localized, count))
                style.headIndent = 14
                style.firstLineHeadIndent = 14
            }
            let paragraph = NSMutableAttributedString(string: prefix)
            let inline = (try? AttributedString(markdown: markdown, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)))
                ?? AttributedString(markdown)
            for run in inline.runs {
                let isStrong = run.inlinePresentationIntent?.contains(.stronglyEmphasized) == true
                var attributes: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: size, weight: isStrong ? .semibold : weight)]
                attributes[.link] = run.link
                paragraph.append(NSAttributedString(string: String(inline[run.range].characters), attributes: attributes))
            }
            paragraph.append(NSAttributedString(string: "\n"))
            let whole = NSRange(location: 0, length: paragraph.length)
            paragraph.addAttributes([.paragraphStyle: style, .foregroundColor: color], range: whole)
            text.append(paragraph)
        }
        return text
    }

    @objc private func openReleases() {
        NSWorkspace.shared.open(URL(string: "https://github.com/Bruno-Alumn/Tuckaway/blob/main/CHANGELOG.md")!)
    }

    @objc private func closeWindow() {
        window?.close()
    }

    static var isVisible: Bool {
        guard let controller = sharedInstance, controller.isWindowLoaded else { return false }
        return controller.window?.isVisible ?? false
    }
}
