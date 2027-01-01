# Hands-on checks owed

Features that passed their unit tests and CI but haven't been used in the
running app yet. Work through this on a macOS 27 Mac before the next release,
and tick or fix each one. Remove an entry once it's been checked.

## Setup

Follow "When testing on a machine that runs Tuckaway daily" in
[RUNBOOK.md](RUNBOOK.md): quit the installed Tuckaway, export its settings by
file path, and run a `Release-Direct` build signed with the release identity,
so the installed app's Accessibility grant applies (a Debug build's separate
debug dylib won't load once re-signed):

```sh
xcodebuild -project Tuckaway.xcodeproj -scheme Tuckaway -configuration Release-Direct \
  -derivedDataPath build/DerivedData CODE_SIGN_IDENTITY=- CODE_SIGN_STYLE=Manual DEVELOPMENT_TEAM= build
codesign --force --deep --options runtime --entitlements hidden/Hidden-Direct.entitlements \
  --sign "Tuckaway Release Signing" build/DerivedData/Build/Products/Release-Direct/Tuckaway.app
open build/DerivedData/Build/Products/Release-Direct/Tuckaway.app
```

Afterwards quit it, restore the settings, reopen `/Applications/Tuckaway.app`,
and put any moved icons back. Things learned on 2026-11-03 (macOS 27.2):

- Run from the build folder, the arrow isn't drawn while collapsed (macOS
  only honours the allow-list for an app in /Applications). Read its state
  and title through Accessibility instead, or expand first.
