//
//  NotchOverflowController.swift
//  Hidden Bar
//
//  Created by Nadir on 2026/03/30.
//  Copyright © 2026 Dwarves Foundation. All rights reserved.
//

import AppKit
import ApplicationServices

// MARK: - Menu Bar Extra Info

struct MenuBarExtraInfo {
  let element: AXUIElement
  let appName: String
  let appIcon: NSImage?
  let title: String?
  let pid: pid_t
  let position: CGPoint
  let size: CGSize
}

// MARK: - Notch Geometry

/// Pure geometry: where the notch is and which X coordinates on the menu-bar
/// row it makes unreachable. Kept free of NSScreen/AppKit calls so it can be
/// unit-tested with synthetic screen values instead of live hardware.
struct NotchBoundary: Equatable {
  let hasNotch: Bool
  /// The leftmost X, in screen coordinates, at which a status item is
  /// guaranteed clear of the notch. Items positioned left of this are
  /// either under the notch or squeezed off past its left edge.
  let overflowThresholdX: CGFloat
}

enum NotchGeometry {
  // Matches the pre-fix behavior's default (half of a common 1728pt-wide
  // screen) so a screen that unexpectedly can't report safeAreaInsets still
  // gets a sane threshold instead of 0.
  static let fallbackThresholdX: CGFloat = 972

  /// - Parameters:
  ///   - screenFrame: the candidate screen's full frame (`NSScreen.frame`).
  ///   - safeAreaInsetsTop: `NSScreen.safeAreaInsets.top`; > 0 on notched Macs.
  ///   - auxiliaryTopRightAreaWidth: `NSScreen.auxiliaryTopRightArea?.width`,
  ///     the room between the notch and the screen's right edge. Its width, not
  ///     its origin, which is only known to be in desktop coordinates when the
  ///     notched screen is the primary one.
  static func computeBoundary(
    screenFrame: CGRect,
    safeAreaInsetsTop: CGFloat,
    auxiliaryTopRightAreaWidth: CGFloat?
  ) -> NotchBoundary {
    let hasNotch = safeAreaInsetsTop > 0
    guard hasNotch, let width = auxiliaryTopRightAreaWidth else {
      return NotchBoundary(hasNotch: hasNotch, overflowThresholdX: hasNotch ? screenFrame.midX : fallbackThresholdX)
    }
    return NotchBoundary(hasNotch: true, overflowThresholdX: screenFrame.maxX - width)
  }
}

// MARK: - Extras Classification

/// Pure classification of already-fetched extras against a boundary. Split
/// from AX enumeration so the sorting/filtering rules are testable without
/// a live Accessibility permission or other running apps.
enum MenuBarExtraClassifier {
  /// `screen` is the notched display's Accessibility frame: an icon on
  /// another display can't be behind this notch, whatever its x.
  static func classify(
    _ extras: [MenuBarExtraInfo],
    boundary: CGFloat,
    screen: CGRect? = nil
  ) -> (hidden: [MenuBarExtraInfo], visible: [MenuBarExtraInfo]) {
    let renderable = extras.filter { extra in
      guard extra.size.width > 0 && extra.size.height > 0 else { return false }
      guard let screen else { return true }
      return screen.insetBy(dx: -1, dy: -1).contains(CGPoint(x: extra.position.x + extra.size.width / 2,
                                                             y: extra.position.y + extra.size.height / 2))
    }
    let hidden = renderable
      .filter { $0.position.x < boundary }
      .sorted { $0.position.x > $1.position.x }
    let visible = renderable
      .filter { $0.position.x >= boundary }
      .sorted { $0.position.x > $1.position.x }
    return (hidden, visible)
  }
}

// MARK: - NotchOverflowController

class NotchOverflowController: NSObject {

  // MARK: - Notch Detection

  // The built-in display's notch, wherever key focus is; NSScreen.main would
  // report no notch whenever an external display is focused.
  private static func currentBoundary() -> NotchBoundary {
    guard let screen = NSScreen.screens.first(where: { $0.safeAreaInsets.top > 0 }) ?? NSScreen.main else {
      return NotchBoundary(hasNotch: false, overflowThresholdX: NotchGeometry.fallbackThresholdX)
    }
    return NotchGeometry.computeBoundary(
      screenFrame: screen.frame,
      safeAreaInsetsTop: screen.safeAreaInsets.top,
      auxiliaryTopRightAreaWidth: screen.auxiliaryTopRightArea?.width
    )
  }

