# Changelog

## Unreleased

- Avoid briefly flashing hidden icons on macOS 27 when non-app helpers, duplicate copies of Tuckaway, or already-classified apps launch, and stop app launches from closing the separate hidden-items bar on macOS 13–26.
- Keep Always Hidden icons in their section after a microphone or camera call ends on macOS 27, and resolve Always Hidden when its separator and the arrow sit on different displays.
- Keep Settings in front when "Use full status bar when expanded" collapses the bar while Settings or a sheet is open.

### Changed
- **Profiles in Settings**: while Tuckaway finds your location for **Use at This Place…**, which can take half a minute, the profile says so. The app a profile follows is no longer named twice while it's open, and the message about a shortcut that's taken sits under the name instead of pushing the buttons out of line.
- **Export and import** of settings moved from About to the end of Settings › General. Import now says to export your current settings first if you may want them back.
- **"Toggle by clicking empty menu bar"** in Settings is now called "Click empty menu bar to show or hide icons", like the switch for scrolling.
- **Menu Bar Items** without access to your icons shows only what's missing and **Grant Access**, instead of empty lists with "Drop items here" and a second permission button. Once you allow it and come back, the icons appear without a refresh. The buttons stay at the right edge, and pointing at a row that's cut off shows its full name.
- **Settings**: the shortcut that shows or hides icons is now called that instead of just "Shortcut", and the explanation of "Expand across full menu bar" sits with its switch. The picture at the top says "Visible", as Menu Bar Items does, instead of "Shown".
- **Settings**: the shortcuts have a section of their own, and explanations sit with the switch they're about. "Icons behind the notch" now says what it adds.