- Moving an icon to **Visible** in Menu Bar Items marks the app kept visible
  unless **Allow Moving Icons…** has been granted (#165), so note the bar's
  order before testing and check `keptVisibleMenuBarApps` when restoring.

Things learned on 2026-11-05 in a macOS 27.2 VM (terminal-mac):
- Install the build in the VM's /Applications so the arrow is drawn while
  collapsed, and start it from a Terminal that has Accessibility, so a new
  build needs no new grant.
- ⌘-drags posted as HID events from a tool run in that Terminal do register;
  a Control-click (to open the arrow's menu) can be posted the same way.
- Restoring settings doesn't restore icon positions: macOS keeps those. Adding
  a spacer shifted the installed app's arrow one place to the right
  afterwards.

## After 2.1.0

- **Menu Bar Items without access:** turn on **Expand across full menu bar**,
  remove Tuckaway from Accessibility and open the tab: only **Grant Access**
  shows. Press it twice; System Settings opens both times. Allow Tuckaway and
  come back: the icons appear without a refresh, and Tuckaway doesn't cover
  System Settings before that.
- Point at a row whose name is cut off: its full name shows.
- **Restart Menu Bar Apps…** with an unsaved document open in an app with a menu bar
  icon: Tuckaway names the app after 10 seconds. Answer its question within two
  minutes: it quits and opens again.
- **Restart Menu Bar Apps…**, then quit Tuckaway at once: the apps come back, then
  Tuckaway quits. Log out during another restart: nothing holds it up.

## From 1.8.0

- **Menu bar icon spacing:** pick Compact, then **Restart Menu Bar Apps…**:
  the confirmation names real apps, they quit and come back in the background,
  and their icons are closer together. Back to Default afterwards.
- **Profile shortcuts** (checked 2026-11-05 in the VM: ⌃⌥⌘N, posted as HID
  key events, switched to the profile and back). Still to check: a shortcut
  already used elsewhere is refused with a message under its row.

## Unreleased

- **Starting Tuckaway**, which begins in `main.swift` now: the first start opens
  Settings, opening it again while it runs leaves one arrow, and it comes back after
  an update and after importing settings. Only the tests have started it that way.
- **Undo a new-app answer** (the question itself was checked 2026-11-03 by
  removing an app from `knownMenuBarApps`): install or relaunch an app that
  wasn't in the menu bar before, answer **Hide** on its question, then Control-click the arrow
  within five minutes: **Undo: keep <app> visible** is there and its icon comes
  back. Answer a second app with **Keep Visible** and the menu offers **Undo:
  hide <app>**. The item is gone after five minutes.
- **Screen Recording settings**: with the separate bar on and Screen Recording
  denied, **Open Settings…** in Check Your Setup opens that pane of Privacy &
  Security (macOS 27 and 13–26 use different addresses). If Tuckaway never asked
  before, macOS's own prompt shows as well and isn't covered up.
- **Check Your Setup** (checked 2026-11-03: "collapsing hides nothing" with
  no hidden icons, "Everything looks right." with one, the picture and caption
  still above it). Still to check: revoke Accessibility and it lists only that
  (no button); separate bar on with Screen Recording off; **Menu Bar Items…**
  and the App Store build on 27. Before the first release that includes it: with
  the bar open, Auto-collapse off and separators shown, open an app and check: it
  says the menu bar hasn't been read since it changed, and has the answer when you
  show and hide the icons and press **Check Your Setup** again, also during a call.
- **Moves with Allow Moving Icons… granted**, before the first release that includes
  them: a hidden icon into Visible right beside Wi-Fi; an app marked Keep Visible back
  to Hidden, where it hides; an app with two icons, which shouldn't be seen swapping.
- **Find Hidden Icon behind a full-screen app**, opened with its shortcut: Return
  beeps and nothing in that app is clicked. The same for the only hidden app after
  it quits.
- **With an update message left open**: the bar hides after its delay, and hovering
  opens it.
- **A show/hide shortcut with ⌘**, pointer in the menu bar: it opens a hidden bar, and
  closes an open one and the separate bar, also while ⌘ is held a little longer.
- **A place from another Mac**: with Location access never asked for, import a file
  with one. Check Your Setup offers **Grant Access** and macOS asks. Then wait three
  minutes and use a second profile at this place: it's found.
- **A move in Menu Bar Items that fails**: the message says the lists show where
  the icon ended up only once they do. Not seen on a real bar yet: that the bar
  can't be read then, or that the icon's app doesn't answer.
- **What's New** (checked 2026-11-03: 1.8.0's notes shown once, version
  recorded, **Done** closes it; 2026-11-05 in the VM: with `hasLaunchedBefore`
  deleted, Settings opens and What's New doesn't).
- **Profile ⋯ menu** (checked 2026-11-05 in the VM: Rename…, Use Current
  Layout, Remove App, Delete Profile… asks first, the row lists the apps;
  that pass found Dock and WindowManager listed, fixed in #170; the shortcut
  still works under the new name, and a taken name shows "A profile named
  “Late” already exists.").
- **Delete Profile in the arrow's menu**: the question comes to the front, also with
  another app active, and **Cancel**, Return, Esc and
  ⌘. keep the profile. The question before an import answers to them the same way.
- **Naming a profile** from the arrow's menu with a name that's taken: the question
  comes back with the name and says so.
- **Separate bar while it opens** (macOS 13–26, Hover to expand on): hover until
  the row starts to open and click the arrow at once. Neither the row nor the
  menu bar's icons stay open, and nothing black stays over the menu bar.
  Option-click it instead: the menu bar opens.
- **Icon opened from the separate bar while a call ends** (macOS 27): open an
  icon's menu there during a call and end the call with the menu open. The icon
  stays until the menu closes, and then hides.
- **Control-click in the separate bar**, also letting go of Control before the
  button, shows the icon's menu; a plain click right after opens the icon.
- **Schedule…** (checked 2026-11-05 in the VM: a 00:52–00:54 window switched
  the profile on within 3 s of 00:52 and back to the arrow within 4 s of
  00:54; the row shows "00:52 – 00:54"). Still to check: pick another
  profile inside the window and confirm it stays.
- **Show hidden icons briefly when they change:** with a hidden app whose icon
  shows text or changes width (a timer, a download count), wait for a change:
  it shows for about 8 seconds, then hides. An Always Hidden app never shows.
  Expanding and collapsing doesn't reveal anything by itself.
- **Show an app's hidden icon after it updates:** hard to trigger on demand;
  editing `knownAppVersions` in Tuckaway's defaults to an old version for a
  hidden app, then relaunching that app, simulates it. It shows for 30 seconds.
- **Spacers** (checked 2026-11-03: one left of the arrow is 2 pt collapsed and
  18 pt expanded). Still to check: one ⌘-dragged between visible icons keeps
  its width; a width change; positions survive a relaunch.
- **Show how many icons are hidden** (checked 2026-11-03: **1** with one hidden
  icon, gone when expanded). Still to check, from /Applications: the arrow
  still clicks and right-clicks normally with the number showing.
- **Collapse when the Mac locks or sleeps:** expand, lock the screen (⌃⌘Q),
  unlock: collapsed.
- **Expand across full menu bar caption:** reads well and doesn't crowd the
  Appearance section.

- **Clicks on the arrow and VoiceOver**: a click, an Option-click (hides the
  separators) and a Control-click (the menu) still do that, also twice in a row
  and right after another click; with VoiceOver on, ⌃⌥Space on the arrow only
  shows or hides, and its **Show Menu** action opens the menu. Tested only with
  made-up events.
- **Unplugging a display with "Expand with an external display" on**: the bar
  hides about two seconds later, and with Menu Bar Items open only once it closes.
- **Hiding the bar with a display holding it open**: with a full-screen app in
  front, hide it with the shortcut, then leave the full-screen Space. It is hidden
  about two seconds later, and stays hidden.
- **The display option while the bar is hiding**: with a display connected, click
  the arrow to hide the icons and turn on "Expand with an external display" at
  once. The bar opens and stays open.
- **⌘ while the bar is hiding** (macOS 27): click the arrow to hide the icons, move
  into the menu bar and hold ⌘ at once. The icons stay, can be dragged, and hide
  about a second after you let go.
- **Screen notices that change nothing**: with icons hidden, play an HDR video or
  switch HDR on, change the brightness, and show or resize the Dock. The bar and the
  separate bar stay as they are. Changing the resolution still re-reads the icons.
- **Two displays**: in Menu Bar Items, move an icon into an empty list with the
  arrow on either display.
- **Menu Bar Items with VoiceOver**: Move Up and Move Down several times in a row
  move the same icon, which stays selected and in view, also in a long list, and
  each move is read out. Then do it with two icons of one app.
- **Menu Bar Items with a busy app**: `kill -STOP` an app with an icon and press
  refresh; the message names it. Move another icon past it: the pointer is back within a
  few seconds. After `kill -CONT` and a refresh it's listed again.
- **Settings file**: export, change a few settings, import; Tuckaway relaunches with
  the exported ones.
- **Login Items**: with Launch at login on, turn Tuckaway off in System Settings ›
  General › Login Items; Check Your Setup says so and its button opens that pane.

## macOS 13–26 only

Needs a Mac on 26 or earlier.

- **Arrow rescue notice**: ⌘-drag the arrow to the far left of the
  bar, past the separator, collapse, and relaunch — the first repair puts it
  back. The notice itself appears only when two repairs in a row
  don't bring the arrow back (one that works starts the count over), so moving
  it away again isn't enough; the bar has to be too full for it. Then the
  panel appears under the menu bar (on the main display, since the arrow has none) and **Repair Menu Bar** clears it. Do it
  again and press **Later**: the panel closes and doesn't come back
  on the next collapse.
- **Clock date note (#207):** with the clock's Show Date on "When Space
  Allows", Settings › General shows the note; **Clock Options…** opens System
  Settings on the Control Center pane.
