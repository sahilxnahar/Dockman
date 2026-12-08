# Market research: what the best Docks, taskbars and launchers offer (8 December 2026)

This adds to `docs/11-full-dock-review.md`. It lists only features that doc 11 does not cover, and that Dockman does not already have. Dockman already has a file shelf, clipboard, notes, calendar, battery and clock widgets, a search launcher, window snapping, recent documents, a diagnostics page, app groups and custom icons, so those are left out.

**How this was done**
- Read doc 11 and the list of Dockman's source files and widget types.
- Read current changelogs and feature pages, December 2026: DockDoor and DockDoor Pro, boringBar, Dook, Docky, DockFix, ActiveDock 2, uBar, Raycast, Rectangle Pro, Loop, Bartender, Windows 11 (26H2), KDE Plasma 6.
- ActiveDock 2 and uBar shipped only maintenance releases in 2025–2026. Their newsletters and release notes list fixes for new macOS versions, not new features.

**Licences.** Docky (GPLv3 since June 2026), Loop, DockDoor, boring.notch and Ice are GPL. Use them for ideas only and copy no code or text. DockDoor Pro, boringBar, Dook, Raycast, Rectangle Pro, Bartender, HazeOver and Alfred are closed source. Only their public feature descriptions were read.

**Key:** Effort **S** = a day or two · **M** = about a week · **L** = several weeks, or risky. "Private" = needs a private macOS API.

**A finding that changes doc 11.** Doc 11 §9 says "Assign to Desktop" can't be done without turning off System Integrity Protection. DockDoor Pro 1.9.0 now moves an app's windows between Desktops on macOS 27.3, and boringBar sends windows to desktop 1–9 on macOS 27 or later. Something changed in macOS 27, so check it again (row 11).

---

## 1. Features Dockman doesn't have yet