### Fixed
- **Clicking the empty menu bar** no longer ends Presentation Mode, or hides the icons while Menu Bar Items is open.
- **Hidden apps that quit** no longer count next to the arrow or turn up in Find Hidden Icon (macOS 27).
- **The menu bar opened in place of the separate bar**, or of a hidden icon you picked, when macOS 27 doesn't let those show, hides by itself again with Auto-collapse on.
- **The question about a new app** is asked again when the app is back, if it quit before you answered (macOS 27).
- **⌘1, ⌘2 and ⌘3** in Settings work on French keyboards too.
- **VoiceOver** says "1 icon", not "1 icons", when the arrow hides just one.
- **Multi-display, lock-screen, and Presentation Mode reliability**: external displays dropping and reconnecting during sleep no longer expand the bar on the Lock Screen; separator order, spacers, and the separate hidden-items bar now project cleanly across multiple displays; layout changes during Presentation Mode no longer flip the arrow or prevent re-collapsing afterward; Accessibility permission grants now upgrade click monitors live on macOS 13–26 and App Store builds; clock-change profile checks dispatch to the main thread; re-selecting the active display profile no longer overrides newer triggers; and Activity Reveal bounds child Accessibility calls with timeouts.
- **Right-to-left notch overflow, VoiceOver, and Settings keyboard craft**: Show Notch Items now computes notch bounds and item ordering accurately in RTL locales, restores legible Light-Mode selection contrast on hidden items, and pops up cleanly without leaving a menu attached to the status item; Hidden Icon Search keeps arrow-key navigation synced with Tab-focused rows; the arrow keeps its VoiceOver label with hidden counts and Presentation Mode, uses leading icon placement in RTL, hides collapsed spacers from VoiceOver, and adds separator tooltips; Settings supports `⌘1`/`⌘2`/`⌘3` tab switching and `⌘W`/`⌘⇧W` with Caps Lock on; About improves VoiceOver and Dynamic Type wrapping; and bringing minimized windows to front deminiaturizes and activates cleanly.
- **Auto-collapse, clock clicks, and arrow rescue**: auto-collapse no longer races the settle delay after wake, display changes, or app launches; visible-app changes during a Notification Center clock click wait and apply after the press completes; arrow rescue now respects the menu-bar band and notch area without clamping positions negative; and legacy drag-to-arrange collapse respects Menu Bar Items and external-display holds.
- **Menu Bar Items, Hidden Icon Search, and Settings polish**: dragging onto `"Drop items here"` no longer blocks drops; Menu Bar Items adds `⌘R`, `⌥↑`/`⌥↓`, `Return`/`Space`, and cleaner VoiceOver section counts; Hidden Icon Search supports keyboard navigation from focused rows, clears properly via `✕`, adapts its selection highlight to appearance changes, and leaves app icons unmutated; the schedule editor disables time pickers when unchecked; and VoiceOver skips decorative Settings icons and preview captions.
- **Holding ⌘ to drag menu bar icons** now works when Always Hidden and "Hide separators" are both on (macOS 27), and releasing a ⌘-drag over Tuckaway's own icon no longer leaves the bar stuck open.
- **Locking or sleeping while docked** with both "Collapse when locked" and "Expand with an external display" on now restores the expanded bar on wake while the external display is still connected.
- **Notices under the arrow** (new app prompt and lost-arrow notice) now accept Return, Esc, and Tab for keyboard and VoiceOver users, show a subtle border in Dark Mode, and Settings recalculates its Tab key-view loop cleanly.
- **Quitting Tuckaway during Restart Menu Bar Apps…**, also for an update or an import, left the apps it had just quit closed. It now opens them again first, which takes 10 seconds at most. Quit a second time to skip that.
- **Delete Profile** in the arrow's menu asks first, as in Settings. One wrong click deleted a profile with its schedule, place and shortcut. In both places, Return now cancels.
- **Import** of settings: Return cancels the question before your settings are replaced. A second Return after choosing the file replaced them all.
- **The separate bar before macOS 27** can be taken back while it opens. Clicking the arrow just then opened the menu bar instead. Opening Menu Bar Items, connecting a display or switching apps could end with the wrong bar open or the icons hidden again.
- **A menu bar you hid while Menu Bar Items is open** is hidden again when you close it, also after holding ⌘ over the menu bar, or when an external display had kept it open. With Auto-collapse off, it stayed open.
- **Hiding a menu bar that an external display keeps open** ("Expand with an external display") now also works if an app opens, the Mac wakes or the resolution changes just then, or if it fails in a full-screen Space and you leave it. The bar stayed open.
- **Holding ⌘ over the menu bar while it's hiding** keeps the icons there, so you can drag them (macOS 27). They hid under the pointer. Turning on "Expand with an external display" just then also opens the bar.
- **Hiding the bar right after Tuckaway starts** works the first time with "Expand with an external display" on. If something had stopped the hide at launch, such as a display connecting, the bar opened again at once.
- **Unplugging an external display** hides the bar again with "Expand with an external display" on, also if the display connected while you held ⌘ over a hidden menu bar. The bar stayed open.
- **An icon opened from the separate bar or Find Hidden Icon** stays while its menu is open, also when a call ends meanwhile and the menu bar can't be read (macOS 27). It hid 2 seconds later.
- **Picking an icon whose app doesn't answer**, from **Find Hidden Icon** or the separate bar, no longer clicks another app's icon if the menu bar shifted meanwhile (macOS 27). Tuckaway beeps instead.
- **Naming a profile** with a name that's taken, or none, asks again and keeps what you typed. It closed, and nothing was saved.
- **Control-click an icon in the separate bar** to get its menu, as with a right-click. It opened the icon.
- **VoiceOver's press on the arrow** shows or hides the icons also right after a click in Settings. It could hide the separators instead.
- **Show Notch Items** names an icon after its app when the icon's own title is blank. It showed an empty line.
- **The Find Hidden Icon shortcut** beeps in presentation mode, where it did nothing.
- **Check Your Setup** waits for the menu bar to settle after **Repair** (macOS 13–26). It said everything looked right before it could tell.
- **A separator dragged past the arrow** (macOS 13–26) stops Tuckaway from hiding anything. Clicking the arrow then did nothing; now it beeps, and **Check Your Setup** says why and can repair it. **Hide separators** also beeps when the always-hidden separator is in the wrong place.
- **Hiding waits less** for an app that stops answering while its icons are read (macOS 27). Menu Bar Items keeps every icon such an app named before it stopped.
- **Calls stay visible after macOS's sound service restarts** (macOS 27), as it does when it crashes or you install an audio driver. Tuckaway stopped noticing the microphone then, and hid the recording indicator with your icons until you reopened it.
- **Schedule… for a profile** now saves the times you pick. "Switch automatically" started off, so Save closed the question and set nothing.
- **Presentation Mode** beeps when it can't start because Menu Bar Items is open, which may be behind other windows. It did nothing at all (macOS 27).
- **Restart Menu Bar Apps…** asks for Accessibility when it needs it, instead of saying that no apps have icons (before macOS 27).
- **Show Notch Items** without Accessibility opens System Settings each time. It could do nothing once you had closed macOS's question.
- **VoiceOver** says whether the icons are shown or hidden when you press that shortcut.
- **A shortcut recorded with Fn** no longer shows "Fn", as it also works without it.
- **Clicking the clock, or opening Show Notch Items**, could freeze Tuckaway for longer than meant when macOS or an app stopped answering halfway (macOS 27 for the clock).
- **Picking an icon that's gone**, from **Find Hidden Icon** or the separate bar, clicked whatever was in its place when no other hidden icon was left, or behind a full-screen app (macOS 27). Tuckaway now beeps instead.
- **"Collapse on app switch" and "Collapse when you click into a window"** also close the separate bar.
- **Separate bar before macOS 27**: when it couldn't be shown, the hidden icons appeared in the menu bar instead and stayed. They hide after the usual delay now. ⌘-dragging a second icon right after the first no longer hides the bar under it. Spacers among the hidden icons no longer take up empty places in the separate bar.
- **The bar hides on time again while a message from Tuckaway is open**, such as one about an update. It stayed open until you answered. With **Expand across full menu bar** it still waits, as hiding would take the message away.
- **"Expand with an external display"** also keeps a bar open that was open already when you connected the display. It hid after the usual delay.
- **A show/hide shortcut with ⌘**, pressed with the pointer in the menu bar, showed the icons and hid them again at once (macOS 27).
- **Find Hidden Icon** closes when presentation mode starts or the separate bar opens. Picking an icon while that bar was still opening left an old picture over the menu bar.
- **Updating a copy that another account installed** offers the download right away, instead of failing after downloading it all.
- **An app kept visible can be hidden again in Menu Bar Items** after **Allow Moving Icons…** (macOS 27): its icon moved, but the app stayed visible and its row jumped back. An icon dropped next to one you had just moved into Visible could also land on its wrong side.
- **Moving an icon into Visible next to one of macOS's own**, such as Wi-Fi, works after **Allow Moving Icons…** (macOS 27); it always failed. An app with several icons no longer has them dragged about once they're in place, icons of programs that aren't apps can be moved, and dropping an icon next to an app that also has one in Always Hidden no longer puts it there.
- **A profile used at a place never switched after importing settings on another Mac**, as macOS hadn't asked for Location access. **Check Your Setup** now says so and asks. Finding your location for a second place no longer fails on a Mac that hasn't moved.
- **Check Your Setup** said everything looks right when it hadn't read your icons since they last changed (macOS 27). It now says so, and what to do. It also says when the menu bar couldn't be read, and no longer says nothing hides when your hidden icons are all in Always Hidden.
- **Renaming a profile** while Tuckaway finds your location for it no longer loses the place.
- **Importing a file without a single usable setting** put everything back to its default. It's now refused. An arrow style or spacer width Tuckaway doesn't have is left out.
- **A profile's schedule or app**, saved just after that profile was deleted from the arrow's menu, was lost without a word. Tuckaway now beeps, as it does for a place.
- **VoiceOver** no longer stops at pictures that only repeat the text next to them, in Menu Bar Items and Tuckaway's small windows, and says what **Export…**, **Import…** and the menu next to each profile are for.
- **Menu Bar Items left out an app that was busy** for a moment. It now gets a second, longer try, and an app that still doesn't answer is named. Cancelling **Allow Moving Icons…** no longer counts as choosing the wrong folder.
- **An icon you had just moved in Menu Bar Items could jump back** for a moment, and an app you had just made visible could stay listed under Hidden. The message about a move that failed could also disappear at once, or give way to one that no icons were found. It said the lists show where the icon ended up even when they didn't; it now says when they may be wrong. Behind a full-screen app the lists no longer go empty.
- **Moving an icon past an app that hangs** could freeze the pointer for up to a minute. It now gives up after about two seconds.
- **Restart Menu Bar Apps…** could leave an app closed: one that asked to save and quit after 10 seconds wasn't opened again, and one that failed to open wasn't mentioned. An app you quit while the question was open no longer comes back.

## v2.1.0 (2026-12-31)

