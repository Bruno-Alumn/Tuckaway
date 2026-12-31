# Backlog

Open work for Tuckaway, one line per item, pointing at the issue or file that
holds the detail. Issue numbers (`#123`) are `dwarvesf/hidden` issues unless
linked otherwise. Changes to the core model (separator length math, collapse
state machine, the native engine) are high risk: test them on a real menu bar
before merging.

## macOS 27 (#360)

- **Direct build ships native hiding** (`NativeVisibilityEngine`, Debug-Direct /
  Release-Direct configurations). Uses private `MenuBarClientCore`; not App Store safe.
- **Assessment-mode side effects (#437) have no fix in MenuBarClientCore.** Measured
  on 27.0 (26A428), 2026-09-25. `MBAssessmentModeAssertion` sends
  `acquireAssertionWithID:origin:allowedSystemItems:allowedBundleIdentifiers:` to
  MenuBarAgent (mach `com.apple.MenuBarAgent.systemservices`, service
  `com.apple.MenuBarAgent.visibility-restriction`), with origin `@1`. The other origins:
  `0` (userSessionTransition) is accepted but ignores the allow-list and hides nothing;
  `2` (campoDrag) is rejected (`VisibilityRestrictionError.activation`). MenuBarAgent
  ORs the origin flags of all live restrictions, so any assessment restriction brings the
  side effects. The system-item range 0..<64 resolves to 9 names: battery, bluetooth,
  clock, displays, keyboard, volume, wifi, screenMirroring, primaryBentoBox. Shipped
  mitigations: no restriction while a mic or camera is in use (`CaptureActivityMonitor`),
  and `SystemMenuBarClock` presses the clock through Accessibility with the restriction
  briefly lifted. Still open: Now Playing / Live Activities hidden and screen recording
  not detected (no public API). Revisit if Apple adds an origin or a public API.
- **App Store build can't hide on 27.** The sandbox denies `mach-lookup
  com.apple.axserver`, so the sections can't be read even with Accessibility granted
  (measured 2026-09-18). Options: a user-picked list of visible apps instead of ⌘-drag
  (no Accessibility, still private API), a public mechanism if Apple ships one, or
  dropping the App Store lane.

## Releases and distribution

- **Homebrew cask in Homebrew's own repository**: Tuckaway has its own tap
  (`bruno-alumn/tuckaway`); homebrew-cask itself needs a notarized app.
- **Upgrade-path login-item check.** Install a launcher-era Hidden Bar (v1.9 or older),
  then Tuckaway, and confirm Login Items shows no leftover `LauncherApplication` row.
  The one-time deauthorization has never been run on hardware.

## Verification still owed

- **Features not yet used in the running app:** see
  [HANDS_ON_CHECKS.md](HANDS_ON_CHECKS.md).

- **Access to only some apps (macOS 27.3).** The 27.3 SDK's `AXUIElement.h` says
  `AXIsProcessTrusted` is also true when only some apps are allowed; requests to the
  others fail with `kAXErrorAPIDisabled`. Tuckaway would then keep those icons visible
  and leave them out of Menu Bar Items without saying why. Needs a Mac on 27.3 to see
  what users are offered; the full check is `kAXTrustedCheckOptionTargetBundleIdentifier`
  with `kAXTrustedCheckTargetAllApplications` (CI's SDK has neither).
- **Open review findings (2026-11-02), not fixed.** Checked since on 27.2: the
  legacy login-item cleanup did succeed on the owner's Mac (`smAppServiceMigrated`
  is set), so it doesn't retry there; left-to-right status-item positions are
  distances from the right edge (Battery 179 left of Control Center 137), as the
  repair assumes. Notch Overflow's boundary now uses only the width of
  `auxiliaryTopRightArea`, so its coordinate space no longer matters when the
  notched display isn't the primary one (unit-tested, not tried on that setup).
  Still open: with several displays, `MenuBarRescue.isReachable` accepts an
  arrow pushed onto a neighbouring display; right-to-left, Notch Overflow still
  uses the area right of the notch; Fast User Switching and mirrored displays are
  untested; the new-app question and the lost-arrow notice
  can't be answered with Return or Esc, as their panels never become key; the Hidden Bar settings migration may find nothing for users
  of the sandboxed App Store Hidden Bar (won't fix: its settings are in its
  sandbox container, and reading another app's container makes macOS 14+ ask
  for "data from other apps" on first launch); right-to-left, the repair assumes
  positions are distances from the left edge, which needs an RTL system
  language to confirm. Each needs hardware or a fixture to confirm.

- **Moving icons on macOS 27 (#165).** With **Allow Moving Icons…** granted, Menu Bar
  Items rewrites MenuBarAgent's order instead of dragging; verified in a 27.2 VM
  (both directions across the arrow, the grant surviving a relaunch). Not yet run on
  hardware, and not checked after an app update or a reboot. Without the grant, moves
  into Visible still mark the app (#93).
- **Separate bar with several displays and on notched Macs** (captures by the
  Accessibility frames of the arrow's display only).
- **Presentation-mode shortcut and the shortcut recorder's second row**: key presses
  can't be synthesized from the agents' shell, so only the menu path was tested.

- **Open review findings (2026-12-26), not fixed.** An app that adds its icon more
  than 2 s after opening while icons are hidden stays hidden without the new-app
  question until the next full read: the next time the bar opens and hides, or
  with Always Hidden and hidden separators on, the next app that opens, wake or
  display change (why it isn't fixed: "Late icons" below). The Arabic
  texts about Repair say the right edge; right-to-left that may be the left
  (see the repair note above). Croatian has two names for the menu bar ("traka s
  izbornicima", "traka izbornika") and mixes formal and informal address.
  `Main.strings` is partly English, but its menus never
  show.

- **Menu-bar direction (found 2026-12-26, not measured).** `Constant.isUsingLTRLanguage`
  asks the app's language, but macOS lays the menu bar out by the system's. The
  two differ on a Hebrew, Persian or Urdu system (no translation, so Tuckaway
  runs in English) and on an Arabic one with Tuckaway set to another language;
  there the hidden and visible sides would be swapped. Confirm on such a system
  first: a wrong guess would break Arabic, which works now.
- **Small gaps found 2026-12-26, not fixed.** With a hidden icon's menu open
  from the separate bar, a call that ends with a bar that can't be read hides
  the icon under its menu (macOS 27). A click on the arrow handled
  2 s late or more loses Option and Control, and VoiceOver's press within 2 s
  of a click elsewhere in Tuckaway still counts as an Option-click. With
  Auto-collapse off, the bar stays open after Menu Bar Items if ⌘ was held over
  it there after hiding it, or if its lists were read again just as the user
  hid a bar an external display held open.
- **Open findings (2026-12-26, second round), for the owner or needing hardware.**
  - *Approving the login item later is undone.* Start at Login with Tuckaway
    switched off in Login Items saves "off" and says to allow it there. Once
    allowed, the next launch unregisters it, because "off" is saved
    (`Preferences.isAutoStart`, `AppDelegate`). Saving "on" while approval is
    pending would fix it, but the switch going back was chosen on purpose
    (#416), and what macOS answers after a refusal hasn't been measured.
  - *A profile picked during overlapping schedules.* Work 9:00–17:00 and Lunch
    12:00–13:00, another profile picked at 12:30: at 13:00 Tuckaway switches to
    Work, though its time started before the pick and MANUAL says a pick stays
    until the next time starts. The same goes for two apps or places. It needs
    to remember, per trigger, which profiles the pick stood against.
  - *Three failed hides in a row* leave the bar open until the user or a Space
    change; a wake or a display coming back could retry too. The limit is
    documented (ARCHITECTURE), so that's a choice.
  - *A display connected while hidden*, with "expand when an external display is
    connected", Always Hidden and hidden separators on: the icons are read at
    once, before macOS has moved the arrow, and that reading is kept. Whether an
    icon ends up in the wrong section needs a second display to see.
  - *A first launch signed with a Developer ID* counts as a changed certificate,
    so on macOS 27 it may open System Settings by itself (`StaleGrantReset`).
  - *Picking the busy app itself* (macOS 27). An app that doesn't answer keeps its
    old place in the hidden list unless a hidden icon that answered is there now.
    If a visible or another busy app's icon took the place, or the bar shifted
    past it, that click goes to the wrong spot. Picks could carry the app instead
    of a place, and give up when it doesn't answer.
- **Open findings (2026-12-26, third round), needing hardware or a decision.**
  - *A mirrored projector* may not count as an external display: `NSScreen.screens`
    lists only the main one of a mirrored set, so nothing that waits for an external
    display happens. `CGGetOnlineDisplayList` should include the other. Needs a
    mirrored display to confirm.
  - *A monitor that disconnects while the displays sleep* counts as connected anew:
    its profile replaces the one picked, and a bar closed by hand opens. MANUAL
    says a pick stays until the displays change, so whether sleep counts is a choice.
  - *The separate bar on another display than the last read* opens the menu bar
    instead (macOS 27), if Accessibility reports icons on one display at a time: the
    saved places are filtered to the arrow's display and none is left.
  - *Saving a layout while a hidden app hangs* still adds that app if Tuckaway
    started, or the app restarted, while it hung: nothing says yet where its icon was.
  - *Dragging the Always Hidden separator past an app that hangs* (macOS 27): the
    app goes back to Always Hidden when it answers, until the bar is next read in
    full. Its section from before it hung is remembered, not which side it's on.
  - *Two icons of one app in Menu Bar Items* are told apart by their order in
    Accessibility. If macOS lists them by position, swapping them swaps their
    names, and the selection goes to the other one. Needs a real menu bar.
  - *The Menu Bar Items menu opened from the keyboard* uses `clickedRow` when there
    is one. If AppKit keeps it after an ordinary click, the menu acts on the row
    clicked last instead of the selected one. Needs real events to see.

- **Always-hidden icons after a call with hidden separators (macOS 27).** The
  separator is out of the bar when the call ends, so icons next to it may be read
  as Hidden instead of Always Hidden. Needs a real call to see.

- **#351 external-monitor visible bar (26.4).** The widest-attached-screen fix is
  code-only; confirm no full-width bar leak on a real second monitor.
- **24h memory dogfood (#361, #326, #386).** Stress cycling found no leak; a long-uptime
  `footprint` sample is still needed before calling these fixed.

- **Known limits found 2026-12-31, not fixed.** *Restart Menu Bar Apps…*: after a
  cancelled logout, an app still waited for isn't reopened, and quitting Tuckaway
  during a restart leaves apps that aren't back yet closed. *Menu Bar Items*: a
  program that isn't an app bundle and hangs is left out without being named, and a
  busy app whose second try gets less far than its first is listed with fewer icons.

## Features

- **#229, picture-only changes.** Activity reveal (macOS 27) notices width and
  text changes through Accessibility; an icon whose picture alone changes (a
  badge dot) would need Screen Recording, and hidden icons aren't drawn.
- **Profiles by Focus.** Reading which Focus is on needs the Communication
  Notifications entitlement, which only a Developer ID (#219) can carry
  ([PROFILES.md](PROFILES.md)).
- **Always-hidden section rework.** Always-hidden items are only reliably hidden when
  "hide separators" is on (see the note in [MANUAL.md](MANUAL.md)). Decouple the two
  and add a way to recover a stuck off-screen item. Reproduce #242 (permanent icon
  loss) with a throwaway defaults profile first.

- **Always Hidden without the 2 s reveal.** With separators hidden, an app opening
  shows the Always Hidden icons for a moment (why: ARCHITECTURE, "Always Hidden
  after a layout change"). Candidate: hold a restriction that allows every
  running app except the known Always Hidden ones, and read the bar under it.
  It would also find late icons. Measure on a real macOS 27 bar first: whether
  swapping it flashes, whether a long allow-list is accepted, and where a new
  icon sits relative to the separator that isn't there. A smaller step is not
  to reveal at all when the app that opened already has a section.

- **Late icons** (macOS 27). An icon added more than 2 s after its app opened is
  missed while icons are hidden. Reopening the bar to read it would flash every
  hidden icon, and polling for it costs work. A design without a flash: after an
  app opens, read only that app's `AXExtrasMenuBar` a few times (say 3, 6, 12 and
  30 s later, off the main thread, stopping when it quits or the bar opens). When
  an item appears, a new app goes to `pending` and one with a known section keeps
  it, so only that app is added to the allow-list. Measure first, on a real bar:
  whether an item created *while* hidden is listed at all (existing ones are),
  and where it sits once shown.
- **Import's relaunch in the App Store build is untested.** It opens a second copy
  with `NSWorkspace` and quits. Whether the sandbox allows that, and the
  Accessibility prompt on macOS 13–26, needs a signed sandboxed copy to measure.
  If it fails, a message asks to quit and reopen Tuckaway.
- **The App Store binary still names MenuBarAgent's settings folder**
  (`Group Containers/com.apple.MenuBar`, in `MenuBarLayoutStore`). It isn't private
  API and nothing opens it there, so `check-app-store-binary.sh` doesn't look for it.
- **The separate bar on macOS 13–26 can't be cancelled while it opens** (about
  0.3 s, `expandHiddenItemsBar`): a display change in that moment isn't noticed.
- **Which windows keep a hidden icon showing** (macOS 27, `MenuBarIconWindow`) is
  a rule not yet measured in real apps: a normal-level window counts as the icon's
  only if its top is within 40 pt below it, it overlaps the icon sideways, and it's
  narrower than 800 pt. An app that places a normal-level panel elsewhere loses its
  icon from the bar after 1.5 s, though the panel stays open.
- **Export contains the coordinates of profiles' places** (MANUAL says so). Leaving
  them out, or asking, is a product choice.

## Done since the Hidden Bar fork

Kept here so they aren't re-filed: hover-to-expand checkbox; login-item failures
surfaced in Settings; VoiceOver can toggle the arrow (`AXPress` with no event);
macOS 27 tutorial text; single-instance guard (#324); ⌘W closes Settings (#276);
settings layout overlap (#355, Settings redesign); notch overflow and the separate
hidden-items bar; native macOS 27 hiding (#360); automatic updates (#220, #197);
certificate-signed releases (1.2.0); every string translated into all 13 languages,
enforced by `LocalizationTests`; an Always Hidden list in Menu Bar Items; the separate
hidden-items bar on macOS 27, with hover, app names, VoiceOver and a right-click menu;
new apps asked about instead of hidden unseen (macOS 27); presentation mode (macOS 27);
the updater retries its relaunch; spacers (#159); activity reveal (#229, width and
text changes); profiles by time of day; renaming and editing profiles; the clock's dropped date while collapsed (#207)
explained in Settings, with a button to Clock Options (macOS 13–26; 27 isn't affected).

## New ideas (2026-11-03 round)

From a brainstorm by another agent (#145), updated after review. Anything that
needs a paid Developer ID, a server, or collecting data was left out.

Built or in review:

- **Undo the new-app answer** for five minutes from the arrow's menu (#155).
- **A rescue panel when the arrow is lost** (macOS 13–26): after
  `rescueArrowIfSwallowed`'s two repairs fail, a panel offers Repair, Settings,
  Quit or Later instead of looping (#156).
- **Check Your Setup** in Settings › General (#158).
- **What's New** after an update, from the bundled changelog (#157).
- **Menu Bar Items groups an app's icons** into one row on macOS 27.
- **Moving icons by rewriting MenuBarAgent's order** on macOS 27, and expanding
  while ⌘ is held over the bar so ⌘-drags work while collapsed (#165, #168).

Still open:

1. **Open a hidden icon's menu with `AXShowMenu` from the separate bar.**
   - *Problem:* a click is sent at a position. `clickNativeHiddenItem` already
     re-reads positions just before clicking, so this is about the few cases
     where that read itself is stale.
   - *Size:* M. The native click path and `AccessibilityMenuBarInventory`.
   - *Risks:* unknown whether MenuBarAgent honours `AXShowMenu` while the
     restriction is held (it ignores accessibility presses then,
     `MenuBarClock.swift`), and not every app implements it, so the click
     fallback stays. Measure before building.
2. **Restore icon order, not just visibility, with a profile.**
   - *Problem:* a profile decides which apps show, but not where their icons sit.
   - *Now possible:* #165 reads and writes MenuBarAgent's order table, so the
     reason this was dropped ("icon positions belong to macOS") no longer holds
     on 27 once the user has granted it.
   - *Size:* M. `MenuBarLayoutStore`, `MenuBarProfiles`.
   - *Risks:* the table also holds apps that aren't running; writing a stale
     order for them could reshuffle the bar when they relaunch, so only apps on
     the bar should be written.
3. **A hiding engine for macOS 26 and earlier that doesn't rely on the
   separator's length.** #144 tried this with the private
   `activate:completion:` call and was closed: it changed the macOS 27 expand
   path for everyone and never got past a stub. Needs a measured design first.

Dropped, with the reason:

- **A `|` separator on macOS 27** (#151): everything left of the arrow is
  hidden there, so a mark on that side separates nothing.
- **Hiding in the App Store build on 27 from a list of apps** (#152): needs a
  private framework (App Review 2.5.1) and reading other apps' accessibility
  trees, which the sandbox blocks.
- **Per-icon hiding within one app** (#427): macOS 27's restriction takes
  bundle identifiers.
- **A "shown when inactive" group** (#154): needs a restriction held while
  expanded, which brings assessment mode's side effects (Now Playing, Live
  Activities) into the expanded bar.
- **Noticing screen recording** (#372) and **picture-only icon changes**
  (#229): no public signal, and hidden icons aren't drawn.
- **A per-app "hide after N minutes"**: nobody asked, and auto-collapse covers it.
- **Exporting the layout as a file**: icon positions belong to macOS, so the file
  would promise more than it can restore. On 27 with the layout grant this is
  partly possible now; see open idea 2.
- **Hiding macOS's own items** (battery, Wi-Fi): the system items on the
  allow-list keep the bar usable, and #437 shows what goes wrong when more of
  them go.

