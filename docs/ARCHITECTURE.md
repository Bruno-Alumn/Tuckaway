# Architecture

Tuckaway is a single-process AppKit menu-bar utility: about 5.7k lines of Swift
plus a small Objective-C shim, with one dependency,
[HotKey](https://github.com/soffes/HotKey). There is no helper app or daemon.
Its only network use is the direct build's update check. The UI is the arrow
and separator status items, their menu, and one Settings window.

## Two builds

The same target builds two ways, chosen by configuration:

| | Direct download (`Debug-Direct`, `Release-Direct`) | App Store (`Debug`, `Release`) |
|---|---|---|
| Sandbox | No (`Hidden-Direct.entitlements` is empty) | Yes (`Hidden.entitlements`) |
| Compile flag | `HIDDENBAR_NATIVE_VISIBILITY` | none |
| Hiding on macOS 27 | `NativeVisibilityEngine` | none; shows a one-time notice |
| Hiding on macOS 13–26 | `LegacyLengthEngine` | `LegacyLengthEngine` |
| Menu Bar Items manager, macOS 27 sections | Yes (Accessibility works outside the sandbox) | No |
| Updater | Yes | Not compiled in |

The flag also keeps everything only the direct build may contain out of the App
Store binary: the updater, `NativeVisibilityEngine` with its bridge, shim, clock
and capture monitor, and the private preference calls of `MenuBarLayoutStore`
(which then reports itself unsupported). App Review scans for private names even
in code that never runs. `scripts/check-app-store-binary.sh` fails if any of them
is back, and CI runs it. The unit-test target defines the flag in every
configuration, because it compiles those sources itself.

The **Tuckaway** scheme runs and archives the direct configurations; the
**Tuckaway App Store** scheme uses the sandboxed ones. Releases on GitHub must
come from `Release-Direct` (see the [runbook](RUNBOOK.md#release)).

## Hiding engines

`StatusBarController` decides *what* the user wants (collapsed or expanded,
which sections exist). A `MenuBarEngine` decides *how* the menu bar is made to
do it. The controller calls `collapse` / `expand` / `updateAlwaysHiddenSection`
/ `invalidateLayout` and never writes a status-item length itself.
`MenuBarEngineFactory` is the one place that picks an engine:

```swift
usesNativeVisibility  // HIDDENBAR_NATIVE_VISIBILITY && macOS >= 27
    ? NativeVisibilityEngine(items:)
    : LegacyLengthEngine(items:)
```

### LegacyLengthEngine (macOS 13–26)

macOS offers no API to hide other apps' icons before macOS 27, so this engine
fakes it with geometry. The separator status item's **length is inflated to
roughly the width of the widest attached screen**, pushing every icon to its
left off-screen. Collapsing and expanding flips that length between about 20pt
and the inflated value.

```mermaid
flowchart LR
    subgraph menubar [menu bar, right to left]
        direction RL
        ARROW["arrow item\n(toggle)"]
        SEP["separator item\n20pt expanded / ~2x screen width collapsed"]
        HIDDEN["other apps' icons\npushed off-screen when collapsed"]
        ALWAYS["always-hidden separator\n(optional)"]
    end
    ARROW --- SEP --- HIDDEN --- ALWAYS
```

- The menu bar repeats on every display, so the collapse length comes from the
  **widest** screen (`NSScreen.screens`), never `NSScreen.main`. It is
  re-applied on `didChangeScreenParametersNotification` (display hot-plug).
- The length is bounded: `max(500, min(widestFrameWidth * 2, 10_000))`. macOS
  enforces a hard 10,000pt maximum on `NSStatusItem.length`.
- `isCollapsed` is derived state (`separator.length > 20`), not an equality
  check, so it survives the length being recomputed while collapsed.
- macOS inserts new status items on the far left, which is inside the hidden
  zone; that is inherent to the trick.
- On macOS 27 the system ejects an over-wide separator from the layout (#360).
  The engine detects that, expands, and posts `legacyHideUnavailable`. The
  App Store build then shows its one-time notice pointing at the direct
  download.

### NativeVisibilityEngine (macOS 27, direct build)

macOS 27 has a menu-bar visibility restriction behind its assessment (exam)
mode. This engine reads which apps the user ⌘-dragged into each section and asks
macOS to keep only the visible ones. macOS hides the rest and reflows the bar
itself, so the result doesn't depend on display width, the notch, or the
frontmost app's menus.

- **The arrow is the boundary.** Apps left of it (LTR) are hidden; the regular
  separator is taken out of the bar. The always-hidden separator, when enabled,
  marks a third section and is shown only while that section is visible so it
  can be ⌘-dragged.
- **`HBNativeVisibilityShim` (Objective-C)** is the only code that touches the
  private `MenuBarClientCore` framework. It is Objective-C so exceptions from a
  changed private API can be caught instead of crashing. It is empty
  without the compile flag. `NativeVisibilityBridge` wraps the
  held restriction: hiding lasts until it is invalidated or the process exits,
  when macOS restores the bar by itself.
- **`AccessibilityMenuBarInventory`** lists other apps' status items through
  public Accessibility API (each app's `AXExtrasMenuBar`). It needs the
  Accessibility permission (shown as Device Control and Data Access on 27) and
  cannot work in the sandbox. **`MenuBarLayout`** resolves each item's section
  from its frame relative to the separators, per display.
- **Granularity is per app.** The restriction takes bundle identifiers, so an
  app's icons hide or show together (#427).
- **The effective layout.** Everything that decides what shows while collapsed
  goes through `effectiveLayout`: the sections read from the bar, then kept and
  undecided new apps, or instead the active profile's apps
  (`ProfileApplying.setProfile`, `MenuBarProfiles`), then the frontmost app if
  "show the icon of the app you're using" is on (`ActiveAppShowing`), and apps
  whose hidden icons just changed (`ActivityRevealing`). Always Hidden wins
  over all of them except new apps still being asked about and kept ones (with
  a profile, those it lists). `ActivityRevealMonitor` polls every 2 s while collapsed,
  reading the hidden icons' width and title, description, help and value
  through Accessibility off the main thread. A change reveals the app for 8 s.
  An app's first read after collapsing or after a reveal is only a baseline,
  so showing and hiding it can't set it off again. Picture-only changes aren't
  visible to Accessibility. The collapse allow-list, `hiddenItems` (the separate
  bar and Find Hidden Icon), peeking and the fresh read on collapse all use it,
  so a change in one place reaches all of them. A change while a collapse is in
  flight is re-applied when it lands. Profiles can follow a display connection
  (`MenuBarProfiles.displaysChanged`, using `CGDisplayIsBuiltin`, so a closed
  MacBook at a desk counts), a schedule, an app or a place. `chosen` is the user's
  pick and `switches` the triggers in effect over it, oldest first; the last one
  decides, and each ends on its own. Picking a profile clears them. `switched`
  keeps what each trigger last wanted, so a pick isn't overridden until the trigger
  starts anew; for a schedule `scheduleStartDay` tells today's window from
  yesterday's. An edit (a delete, a rename, a changed or removed schedule) isn't a new start:
  `settle` hands the trigger's switch, in its place, to what it wants next, and
  under a pick only the record changes.
- **Find Hidden Icon.** `HiddenIconSearchController` lists `hiddenItems` by name in
  a key-capable non-activating panel; opening one reuses the separate bar's
  peek-and-click (`clickNativeHiddenItem`). Filtering is `HiddenIconSearch`.
- **Presentation mode.** `PresentationModeProviding.setPresenting(true)` holds a
  restriction that allows no app but Tuckaway; collapse and expand only update
  `state` meanwhile, and ending it re-applies that state (after about 2 s of
  showing everything if the layout changed meanwhile). It survives
  `invalidateLayout`, waits for a collapse in flight, and, unlike the other
  states, keeps hiding while a camera or microphone is in use. It wins over
  profiles and the frontmost app.
- **Always Hidden after a layout change.** With separators hidden, a restriction
  is normally held even in the open bar. An app opening, a wake or a display
  change lifts it, so Always Hidden icons show until things settle (2 s, longer
  while the pointer is in the menu bar). This is on purpose. A new app has no
  icon yet when it opens, and any restriction made before its icon was read
  hides it without the new-app question. Holding one that allows every running
  app but the Always Hidden ones would avoid the flicker, but then a new icon
  can't be placed: the always-hidden separator it has to be compared with is out
  of the bar while its section is hidden. See BACKLOG.
- **Undo.** `NewAppAnswerUndo` keeps the last answer for five minutes, so the
  arrow's menu can offer the opposite answer to it, in the profile it was given in
  or one saved from the layout since; the item hides itself once
  it ages out or the app quits, since a decision about a missing app can't be
  seen to matter.
- **New apps.** macOS puts a new app's icon on the hidden side.
  `NewMenuBarAppTracker` (persisted by `UserDefaultsNewMenuBarAppStore`)
  remembers every app seen; the first read only records what is there. A new
  app that doesn't answer a read shows, but isn't recorded until one finds it. A new
  app found on the hidden side stays visible (pending) and is reported through
  `NewMenuBarAppReporting`; `NewMenuBarAppPromptController` asks under the
  arrow. Keep Visible marks the app (kept) rather than ⌘-dragging its icon:
  synthesized drags didn't pass Tuckaway's own arrow on 27.2. Menu Bar Items
  lists kept apps as Visible and clears the mark when one is moved out.
- **Apps that hang.** One that doesn't answer a read counts as visible, so nothing
  unknown gets hidden. `hangingHiddenApps` keeps the section a hidden one was in:
  saving a layout leaves it out, and it goes back there once it answers.
  `refreshShownApps`, which reads while a restriction is held, doesn't use the
  always-hidden separator, as that is out of the bar then. It can tell the arrow's
  two sides apart, and an app from Always Hidden left of the arrow stays in it.
- **⌘-dragging while collapsed.** A held restriction freezes the bar's order,
  so a ⌘-drag does nothing, and expanding after the press is too late.
  `StatusBarController.updateCommandKeyMonitor` expands as soon as ⌘ is held
  with the pointer over the menu bar. Pointer moves are watched only while ⌘ is
  held.
- **Assessment-mode side effects (#437).** While collapsed, macOS also hides
  Now Playing, Live Activities and the recording-indicator capsule, and ignores
  clicks on the clock. Two monitors soften this:
  - **`CaptureActivityMonitor`** watches microphone and camera use through
    public CoreAudio/CoreMediaIO state. While either is active, no restriction
    is held, so the recording capsule stays visible.
  - **`MenuBarClock`** watches for clicks on the clock, briefly lifts the
    restriction and presses the clock through Accessibility, so Notification
    Center still opens.

  Screen recording has no public signal and is not covered.

## Topology

```mermaid
flowchart TD
    AD[AppDelegate] -->|owns| SBC[StatusBarController]
    AD -->|registers| SM["SMAppService.mainApp\n(login item)"]
    AD -->|global hotkey| HK[HotKey]
    AD -->|start| UP[Updater]
    SBC -->|status items| NSB[NSStatusBar.system]
    SBC -->|collapse / expand| ENG{{MenuBarEngine}}
    ENG --> LEG[LegacyLengthEngine]
    ENG --> NAT[NativeVisibilityEngine]
    NAT --> SHIM[HBNativeVisibilityShim\nprivate MenuBarClientCore]
    NAT --> INV[AccessibilityMenuBarInventory]
    SBC -->|optional| HIB[HiddenItemsBarPanelController\nfloating row of hidden icons]
    SBC -->|optional| NOC[NotchOverflowController\nicons behind the notch]
    PREFS[Preferences facade] -->|UserDefaults| UD[(UserDefaults)]
    PREFS -->|posts| NC{{NotificationCenter\n.prefsChanged / .alwayHideToggle}}
    NC --> SBC
    PWC[PreferencesWindowController\nSettings: General, Menu Bar Items, About] --> PREFS
    SBC -->|menu| PWC
    SBC -->|menu| UP
    UP -->|releases/latest| GH[(GitHub API)]
```

- **`AppDelegate`**: registers default preferences, enforces a single running
  copy, migrates Hidden Bar preferences once, sets up the hotkey and login
  item, and starts the updater.
- **`MenuBarRescue`**: the pure decision behind "the arrow is off screen". It
  reports `.repair` while the arrow is outside every screen's frame (plus 8pt of
  slack for a bar mid-reflow) and repairs are under the limit, `.giveUp` after
  it, and `.none` whenever there is nothing to judge. `StatusBarController` acts
  on it and a capped-out bar shows `ArrowLostNoticeController`'s panel. A change of
  displays closes that and lets the bar hide once more, as the arrow may fit now.
- **`StatusBarController`** (`Features/StatusBar`, the core of the product):
  - owns the status items and builds a fresh menu on every Control-click;
  - decides when to collapse and expand: auto-collapse timer, collapse on app
    switch, hover to expand, empty-menu-bar clicks, external-display expansion;
  - restores the status items if they were ⌘-dragged off the bar;
  - re-reads the bar when the displays change. macOS posts the same notice for the
    brightness range or the Dock, so it first compares `ScreenLayout` (each
    display's ID, frame and notch).
- **`CollapseSupervisor`** (`Features/StatusBar`): what happens after a collapse
  is interrupted (an app opening, a wake, a display change) or fails: hide again
  once things settle, wait while the user is in the menu bar, stop after three
  failed retries, keep the arrow on the engine's state.
  A bar that opens without `willExpand()` first counts as opened by the engine
  (it couldn't read the icons after a call, say) and is hidden again too, so
  every deliberate way to open it calls that. While Menu Bar Items is open
  nothing hides; the controller's `hidesAfterManaging` remembers to do it
  afterwards, and the window waits for its last icon move before it ends item
  management. The controller passes in
  its side as closures and the delay is injected, so the unit tests play these
  races against the real `NativeVisibilityEngine` without waiting.
- **`StatusBarEnvironment`** (`Features/StatusBar`): what the controller takes
  from the system: the status bar, the engine, delays, the pointer, displays and
  the Accessibility permission. `StatusBarControllerTests` replaces it, with
  `Preferences.store`, to run the real controller without touching the
  developer's menu bar or settings.
- **`Preferences`** (`Common/Preferences.swift`): typed accessors over
  `UserDefaults`. Setters post `NotificationCenter` notifications that the
  controller and the Settings window observe; there is no other state store.
- **Settings window** (`Features/Preferences`, `Features/About`):
  - `PreferencesWindowController` is an `NSTabViewController` with native
    toolbar tabs.
  - **General** is a SwiftUI grouped `Form` (`GeneralSettingsView`) bound
    straight to `Preferences`. **Check Your Setup** feeds `SetupCheck` the
    values the app already holds (permissions, whether the separate bar is on,
    how many icons are hidden, whether the engine has read a layout or failed to, whether the
    arrow is reachable by `MenuBarRescue.isReachable`) and shows the returned issues;
    `SetupCheck` decides nothing else, so the reasons are unit-tested.
  - **Menu Bar Items** (`MenuBarItemManagerViewController`) lists items through
    Accessibility. It moves them by posting a synthetic ⌘-drag in the real menu
    bar. On macOS 27 it first rewrites the order instead (`MenuBarLayoutStore`):
    MenuBarAgent keeps a weight per item in
    `~/Library/Group Containers/com.apple.MenuBar/…/com.apple.MenuBar.plist`
    (`TrailingItemPreferredPositions`; larger is further left, keys are
    `status:<bundle ID or executable name>::<autosave name>`). A write through
    cfprefsd into that container (`_CFPreferencesSetValueWithContainer`) reflows
    the bar at once; a write to the file alone is ignored until MenuBarAgent
    restarts. The container is protected, so the user chooses it once in an
    open panel (**Allow Moving Icons…**) and the grant is kept as a
    security-scoped bookmark. `MenuBarPositionPlan` picks the weights.
    macOS's own items can't be told apart there, so beside one the icon goes next to
    the arrow or separator and drags do the rest. The
    drags then only verify the result, or take over without the grant. Writes
    don't apply while a visibility restriction is held, which item management
    lifts by expanding. Reading the lists gives each app 0.25 s per
    answer, and one that uses it up a second try with 1 s (`AccessibilityAnswer`). An
    app still busy then is named; a helper that refuses at once isn't. A time limit set on an app's element
    doesn't hold for elements read from it (1.5 s each on 27.2), so each gets its own.
  - **About** is SwiftUI.
  - Global-shortcut recording goes through a local event monitor while the
    General tab is listening.
- **`HiddenItemsBarPanelController`**: the optional separate bar. It captures
  hidden icons (Screen Recording) into a floating panel and forwards clicks
  (Accessibility). On macOS 13–26 it captures each icon's status-item window.
  macOS 27 creates none (icons are drawn into the menu bar itself), so there
  the controller asks `NativeVisibilityEngine` to *peek*: allow the hidden
  section too, while staying collapsed and reusing the cached layout. It covers
  the strip with a still image (`HiddenItemsBarFreezeController`), captures the
  strip with ScreenCaptureKit leaving out its own windows
  (`MenuBarStripCapture`), crops each icon at the Accessibility frames from the
  last unrestricted read, and ends the peek. A click peeks again, clicks the
  real icon and ends the peek once the windows the click opened have closed.
  `MenuBarIconWindow` leaves out ordinary windows, which don't need the icon: those
  on the normal window level that don't hang from it.
  Any layout change closes the row: its clicks go to positions.
- **`NotchOverflowController`**: on notched Macs, lists icons the notch covers
  in a menu (**Show Notch Items**). Its geometry is pure and unit-tested.
- **`Updater`** (`Features/Update`): see [Updates](#updates).

## Behavior layers

| Layer | Mechanism | Cost when unused |
|---|---|---|
| Auto-collapse | One-shot `Timer` after expanding. When it fires with the pointer in any screen's menu-bar band, it re-arms instead of collapsing. | None |
| Collapse on app switch | `NSWorkspace.didActivateApplicationNotification` | None |
| Hover to expand | Global `.mouseMoved` monitor plus a 0.5s dwell timer, installed only while the preference is on | Monitor not installed |
| Empty-menu-bar click | Global click monitor; an Accessibility hit test (`AccessibilityHit`, off the main thread; answers later than 1 s are dropped) confirms the click hit the bare `AXMenuBar` | Monitor not installed |
| Self-restore | `isVisible = true` forced on Tuckaway's items at launch; ⌘-dragging them off would otherwise leave no UI | None |
| Always-hidden section | A second separator item, gated by `alwaysHiddenSectionEnabled` | Item not created |

## Updates

`Updater` is only in the direct build. Its alerts, like every alert that isn't a
direct answer to a click, go through `RunLoop.afterMainQueue`: `runModal` inside
a main-queue block stops the main queue until the alert is closed.

1. **Check:** a `GET` to
   `api.github.com/repos/Bruno-Alumn/Tuckaway/releases/latest`. It runs about
   10 seconds after launch and on an hourly timer, but only once a day has
   passed (`lastUpdateCheck`), and only when `automaticallyChecksForUpdates` is
   on. Manual checks ignore both conditions. Only an answer counts as a check, so
   a failed one is tried again an hour later; `lastFailure` tells Settings why.
2. **Compare:** `ReleaseVersion` compares dotted numbers (`1.10 > 1.9`,
   `1.2 == 1.2.0`). Drafts and prereleases are ignored, and
   `skippedUpdateVersion` suppresses automatic prompts only.
3. **Download:** `GitHubRelease.appPackage` picks `Tuckaway.dmg`, falling back
   to a zip for releases made before the DMG switch.
   `UpdateProgressWindowController` shows the download and the steps up to the
   swap. Cancelling clears `Updater.installing`; whatever the download or the
   checks then come back with is deleted.
4. **Unpack:** a DMG is mounted read-only with `diskutil image` on macOS 27
   (`hdiutil` on older systems) and the app copied out with `ditto`; a zip is
   extracted with `ditto`.
5. **Verify:** the app must have the same bundle ID, a version equal to the tag,
   pass `codesign --verify --deep --strict`, and satisfy the running app's
   designated requirement (same bundle ID and signing certificate; checked
   with `SecStaticCodeCheckValidity`). A running app that is itself ad-hoc
   signed (a Debug build, a CI package, a build from source) has no certificate
   of its own, so the download must satisfy `Updater.releaseRequirement`, the
   Tuckaway Release Signing certificate, instead; `codesign --verify` alone
   would pass anyone's ad-hoc bundle. (1.1.0 and earlier, which shipped ad-hoc,
   still run their old updater and accept any validly signed download.) If
   anything fails, nothing on disk changes.
6. **Swap:** the running bundle is moved aside and the new one moved in, rolling
   back if the second move fails. If rollback also fails, the old app's backup is
   preserved rather than deleted with the work folder. A detached `/bin/sh` waits
   for the old process to exit, opens the new app, and deletes the backup.

Translocated or read-only copies get a **Download** button that opens the
release page instead.

**What's New** works in both builds and needs no network.
`scripts/embed-release-notes.sh` copies `CHANGELOG.md`'s released sections
(`## v…` and below) into `Contents/Resources/WhatsNew.md`, from a build phase
in Release configurations and again in `package-dmg.sh`, which refuses a version
without its own section. Parsing stops where the versions stop going down, because below
Tuckaway's v1.0.0 the changelog keeps Hidden Bar's history (v1.11.1 and older).
At launch `WhatsNew.plan` picks the sections newer
than `lastSeenWhatsNewVersion` and no newer than the running version, and
records the running version (never an older one). A fresh install
(`hasLaunchedBefore` unset) records without showing. Someone updating from a
version before What's New has no recorded version and sees only the current
release. `WhatsNew.lines` puts Security, Added and Changed before Fixed and
keeps the first ten fixes, so list the ones that matter most first.

## Autostart

macOS 13+ `SMAppService.mainApp`: the app registers itself, and the login item
is visible and revocable in System Settings › General › Login Items. If
registration fails, the preference reverts and an alert explains where to fix
it. Debug builds and copies in Xcode's `Build/Products` never register: they share
the installed copy's settings, so one run used to add a second login item.
On first launch after upgrading, a one-time migration deauthorizes the
legacy `com.dwarvesv.LauncherApplication` helper registration (the BTM database
never garbage-collects those; see Apple TN3111). The helper app itself is gone.

### One running copy

`SingleInstance` lets one copy per user run, from any folder. Each copy takes an
exclusive `flock` on `~/Library/Application Support/<bundle ID>/instance.lock`
before it creates anything; the kernel releases it when the process ends. The
list of running apps alone can't decide between copies that start together, but
it is still checked, because versions before the lock don't take it. The app does
nothing at launch when it only hosts unit tests.

## Security posture

- **App Store build:** sandboxed, hardened runtime, no network entitlement, no IPC
  surface. It reads and writes only settings files the user picks. Import
  relaunches by asking macOS for a second copy and quitting, letting go of the
  instance lock in between; it runs no subprocess. It contains no private API
  names (see [Two builds](#two-builds)).
- **Direct build:** unsandboxed, because native hiding and the Accessibility
  inventory don't work in the sandbox.
  - It loads one private framework, `MenuBarClientCore`, only through the
    exception-catching shim.
  - Its only network request is the update check. Apart from
    Import's relaunch, the updater is the only code that runs subprocesses (`diskutil`/`hdiutil`, `ditto`, `codesign`,
    `xattr`, and the `/bin/sh` relauncher). They get fixed tool paths and pass paths as
    arguments, never interpolated into a shell string.
- **Both builds:**
  - The only dependency, HotKey (a small Carbon `RegisterEventHotKey` wrapper),
    is locked by the committed `Package.resolved`.
  - The hover monitor only reads pointer position.
  - About-window links are hardcoded.
- Releases are signed with a self-signed certificate, the same one every time
  (see the [runbook](RUNBOOK.md#release-signing)). macOS's privacy permissions
  key on that identity, so they survive updates. Gatekeeper still treats the app
  as unidentified until there is a Developer ID.

## Known architectural limits

- **macOS 27 is per app and private.** Native hiding uses a private framework
  and assessment mode. Apps hide as a whole (#427), the side effects in #437
  remain for Now Playing, Live Activities and screen recording, and a future
  macOS could change or remove the API.
- **App Store build on macOS 27** cannot hide: the sandbox denies the
  Accessibility lookups that locate the sections.
- **The notch (legacy engine):** hidden icons can sit under the notch. Notch
  overflow lists them in a menu rather than moving them.
- **Other apps' open menus:** interaction awareness is based on pointer
  position. A pointer deep inside another app's open dropdown is below the
  menu-bar band, so an auto-collapse can still fire there.
- **DMG tooling requires macOS 13–26 fallback.** macOS 27 uses `diskutil
  image`; older systems use the deprecated but still supported `hdiutil`.