| # | Feature | Who has it | Why users want it | Effort | Private API or permission? |
|---|---|---|---|---|---|
| 1 | **Live app icons**: Calendar shows today's date, Clock shows the time | [DockDoor Pro 1.7.4](https://pro.dockdoor.net/CHANGELOG.html) | The real Dock does this. Without it, a replacement Dock looks broken. | S | None for Calendar and Clock, because Dockman draws them. Other apps' live tiles would need Dock tile plug-ins, so skip those. |
| 2 | **Custom labels on pinned items** | [DockDoor Pro 1.8.0](https://pro.dockdoor.net/CHANGELOG.html) | Tell apart two folders both called "Docs", or rename a long app name. | S | None |
| 3 | **Pin the same app twice**, each copy with its own arguments or browser profile | [DockDoor Pro 1.9.0](https://pro.dockdoor.net/CHANGELOG.html) | Work and personal Chrome profiles, or two Terminal setups, each with one click. | S–M | None (`NSWorkspace.OpenConfiguration.arguments`) |
| 4 | **Profile switch item** pinned on the Dock | [DockDoor Pro 1.8.0](https://pro.dockdoor.net/CHANGELOG.html) | Switch from Work to Home in one click instead of going through the menu bar. | S | None |
| 5 | **Collapse unpinned running apps into one "Open Apps" stack** | [DockDoor Pro 1.8.0](https://pro.dockdoor.net/CHANGELOG.html) | Keeps the Dock short when 20 apps are running. | S | None |
| 6 | **Choose how panels open**: hover, long press or ⌥-click | [DockDoor Pro 1.8.0](https://pro.dockdoor.net/CHANGELOG.html) | Some people find previews that open on hover get in the way. | S | None |
| 7 | **Trackpad gestures**: three- and four-finger swipes on the Dock or an icon; a swipe opens the switcher | [DockDoor Pro 1.9.0](https://pro.dockdoor.net/CHANGELOG.html), [DockDoor 1.40.5](https://newreleases.io/project/github/ejbills/DockDoor/release/1.40.0) | Faster than a click. It feels native on a MacBook. | M | Private (MultitouchSupport) for raw finger counts. Two-finger scroll works with public APIs. |
| 8 | **Swipe actions on icons**: swipe up for a new window, down to hide | [Nova Launcher](https://novalauncher.com) (icon swipe actions) | Two actions per icon, without a menu. | M | None (scroll and gesture events on the cell) |
| 9 | **Avoid Dock overlap**: move or shrink windows that cover a pinned Dock | [DockDoor Pro 1.9.0](https://pro.dockdoor.net/CHANGELOG.html) | A Dock that's always visible shouldn't hide window edges. | M | Accessibility (already granted) |
| 10 | **Desktop switcher** on the bar, with a window count per desktop; scroll the bar to change desktop | [boringBar](https://boringbar.app) | See and change desktops without Mission Control. | M | Private (SkyLight) to switch directly. Sending ⌃→ works without it but is slower. |
| 11 | **Send the front window to desktop N** with a key | [boringBar](https://boringbar.app) (macOS 27+), [DockDoor Pro 1.9.0](https://pro.dockdoor.net/CHANGELOG.html) (macOS 27.3) | The most asked-for Spaces feature on the Mac. | L | Private. May only work on macOS 27 or later. Check this again (see the note above the table). |
| 12 | **Drag a window preview onto another desktop** to move the window there | [DockDoor 1.38](https://newreleases.io/project/github/ejbills/DockDoor/release/1.38) | Moves a window between desktops directly, with no menu. | L | Private (same as row 11) |
| 13 | **Show Desktop strip** at the end of the bar | [boringBar](https://boringbar.app), Windows 11 | Windows users expect it. One click clears the screen. | S | None (send the Show Desktop key or hide apps) |
| 14 | **Snap layouts**: drag a window to the top edge, then drop it on a zone | [boringBar](https://boringbar.app), Windows 11 Snap Layouts | Tiling with the mouse, with nothing to learn. Builds on `WindowSnap.swift`. | L | Accessibility |
| 15 | **Resize tiled windows together** by dragging their shared edge | [boringBar](https://boringbar.app) | Splits keep their shape, as on Windows. | L | Accessibility |
| 16 | **Smart badges**: a meeting is about to start, an update is ready, an app isn't responding | [Dook](https://www.producthunt.com/products/dook) | The Dock tells you what needs you, not just unread counts. | M | Calendar access (EventKit). "Not responding" can reuse `AXBackoff`. |
| 17 | **Show items only when a condition holds**: on battery, VPN on, in a meeting, on a certain Wi-Fi network | [Bartender 7](https://macbartender.com) | Fewer icons. The right one appears when it matters. | M | Location permission to read the Wi-Fi network name. Everything else is public. |
| 18 | **Now Playing widget**: artwork, play/pause, skip | [boring.notch](https://github.com/TheBoredTeam/boring.notch) (GPL, ideas only) | Control music without switching apps. | M | Private (MediaRemote, restricted since macOS 15.4). Risky. |
| 19 | **System stats widget**: CPU, memory, network | [Bartender](https://sixcolors.com/post/2026/05/bartender-6s-new-pro-feature-turns-the-macbook-notch-into-a-dynamic-peninsula/) (Widgets beta), iStat Menus | See load at a glance. | S | None (`host_statistics`, `getifaddrs`) |
| 20 | **Launchpad-style app grid** with folders and paging | [Docky](https://www.it-connect.fr/docky-le-dock-de-macos-reinvente-gratuit-et-open-source/) (GPL, ideas only) | macOS 26 removed Launchpad. Many users miss the grid. | M | None |
| 21 | **Quicklinks**: link items with a blank to fill in (e.g. "search GitHub for …"), with tags | [Raycast](https://www.raycast.com/changelog) | One Dock item covers a whole search. | S | None |
| 22 | **Suggested shortcuts** for the apps you open most | [Raycast 2.14](https://www.raycast.com/changelog/2.14.0) | Most people never set shortcuts. Suggesting them gets them used. | S | None (on-device launch counts only) |
| 23 | **Shortcuts on a single modifier tap**, and left and right modifiers bound separately | [Raycast 2.0 / 2.14](https://www.raycast.com/changelog/2.14.0) | Double-tap Right ⌥ to show the Dock, for example. | M | Input Monitoring or Accessibility (event tap) |
| 24 | **Radial menu**: hold a key and flick toward an app or a window action | [Loop](https://github.com/MrKai77/Loop) (GPL, ideas only) | Muscle memory. Faster than aiming at a small icon. | M | Accessibility for window actions |
| 25 | **Dim every window except the front one** | [HazeOver](https://hazeover.com) | Helps focus. Popular with people who have ADHD. | M | None (overlay windows; window frames from `CGWindowList`) |
| 26 | **Stash a window at the screen edge**; it slides out on hover | [Rectangle Pro](https://rectangleapp.com/comparison) | Keeps chat or notes close without taking up space. | L | Accessibility |
| 27 | **Save and restore workspaces** (apps plus window positions), applied when a display connects | [Rectangle Pro](https://rectangleapp.com/comparison) | Docking a laptop puts every window back where it was. Pairs with Dockman's per-display profiles. | L | Accessibility |
| 28 | **Browser tabs in window previews**, per browser profile | [DockDoor Pro 1.8.0](https://pro.dockdoor.net/CHANGELOG.html) | Find the right tab, not just the right window. | M | Automation (AppleScript) for Safari and Chrome, or folder access to the profile |
| 29 | **Sync settings across Macs** | [Rectangle Pro](https://rectangleapp.com/comparison) (iCloud) | Set up once, use on every Mac. | S–M | None if the config is saved to a folder in iCloud Drive that the user picks. CloudKit needs a Developer ID. |
| 30 | **Actions tile**: drop a file on it to compress, AirDrop, share, copy its path or open it with an app | [Alfred Universal Actions](https://www.alfredapp.com/universal-actions/), Windows 11 drag-to-share | Do something with a file without opening Finder. | M | None (`NSSharingService`) |
| 31 | **Share a window with an AI assistant** from its preview | [Windows 11](https://windowslatest.com/2026/01/03/microsoft-wants-to-let-you-share-app-windows-with-copilot-right-from-the-windows-11-taskbar) (Share with Copilot) | Ask about what's on screen without taking a screenshot first. | M | Screen Recording (already used for previews). Needs an AI provider, so keep it optional and off by default. |
| 32 | **A floating Dock turns solid and attaches to the edge** when a window touches it | [KDE Plasma 6](https://kde.org/announcements/megarelease/6/) (floating panel) | Looks light, but never leaves a strange gap beside a maximised window. | S | None (reuses the Intellihide touch test) |
| 33 | **Detached file tray** at a screen edge: drop files there without opening the Dock | [DockDoor Pro 1.8.0](https://pro.dockdoor.net/CHANGELOG.html) | Faster drag-and-drop. Builds on the shelf widget. | S–M | None |
| 34 | **Memory and CPU used by previews**, shown in Diagnostics | [DockDoor Pro 1.9.3](https://pro.dockdoor.net/CHANGELOG.html) | Builds trust. Shows that previews are what costs RAM. | S | None |
| 35 | **User scripts on events** (app opened, display changed, Focus changed) | [Hammerspoon](https://www.hammerspoon.org) | Power users automate without waiting for features. | L | None, but a big security surface. Run only scripts the user wrote, from a known folder. |
| 36 | **Notch shelf**: widgets and files in the MacBook notch area | [Bartender Pro "Top Shelf"](https://macrumors.com/2026/05/12/bartender-pro), boring.notch | Uses space that is otherwise dead. A new trend in 2026. | L | None, but a big new surface to maintain |

---

## 2. The roadmap: P4 to P10

Levels come in order of user value for the effort. Each level has one theme, so it can ship as one release.

### P4 — Dock polish (all small)
What a person sees in the first minute. The cheapest wins.
- 1 Live Calendar and Clock icons
- 2 Custom labels
- 4 Profile switch item
- 5 "Open Apps" stack
- 6 Choose how panels open
- 13 Show Desktop strip

### P5 — Launch faster
Fills the gap Launchpad left, and makes the Dock a launcher.
- 20 Launchpad-style grid
- 21 Quicklinks with a blank to fill in
- 22 Suggested shortcuts
- 3 Pin the same app twice, with arguments or profile
- 30 Actions tile for dropped files

### P6 — A Dock that knows what's happening
The Dock shows state, not only icons.
- 16 Smart badges (meeting, update, not responding)
- 17 Items shown by condition
- 19 System stats widget
- 32 A floating Dock that attaches when a window touches it
- 18 Now Playing (last in the level because of the private API; drop it if MediaRemote stays locked)

### P7 — Gestures and input
For MacBook users and keyboard users.
- 7 Trackpad gestures
- 8 Swipe actions on icons
- 23 Single-tap modifier shortcuts
- 24 Radial menu
- 33 Detached file tray at the edge

### P8 — Spaces and workspaces
The most requested area, and the riskiest one. Start with a spike on macOS 27.3 to see whether rows 11 and 12 can be done.
- 10 Desktop switcher with window counts
- 11 Send window to desktop N
- 12 Drag a preview to another desktop
- 27 Save and restore workspaces when a display connects
- 26 Stash windows at the edge

### P9 — Window layout and focus
Brings tiling and focus tools into the Dock.
- 14 Snap layouts with drop zones
- 15 Resize tiled windows together
- 25 Dim background windows
- 9 Avoid Dock overlap
- 28 Browser tabs in previews

### P10 — Ecosystem and extensibility
For when the core is solid.
- 29 Settings sync through iCloud Drive
- 34 Preview cost shown in Diagnostics
- 31 Share a window with an AI assistant (optional, off by default)
- 35 User scripts on events
- 36 Notch shelf

---

## 3. Ideas nobody has

None of the products above does these. A Mac Dock could make each one its own.

1. **Project Docks.** Open a project folder in Finder, Xcode or VS Code, and the Dock switches to that project's apps, files, links and window layout. Close the project, and the Dock switches back. It builds on profiles and on workspaces (row 27).
2. **Screen-share privacy.** While the screen is being shared or recorded, hide badge counts, the clipboard and notes widgets, and items the user marked private. Restore them when sharing stops.
3. **Reopen the last quit app.** ⌘⇧T for apps, as browsers do for tabs: relaunch the app you just quit and put its windows back where they were.
4. **Time-travel Dock.** Take a small snapshot of open apps and windows every hour. "Restore yesterday 3 pm" reopens that set. Everything stays on the Mac.
5. **Energy column.** On battery, a thin bar under each running app shows its energy use, with "Quit the top 3" in one click. All the data comes from public process statistics.
6. **Meeting mode.** When a calendar event with a video link starts, the Dock shows the link first, silences badge bounces, and turns on screen-share privacy. Afterwards it puts everything back.
7. **Hand-off shelf.** A shelf item that lives in an iCloud Drive folder: drop a file on Mac A, and it appears in the Dock on Mac B.
8. **Learned order, on request only.** Dockman suggests a reordering based on how you use your apps over the week, and shows it as a preview you accept or reject. It never moves items by itself.

---

## 4. Sources

- DockDoor Pro changelog, versions 1.7–1.9.4: https://pro.dockdoor.net/CHANGELOG.html
- DockDoor releases 1.38–1.40.5: https://newreleases.io/project/github/ejbills/DockDoor/release/1.40.0 and https://newreleases.io/project/github/ejbills/DockDoor/release/1.38
- boringBar features: https://boringbar.app
- Dook: https://www.producthunt.com/products/dook
- Docky, which went open source under GPLv3 in June 2026: https://www.it-connect.fr/docky-le-dock-de-macos-reinvente-gratuit-et-open-source/
- DockFix 3, which hides the system Dock and lists apps to always show or never show: https://www.ifun.de/dockfix-kann-das-macos-dock-jetzt-vollstaendig-ersetzen-241354/
- ActiveDock 2 newsletters, which list fixes for macOS 26 and 27 only: https://milled.com/commandtab-noteifyapp-com/september-news-qtYVyJdxrXiXUWi7
- uBar release notes, where 4.2.3 is a maintenance release: https://mac.softpedia.com/progChangelog/uBar-Changelog-62451.html
- Raycast changelog: https://www.raycast.com/changelog/2.14.0 and https://www.raycast.com/changelog
- Rectangle Pro comparison: https://rectangleapp.com/comparison
- Loop: https://github.com/MrKai77/Loop
- Bartender 7 and Bartender Pro: https://macbartender.com, https://macrumors.com/2026/05/12/bartender-pro, https://sixcolors.com/post/2026/05/bartender-6s-new-pro-feature-turns-the-macbook-notch-into-a-dynamic-peninsula/
- HazeOver: https://hazeover.com
- Alfred Universal Actions: https://www.alfredapp.com/universal-actions/
- Hammerspoon: https://www.hammerspoon.org
- Windows 11 Share with Copilot on the taskbar: https://windowslatest.com/2026/01/03/microsoft-wants-to-let-you-share-app-windows-with-copilot-right-from-the-windows-11-taskbar
- KDE Plasma 6 floating panel: https://kde.org/announcements/megarelease/6/, plus the 6.6 and 6.7 notes at https://kde.org/announcements/plasma/6/6.6.0/
- Nova Launcher: https://novalauncher.com
- boring.notch: https://github.com/TheBoredTeam/boring.notch

**Not checked:** the Nova Launcher, HazeOver, Alfred, Hammerspoon, KDE megarelease and boring.notch pages were cited from known product pages and not fetched today. The Product Hunt page for Dook blocked automated reading, so its features come from the search summary. Ice was not researched, because doc 11 already covers it as GPL, for ideas only.
