# Manual

Everything Tuckaway can do, including the parts with no UI.

## Basics

- **Left- or right-click the arrow** (`<` / `>`): expand or collapse the hidden section.
- **Control-click the arrow** or **click the separator** (`|`): the menu.
  - **Auto-collapse** (checkmark, ⌘T)
  - **Show/Hide separators** (⌘S)
  - **Manage Menu Bar Items…**
  - **Find Hidden Icon…** (macOS 27, direct-download build)
  - **Profiles** (macOS 27, direct-download build)
  - **Presentation Mode** (macOS 27, direct-download build)
  - **Check for Updates…** (direct-download build)
  - **Settings…** (⌘,)
  - **Quit Tuckaway** (⌘Q)

  On Macs with a notch, **Show Notch Items** appears at the top when notch
  overflow is on.
- **⌘-drag** icons in the menu bar to move them across the separator: icons to
  the separator's left are hidden when collapsed.
- **Option-click the arrow**: show/hide the separators and the always-hidden
  area without expanding.

### macOS 27, direct download build

The direct (non-App Store) build hides icons natively on macOS 27, and the
**arrow itself is the boundary**: there is no `|` separator. ⌘-drag icons to
the arrow's left to hide them when collapsed, to its right to keep them
visible. The always-hidden separator still appears (while expanded) when that
section is enabled.

- Needs **Device Control and Data Access** permission (System Settings › Privacy
  & Security), called **Accessibility** on earlier macOS versions, to see where
  your icons are. Without it the bar stays expanded.
- Hiding is per app: an app with several icons hides or shows them together.
- **New apps are asked about.** macOS puts a new app's icon on the hidden side.
  Tuckaway keeps it showing and asks under the arrow whether to keep it
  visible. **Keep Visible** keeps that app showing wherever its icon sits (Menu
  Bar Items lists it under Visible; drag it to Hidden there to undo).
  **Hide** hides it like the rest. A helper that shows an icon and quits takes
  its question with it. For five minutes after answering, the arrow's menu
  offers **Undo: keep <app> visible** or **Undo: hide <app>**, so a reflex
  answer can be taken back without opening Menu Bar Items.
- These macOS items always stay visible: clock, Control Center, Wi-Fi,
  Bluetooth, Sound, Battery, Display, Keyboard and Screen Mirroring.
- With more than one display, an app stays visible if it is on the arrow's
  visible side on **any** display. A monitor change, wake, or app launch shows
  everything for a moment; about two seconds after things settle, Tuckaway
  re-reads the layout and hides again (it waits while your pointer is in the
  menu bar). If it still can't read a complete layout, the bar stays expanded.
- Clicking the clock opens Notification Center as usual. macOS ignores the
  clock while it hides icons this way, so Tuckaway lifts the hiding for a
  moment and clicks the clock for you; the hidden icons show for under a
  second while it does.
- Run Tuckaway from `/Applications`; macOS only recognizes that copy as
  Tuckaway, and a copy elsewhere hides its own arrow.

#### Find Hidden Icon

**Find Hidden Icon…** in the arrow's menu (or its shortcut) lists your hidden
icons by name under the arrow. Type to filter, use ↑ and ↓, and press Return
(or click a name) to open that icon's menu: Tuckaway shows it for the click and
hides it again once the menu closes. Esc or clicking elsewhere closes the list.
It shows eight names at a time; click the small arrows above and below for more.
It shows app names and icons, so it needs no Screen Recording.

#### Profiles

**Profiles** in the arrow's menu saves sets of visible apps to switch between
(macOS 27). **Save Current Layout as Profile…** names what the collapsed bar
shows right now and switches to it; a name already in use is refused (use
**Use Current Layout** in Settings to change that profile). Pick a profile to show only its apps while
collapsed, or **Use the Arrow** to go back to your ⌘-dragged layout. Expanding
still shows everything. New apps are still asked about, and Keep Visible adds
them to the active profile. The active profile is remembered across restarts;
**Delete Profile** removes one. Profiles are included in the exported settings file.

**When a Display Is Connected** picks a profile to switch to while a second
display is attached, including with the MacBook closed; unplugging it switches
back to what was active before.
Choosing a profile yourself while docked sticks until the displays change.