### Fixed
- **Two arrows after logging in**: two copies of Tuckaway that opened at the same moment could both stay, each with its own arrow. Now only one can run, whichever folder they're in. A development build no longer adds itself to Login Items, which is how a second copy came to open.
- **The bar no longer stays open when an app starts just as it hides** (macOS 27): an app opening, a wake or a display change while Tuckaway was working out what to hide cancelled that for good, most often right after logging in. It now hides again once things settle. A collapse that fails for a moment is retried too (up to three times, with Auto-collapse on), and the arrow always matches what the bar shows.
- **Turning off the Always Hidden section shows its icons again** (macOS 27): with separators hidden, they stayed hidden even in the open bar until Tuckaway was relaunched.
- **A busy app's icon no longer pops up for no reason** (macOS 27): with "Show hidden icons briefly when they change" on, an app that was slow to answer once counted as changed.
- **The question about a new app goes away when that app quits** (macOS 27), also for apps that live only in the menu bar.
- **Locking the Mac closes the separate hidden-items bar**, not just the open menu bar, with "collapse when locked" on.
- **Automatically hidden menu bars on notched Macs**: Tuckaway took the menu bar for a shorter one, which could cut off icons in the separate bar, and opened its panels over the menu bar instead of below it.
- **Menu Bar Items with several displays**: an icon on another display than the arrow could be listed in the wrong section. So could every icon in right-to-left languages.
- **A display connected right after the Mac wakes** keeps the bar open again with "expand when an external display is connected" on.
- **Notch overflow when the notched display isn't the main one**: the edge of the notch is now worked out from that display's own position.
- **Always Hidden icons no longer come out of an open bar** (macOS 27): with separators hidden, an app opening or a wake showed them until the bar was next hidden.
- **Ending presentation mode puts the bar back as it was** (macOS 27): if an app had opened or the Mac had slept meanwhile, every icon showed. Opening Menu Bar Items now ends presentation mode, so icons can be moved.
- **Starting Tuckaway behind a full-screen app** (macOS 27): the icons couldn't be hidden then, and stayed visible after leaving full screen. Entering or leaving full screen also no longer counts as every icon changing for "Show hidden icons briefly when they change".
- **A resolution change no longer reopens the bar** with "expand when an external display is connected" on; only connecting a display does.
- **Overlapping profile triggers**: a profile whose display was unplugged, or whose schedule ended, could come back when another trigger ended. A profile you pick while docked now also stays if the display's own profile was already in use.
- **The Always Hidden separator no longer widens where hiding doesn't work** (App Store version on macOS 27): with separators hidden, it could push other icons around without hiding any.
- **An app that opens while the bar is hidden is no longer missed** (macOS 27): with Always Hidden and hidden separators on, its icon could be hidden without the new-app question. Always Hidden icons now show for about two seconds after an app opens, like the other hidden icons.
- **A hide that fails after a wake or display change is tried again with Auto-collapse off** too, up to three times.
- **"Show hidden icons briefly when they change" notices a single hidden icon that goes away and comes back**, and Tuckaway no longer checks for changes while the bar is open.
- **"Show an app's hidden icon for a moment after it updates"** works again: the app opening ended it before it could be seen.
- **The separate bar opened by hovering closes when the pointer leaves**: if it took longer than a moment to open, it stayed.
- **Leaving Menu Bar Items and coming right back** no longer lets the bar hide while you arrange icons.
- **Save Current Layout and Use Current Layout** could do nothing if an app opened at that moment (macOS 27). Now a message says when nothing was saved.
- **Right-to-left languages**: dropping an icon into an empty list in Menu Bar Items put it on the wrong side, the transparent arrow disappeared from the open bar instead of the hidden one, and the Arabic instructions named the wrong side of the arrow.
- **Missing translations**: "Collapse when you click into a window", "Scroll on empty menu bar to show or hide icons" and the Location prompt are translated in every language.
- **Long names under the separate bar** stay on the screen.
- **A damaged settings file** loses only its bad entries on import, not every profile or schedule.
- **Importing settings** no longer keeps a scheduled, app or place profile from switching, and exporting saves the profile you picked. A nonsense auto-collapse delay in a file is ignored.
- **Recording a shortcut Tuckaway already uses** is refused with a message instead of doing what the shortcut does.
- **Ending presentation mode keeps Always Hidden icons hidden** (macOS 27): with separators hidden, an app opening or a wake during presentation mode made them come out for good when it ended. They now hide again once things settle.
- **Always Hidden icons don't vanish under the pointer** (macOS 27): after an app opens or the Mac wakes, Tuckaway waits until the pointer has left the menu bar before hiding them again.
- **Auto-collapse no longer closes a bar held open for an external display** when the display was connected while icons were hidden.
- **An app that opens and comes to the front** no longer makes the bar hide before its icon is there, with "Collapse when another app becomes active" on.
- **An updated app still shows for a moment after presentation mode**, and opening Menu Bar Items just as presentation mode starts no longer leaves the icons hidden.
- **⌘V, ⌘C, ⌘X, ⌘A and ⌘Z work in Tuckaway's text fields** (profile and place names, the search). ⌘, opens Settings and ⌘W closes What's New.
- **Find Hidden Icon** reaches every match with the arrow keys, not just the first eight, and Esc also closes it after pressing Tab.
- **Shortcuts with arrow, Home, End, Page Up, Page Down, Tab or Forward Delete keys** show the key's symbol instead of a blank or "Fn".
- **Profiles**: saving under a name already in use no longer replaces that profile; a schedule that starts and ends at the same time is refused instead of never running; deleting the profile in use switches right away to another one that an open app triggers, and deleting any other keeps the one you picked; recording a shortcut for a profile that was deleted meanwhile no longer saves it; and the schedule's times are right on the day the clocks go forward.
- **Menu Bar Items names Control Center's icons** in every language, not just English and Chinese.
- **Translations**: Tuckaway uses the name macOS 27 gives its privacy setting, each language uses one word for "icon" and "menu bar" where several were mixed (Ukrainian, Arabic, Traditional Chinese), spacers and separators have different names in Arabic and Ukrainian, and a few wrong or cut-off texts are corrected.
- **A profile's schedule starts again the next day** even if the Mac slept from inside one day's window to inside the next, after you had picked another profile.
- **The profile you picked stays** when you delete the profile a place or schedule wanted, or change its schedule or app, or remove one of its triggers, or rename a profile. Deleting the profile you picked lets the triggers switch again, and none of these edits puts an older trigger's profile over a newer one's.
- **"Use at This Place…" no longer saves an old or very rough location.** With no better one it says the location wasn't found.
- **The separate bar closes when an app opens, the Mac wakes or the displays change**: a click in it could go to the wrong icon or nowhere. It also stays open while the pointer is in it.
- **Clicking an icon in the separate bar on macOS 13–26 without Accessibility access** did nothing. It now opens the menu bar and asks for access, and Check Your Setup names what's missing.
- **Find Hidden Icon clicks the right icon in an open bar** (macOS 27) after icons have moved or another app quit.
- **An app that never answered, or keeps an empty menu bar item,** is no longer counted or offered as a hidden icon with a profile on (macOS 27). Clicking it did nothing useful.
- **One busy hidden app no longer sends a click on another hidden icon to its neighbour** (macOS 27). It kept every icon's old position until it answered; now only its own icon can be missing from the list meanwhile. Switching profiles during such a wait no longer brings back the old profile's list. A pick that can't be found any more beeps instead of doing nothing.
- **Icons hide again when a hidden app opens an ordinary window** (macOS 27), such as its settings, from the separate bar or Find Hidden Icon. They stayed out for as long as that window was open. Menus and popovers still keep the icon in the bar.
- **A lost arrow** (macOS 13–26): the repair is no longer undone by macOS forgetting the repaired place, and if it can't be repaired, the bar stays open instead of opening and closing over and over.
- **A removed spacer comes back where it was** when you add it again.
- **Export and Import Settings** in the App Store version couldn't open or save a file.
- **Settings files**: exporting over an old file no longer leaves half a file if it fails; a setting with a value of the wrong kind keeps its default instead of switching off; of two equal shortcuts in a file only the first is used; and a file that can't be opened, or a login item that can't be changed, says so.
- **The new-app question follows the arrow** when a display is unplugged or changes size, and the lost-arrow notice closes, as the arrow may be back. They could stay off the screen.
- **Changing the brightness, HDR or the Dock no longer opens a hidden bar** or closes the separate one. Only a real change of displays does.
- **The top of a second display no longer counts as the menu bar** with "Displays have separate Spaces" off, where it has none.
- **Clicking or scrolling the menu bar, and collapsing when you click into a window**, on macOS 13–26: these need Accessibility, which nothing said. Turning one on now asks for it, and Check Your Setup names it.
- **Holding ⌘ over the bar opens it for dragging** with Caps Lock on too, and a recorded shortcut no longer shows ⇪, which it ignores.
- **Shortcuts for features this macOS doesn't have** no longer keep their keys from being recorded.
- **Tuckaway asks for Device Control and Data Access by that name everywhere on macOS 27.** Settings, Menu Bar Items and the notch menu still said Accessibility.
- **Smaller fixes**: apps kept visible in imported settings aren't asked about again; Start at Login can be turned off when macOS doesn't know Tuckaway; a custom auto-collapse delay shows as the nearest choice; and VoiceOver names the shortcut each button is for.
- **A shortcut's label follows the keyboard layout** when you switch to another one. It kept the letter from the layout it was recorded with.
- **A schedule for the whole day**: midnight to midnight now means all day, so one from a settings file can be saved again in the editor. Other equal times are refused with a message.
- **An open update message no longer holds up the rest of Tuckaway**: until it was closed, the bar didn't hide or show by itself. The same goes for the other messages that appear by themselves.
- **Release notes in the update message** keep the part of a long list that fits, instead of only its heading.
- **The separate bar with only a few icons** centers them.
- **Show Notch Items** no longer lists icons Tuckaway is hiding as visible (macOS 27), and picking an icon of an app that doesn't answer no longer freezes Tuckaway.
- **Updating with two people logged in**: another user's running copy could be taken for the relaunched one.
- **VoiceOver and Voice Control on the arrow** only show or hide the icons. A press could turn "Hide separators" on or off instead, because VoiceOver's own keys include Option.
- **Unplugging the external display** that kept the bar open no longer hides it before macOS has moved the menu bar, or while Menu Bar Items is open; it hides afterwards. The same goes for granting Accessibility access with Menu Bar Items open.
- **Closing Menu Bar Items hides the bar again** if it was hidden before, with Auto-collapse off too.
- **After a call** (macOS 27): if the menu bar couldn't be read just then, for example because a display changed, every icon could stay out while Tuckaway thought they were hidden. It now tries again. A recording of a moment could also leave them out.
- **A lost arrow that was repaired** (macOS 13–26) is repaired again the next time, however often that happens.
- **Move Up and Move Down on macOS 13–26** no longer skip visible icons left of the arrow.
- **An app that hangs no longer freezes Tuckaway** when you click or scroll the menu bar, or click into that app's window, with those options on.
- **"Install and Relaunch" could do nothing** if you had chosen Check for Updates again while the message was open.
- **Find Hidden Icon** finds names typed in full-width letters, as Japanese and Chinese input methods can.
- **Hiding the bar behind a full-screen app** (macOS 27) could empty Find Hidden Icon, the hidden-icon count and the separate bar, or leave another profile's icons in them.
- **Save Current Layout and Use Current Layout** with separators hidden (macOS 27) could save where icons were before you moved them.
- **Saving a profile right after a call** (macOS 27) no longer leaves every icon out.
- **A new app that is slow to start** (macOS 27) is asked about once it answers. It was hidden without the question.
- **A new app with a profile and the Always Hidden section on** (macOS 27) shows while Tuckaway asks about it, and Keep Visible keeps it. It stayed hidden.
- **The notice about a lost arrow** goes away after a repair from Check Your Setup, or once the bar hides with the arrow still in it.
- **Check Your Setup**: Open Settings… for Screen Recording opens the settings. It did nothing after the first time.
- **Updating or importing settings** with Tuckaway in a folder or under a name with brackets or a plus sign no longer opens it ten times.
- **Check for Updates** while a message about updates is already open brings that message to the front.
- **Repair Menu Bar** (macOS 13–26) leaves a separator that can be seen and dragged.
- **Translations**: the separate bar, expanding and collapsing have one name each in German, French, Italian, Croatian, Japanese and Chinese, a keyboard shortcut has one in Ukrainian, and lists of a profile's apps use the language's own comma.
- **Turning the Always Hidden section off and on again** (macOS 13–26) puts its separator back where it was.
- **A kept app's icon in Always Hidden** (macOS 27) stays listed there while separators are hidden, and so does one of an app that hung for a while. They could be counted as hidden or visible ones.
- **Moving an icon into an empty list** in Menu Bar Items works with several displays, when the icons are read on another one than the arrow's.
- **Undoing an answer about a new app** changes the profile you gave it in, even after switching to another or renaming it.
- **Saving a layout while a hidden app hangs** (macOS 27) no longer adds that app to the profile.
- **"Use at This Place…"** beeps if the profile was renamed or deleted while the location was being found. Nothing said so.
- **Menu Bar Items from the keyboard**: the selection follows an icon you move, also into another list, and an old "Couldn't place…" message goes away with the next move.
- **Recording a shortcut** beeps at keys that can't be used.