  // The notched display in Accessibility coordinates, to leave out icons on
  // other displays. Nil with a single display, where there is nothing to leave out.
  private static func notchedScreenAccessibilityFrame() -> CGRect? {
    let screens = NSScreen.screens
    guard screens.count > 1, let index = screens.firstIndex(where: { $0.safeAreaInsets.top > 0 }) else { return nil }
    return MenuBarDisplayInventory.displays(screens.map { ("", $0.frame) })[index].accessibilityFrame
  }

  static var hasNotch: Bool {
    currentBoundary().hasNotch
  }

  /// Show overflow menu anchored to a status item (called from StatusBarController)
  /// `isHidden` tells the apps whose icons Tuckaway is hiding, by bundle
  /// identifier: they aren't in the bar, so neither visible nor behind the notch.
  func showOverflowMenuFromSeparator(near item: NSStatusItem, isHidden: @escaping (String) -> Bool = { _ in false }) {
    guard ensureAccessibility() else { return }
    let menu = buildOverflowMenu(isHidden: isHidden)
    item.menu = menu
    item.button?.performClick(nil)
    DispatchQueue.main.async {
      item.menu = nil
    }
  }

  // MARK: - Menu Building

  func buildOverflowMenu(
    extras: [MenuBarExtraInfo]? = nil,
    boundary: CGFloat? = nil,
    isHidden: (String) -> Bool = { _ in false }
  ) -> NSMenu {
    let allExtras = extras ?? getAllMenuBarExtras(isHidden: isHidden)
    let resolvedBoundary = boundary ?? Self.currentBoundary().overflowThresholdX
    let (hiddenExtras, visibleExtras) = MenuBarExtraClassifier.classify(allExtras, boundary: resolvedBoundary,
                                                                        screen: extras == nil ? Self.notchedScreenAccessibilityFrame() : nil)

    let menu = NSMenu()
    menu.autoenablesItems = false

    // Title
    menu.addItem(makeSectionHeader(title: "Notch Overflow".localized, fontSize: 12))
    menu.addItem(NSMenuItem.separator())

    // Hidden section
    if !hiddenExtras.isEmpty {
      menu.addItem(makeSectionHeader(title: String(format: "Hidden Behind Notch (%d)".localized, hiddenExtras.count)))
      menu.addItem(NSMenuItem.separator())

      for info in hiddenExtras {
        menu.addItem(makeMenuItem(for: info, hidden: true))
      }
    }

    // Visible section
    if !visibleExtras.isEmpty {
      if !hiddenExtras.isEmpty { menu.addItem(NSMenuItem.separator()) }
      menu.addItem(makeSectionHeader(title: String(format: "Visible (%d)".localized, visibleExtras.count)))
      menu.addItem(NSMenuItem.separator())

      for info in visibleExtras {
        menu.addItem(makeMenuItem(for: info, hidden: false))
      }
    }

    // Empty state
    if hiddenExtras.isEmpty && visibleExtras.isEmpty {
      let emptyItem = NSMenuItem(
        title: extras == nil && AXIsProcessTrusted()
          ? "No manageable menu bar items were found.".localized
          : Util.hasRenamedAccessibilityPane
          ? "No items found (grant Device Control and Data Access)".localized
          : "No items found (grant Accessibility permission)".localized,
        action: nil, keyEquivalent: "")
      emptyItem.isEnabled = false
      menu.addItem(emptyItem)
    }

    return menu
  }

  // Disabled, non-interactive label. Bold + labelColor (full contrast) rather
  // than secondaryLabelColor/AppKit's default disabled-item dimming, which
  // read poorly against a dark selection highlight.
  private func makeSectionHeader(title: String, fontSize: CGFloat = 13) -> NSMenuItem {
    let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
    item.isEnabled = false
    item.attributedTitle = NSAttributedString(
      string: title,
      attributes: [
        .font: NSFont.systemFont(ofSize: fontSize, weight: .bold),
        .foregroundColor: NSColor.labelColor
      ])
    return item
  }

  private func makeMenuItem(for info: MenuBarExtraInfo, hidden: Bool = false) -> NSMenuItem {
    let item = NSMenuItem()
    let displayTitle = (info.title?.isEmpty == false) ? info.title! : info.appName

    if hidden {
      // Color alone isn't an accessible way to convey "hidden" (colorblind
      // users get nothing from it, and systemOrange reads poorly against a
      // dark selection highlight). A glyph + bold weight works in any theme.
      item.attributedTitle = NSAttributedString(
        string: "\u{26A0}\u{FE0F} \(displayTitle)",
        attributes: [
          .font: NSFont.boldSystemFont(ofSize: 13),
          .foregroundColor: NSColor.labelColor
        ])
    } else {
      item.title = displayTitle
    }

    if let icon = info.appIcon {
      item.image = hidden ? icon.resizedForMenu(tinted: true) : icon.resizedForMenu()
    }
    item.representedObject = info
    item.target = self
    item.action = #selector(activateItem(_:))
    return item
  }

