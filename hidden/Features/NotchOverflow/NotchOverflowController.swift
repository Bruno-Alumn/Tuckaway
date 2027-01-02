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
  /// The screen X coordinate where the usable menu-bar area meets the notch.
  /// In LTR layouts items left of this are behind/past the notch; in RTL
  /// layouts items extending right of this are.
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
  ///     the room between the notch and the screen's right edge (used in LTR).
  ///   - auxiliaryTopLeftAreaWidth: `NSScreen.auxiliaryTopLeftArea?.width`,
  ///     the room between the screen's left edge and the notch (used in RTL).
  ///   - isLTR: true for left-to-right menu-bar layouts, false for RTL.
  static func computeBoundary(
    screenFrame: CGRect,
    safeAreaInsetsTop: CGFloat,
    auxiliaryTopRightAreaWidth: CGFloat?,
    auxiliaryTopLeftAreaWidth: CGFloat? = nil,
    isLTR: Bool = true
  ) -> NotchBoundary {
    guard safeAreaInsetsTop > 0 else {
      return NotchBoundary(hasNotch: false, overflowThresholdX: fallbackThresholdX)
    }
    let threshold: CGFloat
    if isLTR {
      threshold = auxiliaryTopRightAreaWidth.map { screenFrame.maxX - $0 } ?? screenFrame.midX
    } else {
      threshold = auxiliaryTopLeftAreaWidth.map { screenFrame.minX + $0 } ?? screenFrame.midX
    }
    return NotchBoundary(hasNotch: true, overflowThresholdX: threshold)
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
    screen: CGRect? = nil,
    isLTR: Bool = true
  ) -> (hidden: [MenuBarExtraInfo], visible: [MenuBarExtraInfo]) {
    let renderable = extras.filter { extra in
      guard extra.size.width > 0 && extra.size.height > 0 else { return false }
      guard let screen else { return true }
      return screen.insetBy(dx: -1, dy: -1).contains(CGPoint(x: extra.position.x + extra.size.width / 2,
                                                             y: extra.position.y + extra.size.height / 2))
    }
    let isHidden: (MenuBarExtraInfo) -> Bool = { extra in
      isLTR ? extra.position.x < boundary : (extra.position.x + extra.size.width) > boundary
    }
    let closestFirst: (MenuBarExtraInfo, MenuBarExtraInfo) -> Bool = { lhs, rhs in
      isLTR ? lhs.position.x > rhs.position.x : lhs.position.x < rhs.position.x
    }
    let hidden = renderable
      .filter(isHidden)
      .sorted(by: closestFirst)
    let visible = renderable
      .filter { !isHidden($0) }
      .sorted(by: closestFirst)
    return (hidden, visible)
  }
}

// MARK: - NotchOverflowController

class NotchOverflowController: NSObject {

  // MARK: - Notch Detection

  // The built-in display's notch, wherever key focus is; NSScreen.main would
  // report no notch whenever an external display is focused.
  private static func currentBoundary(isLTR: Bool = StatusItemPositions.isLayoutLTR) -> NotchBoundary {
    guard let screen = NSScreen.screens.first(where: { $0.safeAreaInsets.top > 0 }) ?? NSScreen.main else {
      return NotchBoundary(hasNotch: false, overflowThresholdX: NotchGeometry.fallbackThresholdX)
    }
    return NotchGeometry.computeBoundary(
      screenFrame: screen.frame,
      safeAreaInsetsTop: screen.safeAreaInsets.top,
      auxiliaryTopRightAreaWidth: screen.auxiliaryTopRightArea?.width,
      auxiliaryTopLeftAreaWidth: screen.auxiliaryTopLeftArea?.width,
      isLTR: isLTR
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

  // Replaced by tests so no live menu pops up.
  var presentMenu: (NSMenu, NSStatusBarButton) -> Void = { menu, button in
    menu.popUp(positioning: nil, at: NSPoint(x: 0, y: 0), in: button)
  }

  /// Show overflow menu anchored to a status item (called from StatusBarController)
  /// `isHidden` tells the apps whose icons Tuckaway is hiding, by bundle
  /// identifier: they aren't in the bar, so neither visible nor behind the notch.
  func showOverflowMenuFromSeparator(near item: NSStatusItem, isHidden: @escaping (String) -> Bool = { _ in false }) {
    guard ensureAccessibility(), let button = item.button else { return }
    let menu = buildOverflowMenu(isHidden: isHidden)
    presentMenu(menu, button)
  }

  // MARK: - Menu Building

  func buildOverflowMenu(
    extras: [MenuBarExtraInfo]? = nil,
    boundary: CGFloat? = nil,
    isLTR: Bool = StatusItemPositions.isLayoutLTR,
    isHidden: (String) -> Bool = { _ in false }
  ) -> NSMenu {
    let allExtras = extras ?? getAllMenuBarExtras(isHidden: isHidden)
    let resolvedBoundary = boundary ?? Self.currentBoundary(isLTR: isLTR).overflowThresholdX
    let (hiddenExtras, visibleExtras) = MenuBarExtraClassifier.classify(
      allExtras,
      boundary: resolvedBoundary,
      screen: extras == nil ? Self.notchedScreenAccessibilityFrame() : nil,
      isLTR: isLTR
    )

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
    let displayTitle = MenuBarItemNaming.cleanedTitle(info.title) ?? info.appName

    if hidden {
      // Color alone isn't an accessible way to convey "hidden" (colorblind
      // users get nothing from it). A glyph + bold weight works in any theme,
      // and leaving .foregroundColor unset lets AppKit invert on selection.
      item.attributedTitle = NSAttributedString(
        string: "\u{26A0}\u{FE0F} \(displayTitle)",
        attributes: [
          .font: NSFont.boldSystemFont(ofSize: 13)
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
      LiveInput.press(element)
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