### Added
- **Move icons without dragging**: right-click an icon in Menu Bar Items and pick a list, or Move Up and Move Down to reorder it. It works from the keyboard and as VoiceOver actions too.
- **VoiceOver**: the arrow offers Settings, Menu Bar Items, Quit and, on macOS 27, Find Hidden Icon as actions; Find Hidden Icon says which icon is selected; the question about a new app and the notice about a lost arrow are read out. Text fields in profile dialogs have names, and icons in the separate bar offer their right-click menu as actions. The separators have names, and opening the separate bar, Check Your Setup's results, Menu Bar Items' moves and messages, and a newly recorded shortcut are read out.
- **Show Menu** as a VoiceOver action on the arrow, for what has no action of its own, such as saving a profile. The shortcuts for presentation mode and profiles say what they switched to.
- **Check Your Setup** says when Launch at login is on but Tuckaway is turned off in macOS's Login Items. It also checks again when you come back from System Settings.

### Changed
- **The App Store version** no longer contains the updater or any private macOS interface, not even unused.
- **Less work while idle** (macOS 27): Tuckaway watches the pointer for ⌘-dragging only while ⌘ is held, not on every move, and lets macOS combine the update check with other work.

## v2.0.2 (2026-11-17)

### Fixed
- **Microphone and camera listeners are removed again** (macOS 27): Tuckaway's removals never matched what it had registered, so a listener could stay behind each time an app's audio session ended. It now uses registrations that can be removed.
- **An app updated while Tuckaway runs is noticed** (macOS 27): with "Reveal updated apps" on, Tuckaway could read an app's old version from a cache and miss the update.