  @objc private func activateItem(_ sender: NSMenuItem) {
    guard let info = sender.representedObject as? MenuBarExtraInfo else { return }
    // Off the main thread: an app answers a press only once its menu closes, or
    // never if it hangs, and Tuckaway would freeze with it.
    let element = info.element
    DispatchQueue.global(qos: .userInitiated).async {
      AXUIElementSetMessagingTimeout(element, 1)
      AXUIElementPerformAction(element, kAXPressAction as CFString)
    }
  }

  // MARK: - Accessibility

  // Replaced by tests.
  var isTrusted: () -> Bool = { AXIsProcessTrusted() }
  // Opens System Settings too: macOS may not ask again once its question was closed,
  // and picking the entry then did nothing.
  var requestAccess: () -> Void = { Util.requestAccessibilityPermission() }

  private func ensureAccessibility() -> Bool {
    if isTrusted() { return true }
    requestAccess()
    return false
  }

  // MARK: - AX Enumeration

  // Runs while the menu opens, so it must be quick: only app bundles own status
  // items (skipping helpers and XPC services), each app gets a short timeout so
  // a hung one can't stall the menu, and apps are queried concurrently, as in
  // AccessibilityMenuBarInventory. Results keep the running-app order.
  private func getAllMenuBarExtras(isHidden: (String) -> Bool) -> [MenuBarExtraInfo] {
    let myPID = ProcessInfo.processInfo.processIdentifier
    let apps = NSWorkspace.shared.runningApplications
      .filter { $0.processIdentifier != myPID && Self.mayShowIcons(bundleURL: $0.bundleURL, bundleIdentifier: $0.bundleIdentifier, isHidden: isHidden) }
    var perApp = [[MenuBarExtraInfo]](repeating: [], count: apps.count)
    let lock = NSLock()
    DispatchQueue.concurrentPerform(iterations: apps.count) { index in
      let extras = Self.menuBarExtras(of: apps[index])
      lock.lock()
      perApp[index] = extras
      lock.unlock()
    }
    return perApp.flatMap { $0 }
  }

  static func mayShowIcons(bundleURL: URL?, bundleIdentifier: String?, isHidden: (String) -> Bool) -> Bool {
    bundleURL?.pathExtension == "app" && bundleIdentifier.map(isHidden) != true
  }

  private static func menuBarExtras(of app: NSRunningApplication) -> [MenuBarExtraInfo] {
    let axApp = AXUIElementCreateApplication(app.processIdentifier)
    // Elements don't inherit the limit, so an app that hangs halfway would still
    // hold up the menu.
    let limit: Float = 0.25
    AXUIElementSetMessagingTimeout(axApp, limit)
    var extrasRef: AnyObject?
    guard AXUIElementCopyAttributeValue(axApp, "AXExtrasMenuBar" as CFString, &extrasRef) == .success,
      let extrasRef, CFGetTypeID(extrasRef) == AXUIElementGetTypeID()
    else { return [] }
    AXUIElementSetMessagingTimeout(extrasRef as! AXUIElement, limit)

    var childrenRef: AnyObject?
    guard AXUIElementCopyAttributeValue(
        extrasRef as! AXUIElement, kAXChildrenAttribute as CFString, &childrenRef) == .success,
      let children = childrenRef as? [AXUIElement]
    else { return [] }

    return children.compactMap { child in
      AXUIElementSetMessagingTimeout(child, limit)
      guard let itemFrame = AccessibilityMenuBarInventory.frame(of: child) else { return nil }
      var titleRef: AnyObject?
      AXUIElementCopyAttributeValue(child, kAXTitleAttribute as CFString, &titleRef)

      return MenuBarExtraInfo(
        element: child,
        appName: app.localizedName ?? "Unknown".localized,
        appIcon: app.icon,
        title: titleRef as? String,
        pid: app.processIdentifier,
        position: itemFrame.origin,
        size: itemFrame.size
      )
    }
  }

  static func frame(position positionValue: AXValue, size sizeValue: AXValue) -> CGRect? {
    AccessibilityMenuBarInventory.frame(position: positionValue, size: sizeValue)
  }

}

// MARK: - NSImage Extension

private extension NSImage {
  func resizedForMenu(tinted: Bool = false) -> NSImage {
    let target = NSSize(width: 18, height: 18)
    return NSImage(size: target, flipped: false) { rect in
      self.draw(in: rect,
                from: NSRect(origin: .zero, size: self.size),
                operation: .sourceOver, fraction: tinted ? 0.5 : 1.0)
      return true
    }
  }
}