Each profile can have a shortcut, set under **Profiles** in Settings › General
(the section appears once you've saved a profile). Pressing it switches to that
profile, and pressing it again goes back to the arrow. Keys already used by
another Tuckaway shortcut are refused with a message, deleting a profile drops its
shortcut, and the shortcuts are included in the exported settings file.

The **⋯** button next to each profile in Settings edits it. **Rename…** changes
its name (its shortcut and display switching follow), **Use Current Layout**
replaces its apps with the ones the collapsed bar shows now, **Remove App**
takes one app out, **Schedule…** uses it between two times of day, and
**Delete Profile…** removes it after asking. Each row
lists the profile's apps, and its times if it has a schedule, under its name.

**Use While an App Is Open…** picks an app; while it runs, Tuckaway uses
that profile, and when it quits, goes back to the one you had. It follows the
same rules as a schedule.

**Use at This Place…** saves where your Mac is now (say, at work) and asks how
far from it still counts: 100 m, 250 m, 500 m or 1 km. You can name it (Home,
Work) so the profile's row and the Profiles menu say which place. While the Mac is that
close, Tuckaway uses the profile, and when it leaves, goes back to the one you
had, by the same rules as a schedule. The first time, macOS asks to let
Tuckaway use your location; it's only checked while some profile has a place,
to the nearest hundred meters, and Tuckaway sends it nowhere. **Move Place Here…**
replaces the saved place with where the Mac is now, and **Stop Using at a
Place** removes it.

A scheduled profile switches on when its time starts (or when the Mac wakes
inside it) and back to the profile you were using when it ends. Picking another
profile in between stays until the next time starts, on another day too. A window that ends before
it starts, such as 22:00 to 7:00, runs overnight, and midnight to midnight is
the whole day. If two windows overlap, the
first profile in the menu wins.

#### Presentation Mode

**Presentation Mode** in the arrow's menu (or its shortcut) hides every app's
icon, the ones you keep visible too, for screen sharing and recordings. The
clock, Wi-Fi, battery, Control Center and Tuckaway's arrow stay. Click the arrow
or choose it again to turn it off; the bar goes back to how it was. It lasts
until then, or until Tuckaway quits. Unlike normal hiding, it keeps hiding
while a camera or microphone is in use, since that's when you share your
screen; the colored dot in the screen corner still shows.

#### While collapsed (macOS limitation, #437)

macOS 27 offers this kind of hiding only as part of its exam-lockdown
(assessment) mode, and turns on that mode's other restrictions too. Tuckaway
cannot opt out of them. While the arrow is collapsed:

- **Now Playing and Live Activities are hidden**, even if you keep the app that
  is playing to the right of the arrow.
- **Clicking the clock briefly reveals hidden icons.** Tuckaway lifts the
  restriction, presses the clock to open Notification Center, then restores
  hiding; the icons can remain visible for under a second.
- **Recording indicators:** macOS hides the menu-bar indicator that names the
  app using the microphone or camera (the orange or green capsule). The small
  colored dot in the top-right corner of the screen still shows. To keep the
  capsule too, Tuckaway stops hiding and shows the whole bar as soon as an
  app starts using the microphone or a camera, and resumes when that stops.
  macOS's always-on CoreSpeech listener is ignored because it does not show a
  recording indicator. The arrow keeps its collapsed look in the meantime.
- **Screen recording: not covered.** macOS offers no public way to tell that
  another app is recording the screen, so Tuckaway keeps hiding. The purple
  dot in the screen corner still shows.

Expanding the arrow ends all of this immediately.

## Settings window

Open it with **Settings…** (⌘,) from the arrow's menu. It has three tabs.

### General

| Section | Setting | What it does |
|---|---|---|
| Hiding | Auto-collapse | Re-hide automatically after a delay. Also a checkmark in the arrow's menu. |
| Hiding | Collapse after | The delay: 5, 10, 15 or 30 seconds, or 1 minute. Shown only while auto-collapse is on. |
| Hiding | Collapse on app switch | Hide again as soon as another app becomes active. |
| Hiding | Collapse when the Mac locks or sleeps | Off by default. An expanded bar collapses when the screen locks or the displays sleep. |
| Hiding | Collapse when you click into a window | Hides the icons again once you click into an ordinary window, including one of the app that was already in front. Clicks inside a menu bar app's popover or menu, and in Tuckaway's own windows, don't count. On macOS 13–26 it needs Accessibility. |
| Revealing | Scroll on empty menu bar to show or hide icons | Scroll up on empty menu bar space to show the hidden icons, down to hide them. Scrolling over an icon is left to its app. With the separate bar on, scrolling up opens that bar. On macOS 13–26 it needs Accessibility. |
| Revealing | Hover to expand | Expand after hovering over the menu bar for about half a second. With the separate bar on, this opens that bar instead. |
| Revealing | Show hidden icons briefly when they change | macOS 27 only, off by default. While collapsed, a hidden icon whose width or text changes (a timer, a count, a status in its tooltip) shows for 8 seconds. A change to the picture alone isn't noticed. Icons in Always Hidden never show. |
| Revealing | Show an app's hidden icon for a moment after it updates | macOS 27 only, off by default. Tuckaway notes each app's version when it launches; when a hidden app launches with a different one, its icon shows for 30 seconds. Apps already running when Tuckaway starts are noted too. |
| Revealing | Show the icon of the app you're using | macOS 27 only, off by default. A hidden app's icon shows while that app is in front, and hides again when you switch away. Each switch can shift the menu bar a little. |
| Revealing | Click empty menu bar to show or hide icons | Click an empty part of the menu bar to hide or show icons. On macOS 13–26 it needs Accessibility. |
| Revealing | Expand with an external display | Show everything while an external display is connected. |
| Shortcuts | Show or hide icons | A system-wide expand/collapse hotkey. Click to record, Esc to cancel, ⓧ to clear. F-keys work on their own. |
| Shortcuts | Presentation Mode | macOS 27 only. A second hotkey that turns presentation mode on and off. |
| Shortcuts | Find Hidden Icon | macOS 27 only. A hotkey that opens Find Hidden Icon. |
| Appearance | Expand icon | Standard arrow, transparent arrow, or an ellipsis. |
| Appearance | Show hidden items in separate bar | Shows hidden icons in a floating row below the menu bar. Needs Screen Recording, plus Accessibility to forward clicks. On macOS 27 the hidden icons show in the real menu bar for a moment while they're captured (Tuckaway covers that spot with a still image), and clicking one shows it until its menu closes. Point at an icon for its app's name; right-click it for **Keep Visible** (macOS 27) or **Manage Menu Bar Items…**. With Hover to expand on, hovering opens this bar instead, and it closes shortly after the pointer leaves. |
| Appearance | Expand across full menu bar | Activates the app's full menu bar while expanded, without a Dock icon (helps on crowded menu bars). |
| Appearance | Show how many icons are hidden | macOS 27 only, off by default. While collapsed, the arrow shows the number of hidden icons next to it. |
| Appearance | Spacers, Spacer width | Up to five blank items, **Narrow**, **Medium** or **Wide**, to ⌘-drag between icons and group them. macOS remembers where each one goes. Left of the arrow they hide along with the icons there (on macOS 27 they shrink to nothing while collapsed, since Tuckaway can't hide its own items). |
| Appearance | Menu bar icon spacing | **Default**, **Compact** or **Tight** space between all apps' menu bar icons (saves 8 or 12 points per icon; useful on notched Macs). It's a system-wide setting (`NSStatusItemSpacing` in the current host's global domain), so each app picks it up the next time it opens; log out and back in to apply it everywhere, or click **Restart Menu Bar Apps…**: after asking, it quits the apps whose icons Tuckaway can read (not Tuckaway or macOS's own extras) and reopens them in the background. An app that hasn't quit within 10 seconds, say because it asks to save, is named, and opened again if it quits within the next two minutes. An app that can't be reopened is named too. It needs Accessibility. **Custom** shows when you've set another value in Terminal. Not in the App Store build. |
| Extra Sections | Always-hidden section | A second zone whose icons stay hidden even when expanded. Option-click the arrow to reveal it. |
| Extra Sections | Icons behind the notch | Notched Macs only. Adds **Show Notch Items** to the arrow's menu, listing icons the notch covers. |
| Startup | Launch at login | A login item (macOS 13+ `SMAppService`), revocable in System Settings › General › Login Items. |
| Startup | Open settings on launch | Show this window every time Tuckaway starts, including at login and after updates. Off by default; the window always opens on the very first launch. |
| Updates | Check for updates automatically | Direct-download build only. See [Updates](#updates). |

**Settings file**, at the end of General: **Export…** saves Tuckaway's options,
shortcuts and kept-visible apps to a `.plist`; **Import…** loads one (from this or
another Mac), asks first, and relaunches Tuckaway to apply it. That replaces all of
them, so export your current ones first if you may want them back. The file holds your
profiles too, with the coordinates of any place they're used at, so mind who you
share it with. Icon positions belong to macOS and aren't included, nor is this
Mac's update and launch bookkeeping.

Under the menu bar picture at the top of General, **Check Your Setup** runs the
checks that explain a bar that hides nothing, or another feature that doesn't work. On macOS 27: the App Store version
(which can't hide there), a missing Device Control and Data Access grant, Screen
Recording off while the separate hidden-items bar is on, every icon on the
visible side, a menu bar Tuckaway couldn't read, and icons it hasn't read since the
bar last changed, so it can't tell. On macOS 13–26, where hiding needs no permission: the arrow off
screen, and missing permissions for the separate bar, or for clicking or scrolling
the menu bar and clicking into a window. On every version: Launch at login being on
while Tuckaway is turned off in macOS's Login Items. Each finding says what to do, and where Tuckaway can do it itself
(**Get Direct Download**, **Open Settings…**, **Repair**, **Menu Bar Items…**)
there is a button for it.

If **Device Control and Data Access** is missing on macOS 27, a banner at the top of General
explains why nothing hides and links to System Settings.

### Menu Bar Items

Two lists, **Hidden** and **Visible**, of the other apps' menu-bar icons. With
the always-hidden section on, a third list, **Always Hidden**, comes first.
While this tab is open, Tuckaway shows that section and doesn't auto-collapse,
so every icon can be moved; both go back to normal when you close it.

- **Drag within a list** to reorder icons.
- **Drag between lists** to change whether an icon is hidden. Tuckaway performs
  the ⌘-drag in the real menu bar for you. On macOS 27, dragging into **Visible** keeps that app
  visible by name instead, since the icon can't be dragged past the arrow there.
- **Right-click an icon** and pick a list to move it without dragging, or **Move
  Up** / **Move Down** to reorder it. On macOS 27 an app kept visible by name can
  only be reordered once you've used **Allow Moving Icons…**, and the others move
  past it. This also
  works from the keyboard and with VoiceOver.
- Use the refresh button after you change the menu bar yourself, or when a message
  says an app didn't answer: its icons are missing from the lists until it does.
  The same goes for one that says the menu bar couldn't be read.
- Needs Accessibility permission (**Device Control and Data Access** on macOS 27).
  Without it, a **Grant Access** button shows instead of the lists. They appear
  when you come back to Tuckaway after allowing it.

### About

Version and build number, links to the source and issue tracker, and **Check for
Updates…** (direct-download build).

> **Always-hidden section, current behavior:** items in the always-hidden zone
> are reliably pushed off-screen only when "hide separators" is also on
> (option-click the arrow). With the separators visible, always-hidden items can
> still appear after expanding. This coupling is a known limitation being
> reworked alongside the menu-bar redesign; for now, option-click to hide the
> separators if always-hidden items keep showing. Avoid placing critical icons in
> the always-hidden zone until the rework lands, since a stuck off-screen item has
> to be recovered by ⌘-dragging it back (macOS persists its position per app).

## Updates

The direct-download build updates itself from
[GitHub releases](https://github.com/Bruno-Alumn/Tuckaway/releases).

- **Automatic checks:** about 10 seconds after launch, at most once a day.
  Turn them off with **Check for updates automatically** in Settings › General.
  A check that fails is tried again about an hour later, without a message;
  Settings › General › Updates shows the last successful check and what went
  wrong since.
- **Manual checks:** **Check for Updates…** in the arrow's menu or About, or
  **Check Now** in Settings › General › Updates.
- **When a newer version exists**, you can choose:
  - **Install and Relaunch:** downloads `Tuckaway.dmg`, checks the bundle ID,
    the version and the code signature, replaces the app in place and reopens
    it. A window shows how far it is; **Cancel** works until the app is
    replaced. If anything fails, the old copy stays.
  - **Later:** asks again on the next check.
  - **Skip This Version:** no more automatic prompts for that version. A manual
    check still offers it.
- If Tuckaway is running from a read-only location (for example straight from
  the disk image), the button becomes **Download** and opens the release page.
- Updates only install if they're signed with the same certificate as the
  copy you're running, so a tampered download is refused.
- Releases are all signed with that one certificate, so macOS keeps
  Tuckaway's permissions (and firewalls such as LuLu keep their rules) across
  updates. Updating from 1.1.0 or earlier is the exception: those releases
  weren't signed this way, so macOS asks once more.
- **What's New:** the first launch after an update shows the notes for the
  releases since the version you last ran (up to five, newest first), once.
  Each release lists its first ten fixes; **All Release Notes** opens the rest
  on GitHub.
  Nothing appears on a fresh install. The notes are part of the app, so the
  App Store build shows them too.

The App Store build has no network access and no updater.

## Behaviors you get for free

- **It won't collapse mid-use**: while your pointer is anywhere in the menu bar,
  the auto-collapse countdown defers and restarts; it resumes when you leave.
- **Self-repair**: if the arrow or separator was ⌘-dragged off the bar (which
  used to make the app unreachable forever), they come back on next launch. If
  it happens again straight away, a small panel under the menu bar offers
  **Repair Menu Bar**, **Settings…** and **Quit Tuckaway**, so the app is never
  running with no way back to it. **Later** closes it until Tuckaway is next
  opened.
- **Display changes**: plugging in or removing monitors re-sizes the hidden zone
  for the widest attached screen automatically (macOS 26 and earlier). On macOS
  27, Tuckaway re-reads the layout and hides again about two seconds later.
- **One copy at a time**: opening Tuckaway again brings the running copy
  forward instead of starting a second one.

## Hidden settings (Terminal)

All via `defaults`; quit and relaunch the app after changing them.

```sh
# auto-collapse delay in seconds (the UI offers a fixed list; any value works)
defaults write com.brunoalumn.tuckaway numberOfSecondForAutoHide -float 5

# force the app language regardless of system order (issue #287)
defaults write com.brunoalumn.tuckaway AppleLanguages '(en)'
```

To undo any of them: `defaults delete com.brunoalumn.tuckaway <key>`.

## Troubleshooting

| Symptom | Fix |
|---|---|
| Icons I want visible got hidden after an update | On macOS 27 direct builds, ⌘-drag them to the arrow's right; on earlier builds, drag them right of the separator |
| Login item missing after denying it once | System Settings > General > Login Items: re-enable Tuckaway, then toggle the pref off/on |
| A ghost "LauncherApplication" login item from old versions | Launch the current version; it tries to deauthorize the legacy item and retries on later launches if that fails. If the row remains, remove it in System Settings › General › Login Items |
| The clock loses its date while icons are hidden (macOS 13–26, #207) | macOS shows the date "When Space Allows", and the collapsed separator makes the menu bar look full. In System Settings › Control Center › Clock Options, set **Show Date** to **Always**. Settings › General says so, with a button, when the clock is set that way. macOS 27 keeps the date. |
| App language stuck | See the `AppleLanguages` command above, or System Settings > General > Language & Region > Applications |
| Nothing hides on macOS 27 | Use the [direct-download build](https://github.com/Bruno-Alumn/Tuckaway/releases/latest) and grant **Device Control and Data Access**. The App Store build can't hide on macOS 27 and says so once. |
| Hiding stopped after an update | Expected once, when updating from 1.1.0 or earlier. In System Settings › Privacy & Security › Accessibility (Device Control and Data Access on macOS 27), remove Tuckaway with the − button, then open Tuckaway and allow it again |
| "Check for Updates" says it couldn't check | Check your internet connection, and that a firewall such as LuLu or Little Snitch allows Tuckaway to connect to `api.github.com`. GitHub's API also limits anonymous requests per hour, so try again later. |
| Tuckaway quit after **Install and Relaunch** and didn't come back | Open it from Applications; the update is already installed. Versions up to 1.6.0 tried to reopen only once; from 1.6.1 on it keeps trying. |
| A fast ⌘-drag springs back to where it started, or the bar stalls for a moment | macOS 27 behaviour; it happens with Tuckaway quit too. Drag steadily: press, pause briefly, then move. Or drag the icon in Settings › Menu Bar Items, and Tuckaway does the drag for you |
| A new or just-updated app's icon shows up already hidden | Expected, see "Why new icons start hidden" below; ⌘-drag it to the right of the separator once, or move it in Settings › Menu Bar Items. On macOS 27 Tuckaway asks about new apps instead |

### Why new icons start hidden

Tuckaway hides icons by widening its separator so everything to the *left* of
it slides off-screen. macOS always inserts a brand-new menu-bar icon at the
far-left slot, which is inside that hidden zone, so a freshly launched or updated
app can appear "swallowed". This is macOS positioning behavior, not Tuckaway
moving your icon: there is no way for one app to reposition another app's menu-bar
icon. The one-time fix is to ⌘-drag the icon to the right of the separator, or
drag it to **Visible** in Settings › Menu Bar Items; macOS remembers that
placement per app. On macOS 27 (direct download) Tuckaway notices new apps and
asks whether to keep them visible, so their icons don't vanish unseen.

## Requirements

macOS 13 Ventura or later, on Apple Silicon or Intel. For macOS 10.13–12, use
the original Hidden Bar
[v1.10](https://github.com/dwarvesf/hidden/releases/tag/v1.10), the last release
on the old autostart mechanism.