### Changed
- **Less work on the main thread**: activity watching reads each icon in one Accessibility call and checks apps in parallel; the separate bar captures only hidden icons; a click into a window skips its Accessibility check when it can't collapse the bar; Settings looks up each profile app's name once.

## v2.0.1 (2026-11-14)

### Fixed
- **The arrow and its menu stop responding after a few days** (macOS 27): Tuckaway re-registered for microphone and camera changes on every app each time any app started or stopped using the microphone, and the registrations piled up until it used most of a CPU core and over a gigabyte of memory. It now registers once per app.

## v2.0.0 (2026-11-14)

### Changed
- **Signed with a Developer ID and notarized by Apple**: Tuckaway now opens without the "Open Anyway" step in System Settings, and macOS knows it comes from an identified developer. If you granted Accessibility or Screen Recording to 1.9.0 or earlier, Tuckaway asks once more after this update (see Fixed below); a permission granted to 1.10.0 carries over.

### Added
- **Profiles by place** (macOS 27): **Use at This Place…** in a profile's ⋯ menu in Settings saves where your Mac is now, say at work, and switches to that profile while the Mac is within the distance you choose (100 m to 1 km), and back to the profile you were using when it leaves. Name the place (Home, Work) and the profile's row says so. A profile you pick in between stays. Tuckaway asks for Location access the first time; it reads your location only while a profile has a place, and it never leaves your Mac.
- **Check Your Setup notices when Location is off**: if a profile has a place but Tuckaway isn't allowed to use your location, the check says so and opens Location Services.
- **The Profiles menu says why a profile switched** (macOS 27): under the arrow's Profiles menu, a profile Tuckaway switched to shows why — at this place, by its schedule, while an app is open, or for the connected display.
- **Settings shows the profile in use** (macOS 27): under Profiles in Settings › General, the active profile has a checkmark and says why it's in use, or just "In use" if you picked it.

### Fixed
- **Permissions after the move to notarized releases**: macOS doesn't carry over an Accessibility or Screen Recording permission granted to 1.9.0 or earlier to a build signed with a Developer ID, and its switch stays on in System Settings without working. On the first launch signed differently, Tuckaway now clears its own permission entries that don't work and asks again, so you grant it once instead of seeing a switch that does nothing.

## v1.10.0 (2026-11-07)

### Added
- **Collapse when you click into a window** (Settings › General › Hiding, off by default): once you click back into an ordinary window, even one of the app you were already using, the icons hide again. Clicking inside a menu bar app's popover or menu doesn't count.
- **Scroll on empty menu bar to show or hide icons** (Settings › General › Revealing, off by default): scroll up on empty menu bar space to show the hidden icons, down to hide them. One swipe makes one change, and scrolling over an icon is left to its app (a volume slider, say).

### Fixed
- **Click empty menu bar to show or hide icons is more reliable**: in testing on macOS 27 there were stretches where macOS passed Tuckaway no clicks at all, so the option did nothing. Clicks are now watched through the Accessibility permission Tuckaway already has, which saw every click throughout.
- **Icons no longer vanish after using a full-screen app** (macOS 27): if the bar was re-read while a full-screen window was in front (say, an app opened then), macOS reported no menu bar icons at all, and Tuckaway hid every visible one until the next re-read. Such a read is now ignored in favour of the last real one.
- **A new menu bar app is noticed when it opens** (macOS 27): macOS doesn't announce launches of apps that live only in the menu bar, so the question about a new app's icon, the reveal after an app updates and **Use While an App Is Open** waited until the next expand. Tuckaway now watches every app that starts and quits.
- **Moving icons in Settings › Menu Bar Items works on macOS 27**: the synthesized ⌘-drags it used were often ignored and couldn't cross the arrow. Click **Allow Moving Icons…** once and choose the folder it points to; Tuckaway then rewrites the menu bar's order the way macOS stores it, so a move lands at once, in any list.
- **⌘-dragging icons in the menu bar works while collapsed** (macOS 27): the restriction that hides icons also froze the visible ones. Holding ⌘ with the pointer over the menu bar now expands it first, so the drag goes through, and auto-collapse hides the icons again afterwards.

### Changed
- **Ready for notarized releases**: the next release is signed with a Developer ID and notarized by Apple, so it opens without the "Open Anyway" step. Update to this release first; it lets the next one install through the updater. Permissions granted to 1.9.0 or earlier have to be granted once more after that update; ones granted to this release carry over.
- **Menu Bar Items lists each app once** (macOS 27): macOS 27 hides whole apps, so an app with several icons now has one row, marked “2 icons”, and moving it moves all of them.

## v1.9.0 (2026-11-03)

### Added
- **Spacers** in Settings › General › Appearance (#159): up to five blank items, in three widths, to ⌘-drag between menu bar icons and group them.
- **Profiles by time of day** (macOS 27): **Schedule…** in a profile's ⋯ menu in Settings switches to it between two times, overnight too, and back to the profile you were using when the time ends. A profile you pick in between stays.
- **Profiles while an app is open** (macOS 27): **Use While an App Is Open…** in a profile's ⋯ menu switches to it while that app runs (say, a Presenting profile while Zoom is open) and back when it quits.
- **Edit profiles in Settings** (macOS 27): the ⋯ button next to each profile under Profiles in Settings › General renames it, replaces its apps with the ones visible now, removes an app, or deletes it. Each profile also lists its apps.
- **Collapse when the Mac locks or sleeps** (Settings › General › Hiding, off by default): an expanded bar collapses when the screen locks or the displays sleep, so the hidden icons aren't left showing.
- **Show how many icons are hidden** (macOS 27, Settings › General › Appearance, off by default): a number next to the arrow while collapsed.
- **Show hidden icons briefly when they change** (macOS 27, Settings › General, off by default, #229): while collapsed, a hidden icon whose width or text changes shows for 8 seconds. Put an icon in Always Hidden to keep it out of this. A change to an icon's picture alone isn't noticed.
- **Show an app's hidden icon for a moment after it updates** (macOS 27, Settings › General, off by default, #28): when a hidden app launches with a new version, its icon shows for 30 seconds.
- **Check Your Setup** in Settings › General: one button that says why nothing is being hidden — a missing permission, every icon on the visible side, the arrow pushed off screen (macOS 13–26), or the App Store version on macOS 27 — with the fix for each where Tuckaway can do it itself.
- **What's New after an update**: the first launch after an update shows a window with the release notes, once. Updating past several releases shows each one's notes, newest first (up to five). The notes are built into the app, so nothing is downloaded, and nothing is shown on a fresh install.
- **Undo an answer to the new-app question** (macOS 27): after answering **Hide** or **Keep Visible** for a new app, the arrow's menu offers **Undo** for five minutes, in case the answer was a reflex. It goes away once the app quits.
- **A way back in when the menu bar leaves no room for the arrow** (macOS 13–26): if the arrow ends up off screen after several repairs in a row, a small panel under the menu bar offers **Repair Menu Bar**, **Settings…**, **Quit Tuckaway** and **Later** instead of leaving Tuckaway running with no way to reach it.
- Settings explains what **Expand across full menu bar** does (#143).

### Fixed
- On macOS 13–26, the clock dropped its date while icons were hidden (#207), because the collapsed separator makes macOS think the menu bar is full. When the clock shows the date only "When Space Allows", Settings › General now explains this and opens Clock Options, where **Show Date: Always** keeps it. macOS 27 isn't affected.

## v1.8.0 (2026-11-02)

### Security
- A build of Tuckaway that isn't signed with the release certificate (a Debug build or one built from source) accepted any update that was validly signed, by anyone. It now only installs updates signed with the Tuckaway Release Signing certificate. Releases from 1.2 on already required that certificate.

### Added
- **A shortcut per profile** (macOS 27), under Profiles in Settings › General: press it to switch to that profile, and again to go back to the arrow.
- Install with Homebrew: `brew install --cask bruno-alumn/tuckaway/tuckaway`.
- **Menu bar icon spacing** in Settings › General: Compact or Tight fits more icons in the menu bar, which helps on notched Macs. It applies to every app's icon; each app uses it the next time it opens, or **Restart Menu Bar Apps…** quits and reopens them for you.

## v1.7.0 (2026-11-02)

### Added
- Profiles can switch automatically: **When a Display Is Connected** in the Profiles menu picks the profile to use while a second display is attached.
- **Profiles** (macOS 27): save the apps the collapsed bar shows under a name, and switch between profiles from the arrow's menu. **Use the Arrow** goes back to your ⌘-dragged layout.
- **Show the icon of the app you're using** (macOS 27, Settings › General, off by default): a hidden app's icon shows while that app is in front and hides again when you switch away.
- **Export Settings… / Import Settings…** in Settings › About save Tuckaway's options, shortcuts and kept-visible apps to a file and load them on another Mac or after a clean install. Importing asks first, then relaunches Tuckaway to apply them. Icon positions belong to macOS and aren't included.
- **Find Hidden Icon** (macOS 27): from the arrow's menu or a shortcut you set in Settings › General, a small search lists your hidden icons by name. Type to filter, use the arrow keys, and press Return to open that icon's menu; it hides again when the menu closes. It needs no Screen Recording.

### Fixed
- With a second display arranged to the left of a notched MacBook, **Show Notch Items** listed that display's icons as hidden behind the notch.
- Closing Menu Bar Items while it was still moving an icon could leave the menu bar stuck expanded. Reordering icons within Visible could aim next to a kept app's icon, which sits left of the arrow, and hide the icon you moved.
- Recording a shortcut again with the same keys could leave it not working until Tuckaway restarted, and two of Tuckaway's shortcuts could be set to the same keys, so only one fired. A combination already in use is now refused with a beep.
- **Check for Updates…** did nothing visible while an automatic check was running; it now shows that check's result. A failed automatic check (for example right after login, before Wi-Fi was up) no longer waits a full day to try again. If an update's install failed halfway on a Mac where Tuckaway lives on another drive, the previous copy is now always kept.
- With **Expand when an external display is connected** on, collapsing never stuck while a second display was attached: the bar re-expanded at once, and with two other options every app switch could pull focus to Tuckaway. Your collapse now wins until the displays change.
- With macOS set to automatically hide and show the menu bar, Tuckaway didn't recognize the pointer as being in it: hover to expand and click-empty-menu-bar didn't work, and the bar could collapse while you used it.
- Clicking the empty menu bar couldn't collapse it while Tuckaway itself was active (with **Use the full menu bar** on, or while Settings was open).
- On macOS 13–26 with the separate hidden-items bar on, any ⌘-drag (moving a window, selecting files) expanded the menu bar; now only ⌘-drags in the menu bar do.
- **Collapse on app switch** collapsed the bar right after you clicked a hidden icon whose app then came to the front, hiding the menu that had just opened.
- The separate hidden-items bar used icon positions from the last time Tuckaway read the whole bar. If a visible icon had changed width since (a CPU meter, a timer), the row could show cut-off icons and a click could open the wrong app's menu. It now reads where the hidden icons are at that moment.
- Presentation Mode stopped hiding icons after an app launched, the Mac woke or a display changed, while still showing as on. It also showed every icon while a camera or microphone was in use, which is most screen shares; now it keeps hiding them (the dot in the screen corner still shows). Turning it on just as the bar collapsed could leave the arrow unresponsive until Tuckaway was restarted.
- After you answered **Hide** for a new app, its icon was hidden but missing from the separate hidden-items bar until something else made Tuckaway re-read the bar.
- A new-app question left on screen could undo a choice made meanwhile in Menu Bar Items or the separate bar's menu; it now closes when the app is decided elsewhere. Menu Bar Items lists undecided apps under Visible, since they're showing.
- If an app launched or the Mac woke while the separate bar was opening, a still picture of the menu bar could stay over the real one.
- On macOS 27 with a display arranged above your main one, Tuckaway misread where menu bar icons were: the bar could stay expanded, the separate hidden-items bar always fell back to expanding, and "click empty menu bar" missed. Positions are now measured from the main display, as macOS does.
- On macOS 27, dragging an icon into **Visible** in Menu Bar Items now keeps that app visible, as **Keep Visible** does. Before, Tuckaway tried to ⌘-drag the icon past its own arrow, which macOS 27 doesn't allow, so the icon stayed hidden.
- In the separate hidden-items bar, macOS's own menu bar extras are named by what they are (for example "Siri"), as in Menu Bar Items, instead of "SystemUIServer".

## v1.6.1 (2026-11-02)

### Fixed
- After **Install and Relaunch**, Tuckaway sometimes installed the update but didn't reopen, so it looked like it had quit. It now keeps trying to reopen until it's running. This applies to updates installed from this version on.

## v1.6.0 (2026-11-02)

### Added
- **Presentation Mode** (macOS 27): hides every app's menu bar icon, including the ones you keep visible, so screen shares and recordings show a clean menu bar. macOS's own items (clock, Wi-Fi, battery, Control Center) and Tuckaway's arrow stay. Turn it on from the arrow's menu or with a shortcut you set in Settings › General; click the arrow to turn it off.

## v1.5.0 (2026-11-02)

### Added
- With "Hover to expand" on, hovering over the menu bar opens the separate hidden-items bar instead of expanding, and it closes again shortly after the pointer leaves it.
- The separate bar shows an app's name when you point at its icon, and VoiceOver reads each icon as a button named after its app.
- Right-click an icon in the separate bar for **Keep Visible** (macOS 27), which keeps that app showing in the menu bar, and **Manage Menu Bar Items…**.

## v1.4.1 (2026-11-02)

### Added
- On macOS 27, a newly installed app's menu bar icon no longer disappears straight away. macOS puts new icons on the hidden side, so Tuckaway keeps the icon showing and asks, under the arrow, whether to keep it visible. **Keep Visible** keeps that app showing wherever its icon sits, and Menu Bar Items lists it under Visible; drag it to Hidden there to change your mind. **Hide** hides it as usual. Apps that were already in your menu bar aren't asked about.

## v1.4.0 (2026-11-02)

### Added
- "Show hidden items in separate bar" works on macOS 27. Clicking the arrow shows the hidden icons in a row under the menu bar while the bar stays collapsed, and clicking one opens it as usual; it hides again once its menu closes. It needs Screen Recording and Accessibility, as before.

### Fixed
- After the separate bar closed, the arrow kept its expanded look even though the icons were hidden.

## v1.3.1 (2026-11-01)

### Fixed
- On macOS 27, 1.3.0 couldn't install updates: every attempt said the download "didn't contain a valid copy of Tuckaway". It was looking for a system tool in the wrong folder.

## v1.3.0 (2026-11-01)

### Added
- Menu Bar Items has an **Always Hidden** list when the always-hidden section is on, so you can see those icons and drag icons into or out of that section. Before, they were mixed into Hidden and couldn't be moved there. While the tab is open, Tuckaway shows that section and holds off auto-collapse, then puts both back when you close it.

### Fixed
- Tuckaway could crash, or put an icon in the wrong list, if macOS answered an Accessibility query with an unexpected kind of value while reading the menu bar, the notch or the clock. It now ignores such answers.
- On a Mac with a notch, when macOS doesn't report where the notch is, "Show Notch Items" now assumes it's in the middle of the screen. It used a fixed position that only suited one screen size. Its fallback app name "Unknown" is also localized instead of always appearing in English.
- On macOS 27, icons hide a few seconds sooner after launch. Tuckaway was waiting for a divider that macOS 27 doesn't use.
- Dropping an icon next to itself in Menu Bar Items can no longer crash Tuckaway.
- If the Mac's clock was set back, automatic update checks stopped until the clock caught up again. They now carry on.
- The update alert no longer drops the # from an issue number such as #437 at the start of a line.
- Shortcut recording no longer accepts Shift by itself, and invalid shortcuts saved by older versions are ignored at launch, so something like Shift+A can't make ordinary capitalized typing toggle the menu bar. Shift still works alongside Command, Control or Option.
- Update checks now bypass the local URL cache, so checking manually can't offer an older release because GitHub's previous response was cached.
- If an update fails and restoring the previous app also fails, the updater now keeps that backup instead of deleting the only remaining copy.
- The updater now rejects truncated or oversized downloads before unpacking them by checking their byte count against GitHub's release metadata.
- With more than one display, "Show hidden items in separate bar" captured and clicked the wrong spot whenever a display of a different height had keyboard focus, and the "Show Notch Items" menu only appeared while the built-in display had focus. Both now use the right screen.
- The notch overflow menu ("Show Notch Items") could freeze Tuckaway for seconds while it opened, because it asked every running process, helpers included, one at a time. It now asks only apps, all at once, with a short timeout: 17 ms instead of 3.1 s on a cold first open.
- On macOS 27, launching any app, waking the Mac or changing displays showed every hidden icon, and they stayed visible until you clicked the arrow. Tuckaway now hides them again about two seconds after things settle. It waits while your pointer is in the menu bar, and doesn't re-hide if "Expand with an external display" is keeping the bar open.
- On the very first launch, auto-collapse didn't start, and after migrating from Hidden Bar the always-hidden separator was missing until a relaunch. Tuckaway was reading your settings before loading them.
- The app icon had solid black corners: the artwork was drawn on an opaque black square, so black showed in Finder, the Dock, ⌘-Tab, the About window, alerts and the README. It's now cut out with transparent corners and sits on Apple's icon grid (an 824-point rounded square on a 1024 canvas, with the standard shadow), so it's no longer oversized next to other apps.

### Changed
- Menu Bar Items and the icon mover no longer stall when one app stops responding: they ask all apps at once and give each a quarter of a second.
- The update alert shows what changed, as readable text. It used to show the first 600 characters of the raw release notes: Markdown symbols, plus download-and-install instructions that make no sense inside the updater.
- Settings no longer pops up every time Tuckaway starts, such as at login or after each update. It opens on the very first launch, and "Open settings on launch" (now off by default) brings back the old behaviour.
- VoiceOver now reads Tuckaway's arrow as "Show hidden icons" or "Hide icons", depending on what a click will do. Before, it had no label at all. Hovering the arrow shows a "Tuckaway" tooltip.
- "Show hidden items in separate bar" is hidden on macOS 27, where it couldn't work: macOS 27 no longer gives menu-bar icons their own windows, so there was nothing to capture, and every click flashed a cover and then just expanded the bar. It still works on macOS 13–26.
- Tuckaway is fully translated again in all 13 languages (Arabic, Chinese (Simplified and Traditional), Croatian, French, German, Italian, Japanese, Polish, Turkish, Ukrainian, Vietnamese). The new Settings, Menu Bar Items, About and updater screens were English-only, and some languages had only a handful of strings. A test now fails if a string is missing from any language.
- On macOS 27, the updater and `scripts/package-dmg.sh` use `diskutil image` instead of the deprecated `hdiutil`, which stays on macOS 13–26. "Open Accessibility Settings" uses macOS 27's new Settings link.

## v1.2.0 (2026-10-30)

### Fixed
- ⌘-pressing Tuckaway's arrow (or separator) while arranging icons collapsed or expanded the bar, or opened the menu. By macOS convention a ⌘-press on a menu-bar icon starts arranging, so it now does nothing; plain clicks and VoiceOver presses are unchanged.
- ⌘-dragging icons in the menu bar could stutter and misbehave. If your hand drifted below the menu bar mid-drag, auto-collapse saw the pointer "leave" and collapsed the bar under the drag. Auto-collapse, hover-to-expand and collapse-on-app-switch now wait until no mouse button is held.
- Updater: each update left its download and unpacked copy (about 4 MB) in the temporary folder. The whole work folder is now deleted after installing, and as soon as an update fails.

### Changed
- Releases are signed with a single certificate, "Tuckaway Release Signing", instead of a different ad-hoc signature each time. macOS now keeps Tuckaway's Accessibility and Screen Recording permissions, and firewall rules, across updates. Updating from 1.1.0 or earlier asks once more.
- The updater only installs an update signed with the same certificate as the running copy, so a tampered or differently signed download is refused.
- Release builds no longer carry the debug-only `get-task-allow` entitlement.

## v1.1.0 (2026-10-30)

### Added
- Releases ship as a disk image, `Tuckaway.dmg`, instead of a zip. `scripts/package-dmg.sh` builds it from `Release-Direct` (universal) and refuses Debug or sandboxed builds. The updater installs from the DMG and still accepts zips, so v1.0.0 can update.
- Built-in updater (direct-download build). It checks GitHub releases once a day, or on demand from Settings › General › Updates, About, or the arrow's menu. It offers Install and Relaunch, Later, or Skip This Version. Installs are verified (bundle ID, version, code signature) before the app is swapped, with automatic rollback on failure.

### Changed
- Documentation rewritten for Tuckaway as it is now: the manual covers the Settings window, Menu Bar Items and updates; the architecture covers both builds, both hiding engines and the updater; the runbook, backlog and upstream-issue status drop Hidden Bar–era instructions and stale PR numbers.
- Redesigned Settings: a smaller 480pt window with standard toolbar tabs (General, Menu Bar Items, About) that resizes to each tab.
- General is now a grouped form ordered by intent — Hiding, Revealing, Appearance, Extra Sections, Startup. The collapse delay only appears while auto-collapse is on, and the always-hidden help is an inline footer instead of a popover.
- Menu Bar Items uses lighter inset lists with section icons, item counts, a "Drop items here" hint on empty lists, and a compact footer.
- About is a compact centered card.
- The arrow's context menu: "Auto-collapse" is a checkmark item, "Settings…" uses ⌘, , "Manage Menu Bar Items…" opens that tab directly, and Quit reads "Quit Tuckaway".

### Fixed
- Menu Bar Items: dragging an item no longer flings the cursor onto the menu bar, and the item lands where you drop it instead of at the end of the list. The list updates the moment you drop. The real menu bar follows in about half a second with the cursor hidden and left where it was, and the list corrects itself if macOS puts the item somewhere else.
- Menu Bar Items: moving an item could leave macOS thinking ⌘ was still held down afterwards, which broke the next move and made ordinary typing act like ⌘ shortcuts.
- macOS 27: the App Store build's notice said menu-bar hiding was impossible on macOS 27, although the direct-download build supports it. The notice now says only that version can't hide icons, and links to the direct download instead of the upstream issue.

## v1.0.0 (2026-10-30)

### Fixed
- Preferences uses a native settings toolbar and compact controls; General and About keep the same width.
- Shortcut recording cancels when the window closes, loses focus, or changes tabs. Invalid typing preserves the saved shortcut.
- Always-hidden help now describes the correct boundary and Option-click behavior for the active engine.
- macOS 27: without the Accessibility permission, clicking the arrow silently did nothing. Preferences now shows a banner with an "Open Settings…" button while the permission is missing, clicking the arrow opens Preferences instead of doing nothing, and hiding starts as soon as the permission is granted, without a relaunch.
- macOS 26+: the menu-bar illustration in Preferences sat under the taller toolbar; it is now laid out below it.
- macOS 27: the Preferences illustration no longer shows a separator that the native hiding takes out of the bar, and points at the arrow, which is the boundary there.
- macOS 27 (direct download build): while any app uses the microphone or a camera, Tuckaway stops hiding and shows the whole bar, then resumes when that stops. macOS 27's native hiding hides the menu-bar capsule that names the recording app (#437); the dot in the screen corner stays visible.
- macOS 27 (direct download build): clicking the clock opens Notification Center again while icons are hidden (#410, #421, #435). Tuckaway briefly lifts hiding and presses the clock; hidden icons show for under a second. This also covers the expanded bar when the always-hidden section is hidden.

### Known / in progress
- macOS 27 (direct download build): native hiding is part of macOS's exam (assessment) mode, and macOS applies that mode's other restrictions while the arrow is collapsed (#437). Now Playing and Live Activities are hidden; the manual lists the details.

### Changed
- Rebranded the independent fork as Tuckaway, with a new icon, bundle identity, documentation, and one-time Hidden Bar preference migration.
- Manual: macOS's own items that stay visible while collapsed on macOS 27 are the clock, Control Center, Wi-Fi, Bluetooth, Sound, Battery, Display, Keyboard and Screen Mirroring, not all of them as previously stated.

## v1.11.1 (2026-09-18)

### Fixed
- macOS 27: the Preferences window showed a "Custom View" placeholder instead of the General/About tabs, and the label overlapped the window once clicked (#406).

## v1.11 (2026-09-18)

Requires macOS 13 Ventura or later. (Pre-Ventura users: stay on
[v1.10](https://github.com/dwarvesf/hidden/releases/tag/v1.10).)

### Added
- Opt-in hover-to-expand: set `defaults write com.dwarvesv.minimalbar hoverToExpand -bool true` to expand the bar when the pointer dwells in the menu bar.
- Right-clicking the expand/collapse arrow now opens the same context menu as the separator, so Preferences is reachable from the control you already click.

### Fixed
- macOS 27 (direct download build): hiding works again (#360) using macOS 27's native menu-bar visibility instead of widening the separator, which macOS 27 ejects from the bar. The arrow is the boundary: icons ⌘-dragged to its left hide when collapsed. Needs the Accessibility permission, and Hidden Bar must run from /Applications. Hiding is per app, and macOS's own items always stay visible. The App Store build is unchanged for now.
- Enabling the always-hidden section at runtime no longer creates an invisible (0pt) separator.
- Multi-display: the collapse width is now sized for the widest attached screen, so icons no longer leak on wider external monitors; the width re-applies on display hot-plug.
- Auto-collapse no longer fires while you are interacting with the menu bar (the timer defers and re-arms while the pointer is in the bar).
- The Preferences window no longer closes when auto-collapse fires with "use full menu bar on expanding" enabled (#170, #66, #151).
- Status items that were dragged off the bar are restored at launch instead of leaving the app unreachable.
- Fixed constraint and observer leaks in the tutorial view rebuild.
- Tutorial strings and F-key shortcut labels now render correctly (no more private-use glyphs).

### Changed
- Start-at-login now uses `SMAppService` (macOS 13+); the legacy launcher helper was removed and any leftover login item is deauthorized automatically on first launch.
- Pinned the HotKey dependency to an exact version and removed an unused file-access entitlement and dead code (no behavior change).

### Known / in progress
- macOS 27, App Store build: hiding still does not work (#360). Native hiding needs Accessibility reads that the App Sandbox blocks; an App Store approach is tracked separately.
- New menu-bar icons can appear in the hidden zone because macOS inserts them at the far left; ⌘-drag them to the right of the separator (see the manual). A built-in pin is part of the planned redesign.
