# Dockman review against the leading Docks (8 December 2026)

What a leading Dock has, how Dockman compares, and what to change, add or upgrade. It also lists the open-source code Dockman can reuse, and which projects it can only learn from.

**How this was done**
- Read Dockman's code and settings, and ran the test suite: 179 tests pass, with no warnings.
- Ran the packaged app in Replace mode, then quit it with SIGTERM. The macOS Dock came back as the user had it (auto-hide on, size 61, no leftover delay setting).
- Researched 18 Dock and taskbar products: macOS, Windows and Linux.
- Read the source of about 35 open-source projects.

**Not done:** click-through testing on screen. Computer use can't see Dockman. Its app list leaves Dockman out, whether the app runs from `build/`, `~/Applications` or `/Applications`. The likely cause is that Dockman is a menu-bar-only app with an ad-hoc signature. Everything marked *needs a live check* in §6 still has to be tried by hand.

**Key:** ✅ has it · 🟡 partly · ❌ missing. Priority: **P0** fix before release · **P1** expected by users of a paid Dock · **P2** sets Dockman apart · **P3** nice to have.

---

## 1. Summary

Dockman already matches or beats most of the field. It has several Docks per display, a taskbar mode, two-way sync with the macOS Dock, widgets, profiles, undo, Focus filters, window previews, a window switcher and many accessibility options. Its gaps fall into five groups.

1. **Basic Dock behaviour a macOS user expects without thinking.**
   - Drag an icon off the Dock to remove it.
   - An Eject item for drives.
   - Download progress on the Downloads stack.
   - Bounce when an app needs attention.
   - "Options ▸ Open at Login / Assign to Desktop".
   - Show All Windows.
   - Minimise into the app's icon.
   - Hidden apps shown dimmed.
2. **Hiding.** Only auto-hide and "hide over full screen" exist. Every serious competitor also has intellihide: hide only when a window touches the Dock. Pressure-to-reveal is also missing.
3. **Shipping basics.**
   - Auto-update (Sparkle).
   - Shortcuts the user can change, with a recorder.
   - Translations.
   - A notarised build.
   - A diagnostics or "reset" panel.
   - A search box in Settings.
4. **Robustness.**
   - Which Dock belongs to which display after sleep, after a docking station, or after the lid closes. This is the most common complaint across all competitors.
   - Limits on per-app accessibility calls, so one frozen app can't stall the Dock.
5. **Licence hygiene before open-sourcing.** Confirm the window-preview and switcher code is Dockman's own (see §5.3). Scan for secrets and personal paths.

---

## 2. Checklist: what a leading Dock has, and where Dockman stands

### 2.1 Placement and layout
| Feature | Who has it | Dockman | Priority |
|---|---|---|---|
| Bottom, left, right, top | All; top: uBar, Plank, Latte | ✅ all four | — |
| Pin to one display / all displays / the display with the pointer | macOS Dock (follows pointer), uBar, Latte | 🟡 one Dock per display, or on all Spaces. No "follow the pointer" mode | P1 |
| Alignment start / centre / end | Windows 11, Latte, Dash to Dock | ✅ | — |
| Floating island vs full-width bar | boringBar, Latte, Windows | ✅ | — |
| Several rows | Winstep Nexus | ✅ up to 4 | — |
| Fill the edge (panel mode) | Dash to Dock "extend to edge", uBar | 🟡 the taskbar fills it; the Dock doesn't have the setting | P2 |
| Spacers and separators | macOS (`spacer-tile`), ActiveDock | ✅ | — |
| Offset from the edge and from the corners | Latte, Plank | 🟡 there's an edge gap but no corner offset | P3 |
| Several Docks on one edge, side by side | Latte | ❌ | P3 |

### 2.2 Size and magnification
| Feature | Who has it | Dockman | Priority |
|---|---|---|---|
| Icon size slider | All | ✅ scale | — |
| Magnification on/off and its size | macOS, Plank, Latte | ✅ | — |
| Magnification curve: how many neighbours grow, how smoothly | Plank (`zoom_icon_size`), Latte (parabolic) | 🟡 one fixed curve | P2 |
| Zoom fades in instead of jumping | Plank | *needs a live check* | P2 |
| Auto-shrink when the Dock outgrows the screen | macOS, Latte | *needs a live check* — test with 60+ items | P0 |

### 2.3 Hiding and showing
| Feature | Who has it | Dockman | Priority |
|---|---|---|---|
| Auto-hide, with show and hide delays | All | ✅ reveal delay | — |
| Separate show and hide delays, and animation speed (`autohide-delay`, `autohide-time-modifier`) | macOS `defaults`, uBar | 🟡 reveal delay plus motion speed; no hide delay | P1 |
| **Intellihide**: hide only when a window overlaps | Dash to Dock, Plank, Latte, uBar, ActiveDock | ❌ | **P1** |
| Hide only when the *focused* app's window overlaps | Dash to Dock FOCUS_APPLICATION_WINDOWS, Plank DODGE_ACTIVE | ❌ | P1 |
| Hide only for zoomed or maximised windows | Plank DODGE_MAXIMIZED | ❌ | P2 |
| **Pressure to reveal**: push against the edge before it shows | Plank, Windows 11, Dash to Dock | ❌ | P1 |
| Hide over full-screen apps | All | ✅ (now also over borderless full-screen games and players) | — |
| Toggle with a shortcut | macOS ⌥⌘D, uBar | ✅ ⌃⌥digit for each Dock, and `dockman://toggle` | — |
| Show on a hot corner | Latte, uBar | ❌ | P3 |

### 2.4 Items and stacks
| Feature | Who has it | Dockman | Priority |
|---|---|---|---|
| Pinned apps, files, folders, URLs | All | ✅ apps, files, folders. URLs: *check* | P1 if missing |
| Running apps that aren't pinned | All | ✅ running zone | — |
| Recent apps section | macOS (`show-recents`) | ✅ recents widget | — |
| **Drag off the Dock to remove** (the "poof") | macOS, Plank, ActiveDock | ❌ | **P0** |
| Drag a file onto an app to open it with that app | All | *needs a live check* | P0 |
| Drag a file onto a folder to move or copy it | macOS, Plank | *needs a live check* | P1 |
| Stack views: fan, grid, list, automatic | macOS | ✅ | — |
| Sort: name, date added, modified, kind | macOS | ✅ sort | — |
| Stack shown as folder icon vs its contents | macOS (`displayas`) | *check* | P2 |
| Scroll and search inside large stacks | macOS grid scrolls | *needs a live check* with 500+ files | P1 |
| **Downloads progress bar and bounce** | macOS | ❌ | P1 |
| **Trash: Empty, Eject (drives), drop to eject** | macOS | 🟡 the Trash widget exists; no Eject or drop-to-eject | **P1** |
| Hidden apps dimmed (`showhidden`) | macOS `defaults` | ❌ | P2 |
| Badges (unread count) | macOS, ActiveDock | ✅ per-app badge | — |
| **Attention bounce** (`requestUserAttention`) | macOS | ❌ | **P1** |
| Launch bounce | macOS | ✅ bounce / pulse | — |
| Progress overlay (app-reported) | Windows taskbar, macOS (Dock tile progress) | ❌ | P3 |

### 2.5 Windows
| Feature | Who has it | Dockman | Priority |
|---|---|---|---|
| Hover previews | DockDoor, uBar, HyperDock, Windows | ✅ | — |
| Live previews (video playing) | DockDoor (SCStream), Windows | *check* — stills only? | P2 |
| Previews of minimised windows and windows on other desktops | DockDoor, AltTab | 🟡 other-desktop windows are found; previews of minimised windows: *check* | P1 |
| Actions in the preview: close, minimise, full screen, move to desktop | DockDoor, HyperDock | *check* | P1 |
| Click cycles the app's windows | Dash to Dock, Windows | ✅ scroll cycles; click action can be set | — |
| Middle-click to open a new window or close | Windows, Dash to Dock | ❌ | P2 |
| **Minimise into the app icon** (`minimize-to-application`) | macOS | ❌ | P1 |
| Minimise effect: genie / scale | macOS | ❌ (macOS draws it; Dockman can't change it without its own animation) | P3 |
| **Show All Windows** (App Exposé) | macOS context menu | ❌ | P1 |
| Window switcher (⌥Tab) | AltTab, DockDoor, Windows | ✅ scrolls past 40 windows | — |
| Windows on the current desktop or display only | Dash to Dock isolate-workspaces / isolate-monitors | ✅ taskbar "current desktop only"; *no per-display filter* | P2 |
| Taskbar chips: one per window, grouped by app | Windows, uBar, Lawand, boringBar | ✅ | — |
| Window snapping and tiling from the Dock | HyperDock, ActiveDock, Rectangle-style | ❌ | P3 |

### 2.6 Context menus
| Feature | Who has it | Dockman | Priority |
|---|---|---|---|
| Keep in Dock / Remove from Dock | All | ✅ | — |
| **Options ▸ Open at Login** | macOS | ❌ | **P1** |
| **Options ▸ Assign to: All Desktops / This Desktop / None** | macOS | ❌ | P1 |
| Show in Finder | macOS | *check* | P1 |
| Window list in the menu | macOS | ✅ window list | — |
| Quit / Force Quit (⌥) / Hide | macOS | *check* that ⌥ turns Quit into Force Quit | P1 |
| App's own Dock menu (`applicationDockMenu`) | macOS | ❌ (needs private API or AppleScript; see §4) | P3 |
| Jump lists / recent documents | Windows, macOS (recent docs in some apps) | ❌ | P2 |

### 2.7 Appearance
| Feature | Who has it | Dockman | Priority |
|---|---|---|---|
| Glass, solid, minimal, themes | All modern Docks | ✅ four styles, tint, opacity, radius | — |
| Image and gradient background | ObjectDock, Winstep | ✅ | — |
| Follow light and dark mode, accent colour | macOS | *check* | P1 |
| Running indicator styles | Latte (plugins), Dash to Dock | ✅ dot, bar, ring, none | — |
| Indicator counts windows (one dot per window) | Dash to Dock, Latte | ❌ | P2 |
| Labels on hover, label size and font | All | ✅ | — |
| Theme import and export, theme gallery | Winstep, Latte | 🟡 export and import of the whole config | P2 |

### 2.8 Desktops, displays and Focus
| Feature | Who has it | Dockman | Priority |
|---|---|---|---|
| Different Docks for different desktops | ExtraDock, HideMyDock, SpaceSwitcher | ✅ | — |
| Different Docks for different Focus modes | (rare) | ✅ — but scheduled Focus isn't detected | P1 |
| **Remembers which Dock goes on which display** after sleep, docking-station changes, lid close | Everyone gets this wrong | 🟡 matched by display UUID; *needs a live check* with a real dock and clamshell | **P0** |
| Per-display Dock in mirror mode / Sidecar / AirPlay | macOS | *needs a live check* | P1 |

### 2.9 Keyboard and accessibility
| Feature | Who has it | Dockman | Priority |
|---|---|---|---|
| **Changeable shortcuts with a recorder** | Every paid app | ❌ fixed ⌥Tab and ⌃⌥digit | **P1** |
| Launch by position (⌃1…9, like Win+1…9) | Windows, SnapDock | 🟡 ⌃⌥digit picks a Dock, not an item | P2 |
| Keyboard focus into the Dock (⌃F3) and arrow keys | macOS | *check* | P1 |
| VoiceOver: every item has a label, role and actions | macOS | *check with VoiceOver* | **P0** |
| Reduce Motion and Reduce Transparency respected | macOS | *check* | **P0** |
| Increase Contrast respected | macOS | ✅ own high-contrast option; *check it follows the system* | P1 |
| Dwell click, big targets | (rare) | ✅ | — |
| Sounds | (rare) | ✅ | — |

### 2.10 Settings, safety and shipping
| Feature | Who has it | Dockman | Priority |
|---|---|---|---|
| Launch at login | All | ✅ SMAppService | — |
| **Auto-update** | All paid apps | ❌ | **P1** |
| **Notarised, Developer ID signed** | All | ❌ ad-hoc | **P0** for release |
| Search in Settings | macOS System Settings, Windhawk | ❌ | P2 |
| Profiles | uBar, Latte layouts | ✅ | — |
| Undo / redo | (rare) | ✅ | — |
| Backup, export, import | Latte, Winstep | ✅ | — |
| **Restore the macOS Dock if Dockman crashes** | ActiveDock, uBar | 🟡 a clean quit (SIGTERM) restores it ✅; after a crash it's restored only when Dockman next launches | **P0** |
| Diagnostics panel: permissions, displays, mirror status, log export | DockDoor, AltTab | ❌ | P2 |
| Translations | All paid apps | ❌ English only | P2 |
| Scripting: URL scheme, AppleScript, Shortcuts | ActiveDock, Hammerspoon | 🟡 `dockman://` only | P2 |
| Widget or plugin system | Latte, Plank docklets, Winstep | 🟡 built-in widgets only | P3 |
| Usage-free: no telemetry, offline | — | ✅ | — |

---

## 3. What's wrong or should change in the code today

These come from reading the code and from the audit work of 8 December. The fixes from that audit are already in (see `docs/10-audit-2026-12-08.md`).

1. **No remove-by-drag.**
   - Dragging an item out of the Dock snaps it back.
   - macOS users expect it to vanish in a puff.
   - Fix: add a drop-outside check in `DockContentView+Interaction.swift`.
   - Mirrored Docks then sync the removal back.
2. **Hiding is all or nothing.**
   - Add intellihide modes: always, any window overlaps, focused app's window overlaps, zoomed windows only.
   - Recheck on AX window moved, resized or created, on focus changes and on Space changes, throttled to about 100 ms.
   - `CoveredDisplays` already reads the front windows each tick, so the overlap test can reuse it.
3. **Reveal fires too easily on multi-display edges.**
   - The cursor crossing to a display on that side shows the Dock.
   - Add pressure-to-reveal: add up the push past the edge and reveal past a threshold.
4. **Shortcuts are hard-coded** (`HotKeys.swift`). Move to user-set shortcuts (see §5.1, KeyboardShortcuts).
5. **Accessibility calls to a frozen app.**
   - The last commit added timeouts.
   - Add a per-app limit: at most two or three calls in flight, and back off from an app that timed out.
   - Without this, one hung app can still slow previews and the taskbar.
6. **Scheduled Focus isn't detected.** The Focus filter reads only manual Focus changes.
7. **The window switcher only shows windows from the 2 s cache.** Opening it right after launching an app can miss that app's windows. *Needs a live check.*
8. **Files close to the 500-line limit.**
   - `ConfigModels.swift` 499, `DockContentView.swift` 493, `DockController.swift` about 492.
   - The next feature added to any of them must split it first.
9. **Context menu gaps:** Options ▸ Open at Login, Assign to Desktop, Show All Windows, Show in Finder, and Force Quit on ⌥.
10. **Attention bounce and Downloads progress are missing.** Both are watched through `NSWorkspace` and the Downloads folder; no private API is needed.
11. **No Eject.**
    - Show mounted removable volumes in the others section, with an Eject action.
    - Dropping a volume on the Trash ejects it (`NSWorkspace.unmountAndEjectDevice`).
12. **Hidden apps aren't dimmed.** `NSRunningApplication.isHidden` is all that's needed.
13. **Settings has no search** and no diagnostics page. Supporting users without them is hard.
14. **Ad-hoc signing.**
    - macOS asks for Accessibility and Screen Recording again after every rebuild.
    - Computer-use tooling can't see the app.
    - A Developer ID signature fixes both.

---

## 4. What to add, in order

**P0, before anyone else uses it**
1. Developer ID signing and notarisation in `scripts/make-app.sh`.
2. Remove by dragging off the Dock.
3. Restore the macOS Dock straight after a crash. Today that happens only when Dockman next starts, so a user whose Dockman crashed has no Dock until then. A small watcher (a launch agent that checks Dockman is alive) closes the gap.
4. VoiceOver pass, plus honour Reduce Motion and Reduce Transparency.
5. Live test of display matching: docking station, lid closed, sleep and wake, a display swapped for another.
6. Auto-shrink when items don't fit.
7. Secrets and personal-path scan before publishing; check the code that's GPL-adjacent (§5.3).

**P1, what a paid Dock is expected to have**
1. Intellihide modes and pressure-to-reveal.
2. Changeable shortcuts with a recorder.
3. Auto-update with Sparkle.
4. Context menu: Open at Login, Assign to Desktop, Show All Windows, Show in Finder, Force Quit.
5. Attention bounce, Downloads progress, Eject.
6. Minimise into the app icon (Dockman sets `minimize-to-application` in the macOS Dock and shows minimised windows under the icon).
7. A hide delay separate from the reveal delay.
8. Scheduled Focus detection.
9. Per-app accessibility call limits (§3.5).

**P2, what makes Dockman stand out**
1. Magnification curve settings.
2. Middle-click actions.
3. One indicator dot per window.
4. Launch item N with a shortcut.
5. Live previews of the hovered window.
6. Settings search, diagnostics page, translations.
7. Theme gallery.
8. AppleScript and Shortcuts actions.
9. Jump lists of recent documents.

**P3, later**
- Hot-corner reveal, corner offsets.
- Several Docks side by side on one edge.
- Third-party widget plug-ins.
- App-reported progress overlays.
- Snapping and tiling from the Dock.

---

## 5. Open-source code Dockman can reuse

Dockman is MIT, so only permissively licensed code can go into it. GPL projects can teach the method but not lend code.

### 5.1 Add as dependencies (MIT or similar)
| Library | Use in Dockman | Replaces |
|---|---|---|
| [KeyboardShortcuts](https://github.com/sindresorhus/KeyboardShortcuts) (MIT) | Shortcut recorder in Settings, saved to UserDefaults, warns about clashes | the fixed keys in `HotKeys.swift` |
| [Sparkle](https://github.com/sparkle-project/Sparkle) (MIT-style) | Signed updates (ed25519). Keep the private key out of the repo. | nothing yet |
| [Defaults](https://github.com/sindresorhus/Defaults) (MIT) | Typed preferences | optional; only if `Preferences.swift` gets unwieldy |
| [Settings](https://github.com/sindresorhus/Settings) (MIT) | System Settings–style window | optional |
| LaunchAtLogin-Modern (MIT) | not needed: Dockman already calls `SMAppService` directly | — |

### 5.2 Copy code from, keeping the licence notice
| Project | What to take |
|---|---|
| [dockutil](https://github.com/kcrawford/dockutil) (Apache-2.0) | Tile formats for `persistent-apps` / `persistent-others`; write through CFPreferences, never the plist file. Compare with `MacDockPrefs.swift`. Apache-2.0 also needs its NOTICE kept. |
| [Rectangle](https://github.com/rxhanson/Rectangle) (MIT) | Set size, then position, then size, with `AXEnhancedUserInterface` off during the move. Chrome and Electron windows otherwise fight the move. Use wherever Dockman moves or restores windows. |
| [yabai](https://github.com/asmvik/yabai), [AeroSpace](https://github.com/nikitabobko/AeroSpace) (MIT) | Declarations for SkyLight and `_AXUIElementGetWindow`. Don't adopt yabai's Dock.app injection: it needs SIP off. |
| [Hammerspoon](https://github.com/Hammerspoon/hammerspoon), [Swindler](https://github.com/tmandry/Swindler) (MIT) | How to keep AX observers alive per app and model window state. |
| [RetroBar](https://github.com/dremin/RetroBar) (Apache-2.0), [TaskbarX](https://github.com/ChrisAnd1998/TaskbarX) (MIT) | Taskbar mode ideas: grouping thresholds, middle-click close, centred icons with easing. |
| [SnapDock](https://github.com/Mike-Acb/snapdock) (MIT) | Launch by Dock position. |

### 5.3 Ideas only: GPL or AGPL, copy no code
DockDoor, AltTab, Loop, Ice, Docky (macOS), tungsten-edge, Plank, Latte, Cairo-Dock, Dash to Dock, ExplorerPatcher, Windhawk, Seelen UI.

| Idea | From | Where it goes in Dockman |
|---|---|---|
| `CGSHWCaptureWindowList` for stills of minimised and other-desktop windows; `SCStream` only for the hovered window; time-limited cache cleared by AX notifications | DockDoor, AltTab | `WindowPreview.swift` |
| At most N AX calls per app, back off from apps that time out | AltTab | `AXWindowControl.swift` |
| Hide modes and pressure-to-reveal | Plank `HideManager`, Dash to Dock `intellihide.js` | `DockController` auto-hide |
| Zoom by distance from the pointer, fading in | Plank `PositionManager` | `Magnifier.swift` |
| Click and scroll action choices, per-monitor isolation | Dash to Dock | `ClickAction`, taskbar |

**Check before publishing.**
- `RemoteWindows.swift` was written in this project from the known token layout (pid, 0, `coco`, window id). The layout is a fact and can't be copyrighted.
- `WindowPreview.swift` and `WindowSwitcher.swift` need the same look. Confirm they were never pasted from AltTab or DockDoor. If any part was, rewrite it.
- Private API names (`_AXUIElementCreateWithRemoteToken`, `CGSHWCaptureWindowList`, `SLS…`) are fine to declare yourself.

---

## 6. Live checks still to do by hand

Computer use couldn't drive Dockman, so these need a person at the Mac. Each one takes a minute or two.

1. Drag a file onto an app icon: does it open in that app?
2. Drag a file onto a folder item: does it move or copy?
3. Pin 60 or more items: does the Dock shrink to fit, or run off the screen?
4. Open a folder with 500 or more files: does the stack scroll, and is it quick?
5. Turn VoiceOver on and move through the Dock with ⌃F3 and the arrow keys.
6. Turn on Reduce Motion, then Reduce Transparency: does the Dock follow?
7. Close the lid with an external display attached, then sleep and wake, then unplug and replug the docking station. Is each Dock still on the right display?
8. Force-quit Dockman (`kill -9`): the macOS Dock stays hidden until Dockman starts again. Check that the next launch brings it back as the user had it.
9. Open ⌥Tab right after launching an app: does its window show?
10. Hover a minimised window and a window on another desktop: is there a preview?
11. Hold ⌥ in an app's context menu: does Quit become Force Quit?
12. Switch to dark mode and change the accent colour: does the Dock follow?

---

## 7. Sources

- Products researched: the macOS Dock and its `defaults` keys, DockDoor and DockDoor Pro, ActiveDock 2, uBar, ExtraDock, HyperDock, Lawand Taskbar, boringBar, Dockey, Dockside, cDock, DockFlow; the Windows 11 taskbar, Winstep Nexus, ObjectDock, RocketDock, StartAllBack, ExplorerPatcher; Dash to Dock, KDE Plasma, Latte, Plank, Cairo-Dock.
- Open-source repos: details checked with `gh api` on 8 December 2026. Source was read for DockDoor, AltTab, Rectangle, KeyboardShortcuts, dockutil, LaunchAtLogin-Modern, Plank and Dash to Dock.
- Dockman: this branch, `feature/dock-modes-ui-upgrade`, uncommitted.

---

## 8. P0 status (8 December, later)

| P0 item | Status |
|---|---|
| Developer ID signing and notarisation | Script ready: set `DOCKMAN_SIGN_ID` and `DOCKMAN_NOTARY_PROFILE`. Needs an Apple Developer ID certificate, which this Mac doesn't have yet. |
| Remove by dragging off the Dock | Done. Drop more than 40 points from the Dock where nothing takes it; the cursor shows the puff, and a locked Dock keeps the item. |
| Restore the macOS Dock straight after a crash | Done. A small watcher restores it within about 2 s. Tested live with `kill -9`. |
| VoiceOver, Reduce Motion, Reduce Transparency | Reduce Motion and Reduce Transparency were already honoured in code. VoiceOver still needs a hands-on pass (§6.5). |
| Display matching after sleep or docking | Still needs a hands-on test (§6.7). |
| Shrink to fit | Done. Icons shrink (to 16 points at the smallest) when pinned items would run off the display. |
| Secrets and licence scan | gitleaks: no leaks. `build-log.txt` holds personal paths and is now in `.gitignore`. No AltTab or DockDoor code found by name; `WindowPreview.swift` and `WindowSwitcher.swift` still need a read-through. |

## 9. P1 status (8 December, later)

| P1 item | Status |
|---|---|
| Intellihide | Done. Settings ▸ Behavior ▸ Hide: Always, When a window touches it, When the front app's window touches it, When a full-size window touches it. Checked on app switches and every 0.5 s, only while such a Dock exists. |
| Pressure to reveal | Done. "Push against the edge to show": about 60 points of push past the edge. |
| Separate hide delay | Done, 0–2 s (was fixed at 0.45 s). |
| Open at Login | Done, in Options. Goes through System Events, so macOS asks once for Automation permission. |
| Show All Windows | Done, through the Dock's private App Exposé call. Hidden if that call isn't there. |
| Assign to Desktop | Not doable: moving another app's windows between desktops needs System Integrity Protection off (yabai's approach). Left out. |
| Show in Finder, ⌥ Force Quit | Were already there. |
| Eject | Done. The Trash menu lists drives to eject, and dropping a drive on the Trash ejects it instead of binning it. |
| Downloads progress | Done, as a percentage badge on the Downloads folder, from the same progress feed Finder uses. |
| Attention bounce | Not doable: no public way to see another app asking for attention. Left out. |
| Per-app accessibility limits | Done. An app that times out is skipped for 30 s, doubling up to 5 min; one timely reply clears it. |
| Scheduled Focus | Not done. The Focus database is protected by Full Disk Access, so the schedule format couldn't be checked on this Mac. **Also: Dockman's existing Focus filter only works when Dockman has Full Disk Access.** Settings should say so. |
| Changeable shortcuts | Done. Settings ▸ General ▸ Keyboard has a recorder for Search, Navigate docks and Switch windows (Esc cancels, Delete turns one off, Reset brings back the default). It refuses clashes with Dockman's own shortcuts and says when another app holds one. Written in-house rather than with KeyboardShortcuts, so the switcher's hold-to-keep-open stays on one registration path. The per-Dock ⌃⌥1–9 stay a digit picker. |
| Sparkle updates | Not started: needs a place to host updates and a signing key. |

Needs trying by hand: each Hide mode with a window dragged over the Dock, pressure reveal on a two-display setup, Open at Login on an app, Show All Windows, ejecting a USB drive both ways, and a Safari download into Downloads.

---

## 10. P2 status (8 December, later)

| P2 item | Status |
|---|---|
| Magnification curve (how many neighbours grow) | Done. Settings ▸ Appearance ▸ Magnification Spread, 1–4 icons. |
| Middle-click an app | Done. New window (File ▸ New Window or the nearest "New…"), hide, quit or nothing. A closed app just opens. |
| One dot per window | Done, opt-in. Up to three dots, read from the window server (no permission). |
| Hidden apps dimmed | Done. An app hidden with ⌘H draws at 45%. |
| Recent documents | Done. An app's right-click menu lists up to 10 recent documents, read from the list macOS keeps for its own Dock. Needs Full Disk Access; without it the list is empty. |
| Launch by position | Done, opt-in. ⌃⌘1–9 open the 1st–9th icon of the Dock under the pointer. |
| Scripting | `dockman://open?dock=Name&item=N` (asks first, like other links) and `dockman://search` (no prompt). |
| Diagnostics | Menu-bar ▸ Copy Diagnostics: versions, permissions, displays and Dock settings, with no file paths, safe to paste in an issue. |
| Hide for maximised windows | Done in P1 (Hide ▸ "When a window is maximised"). |
| Theme gallery | One-click themes already existed; a shared gallery needs hosting. Not started. |
| Search in Settings, translations, live video previews | Not started. |

---

## 11. P3 status (8 December, later)

| P3 item | Status |
|---|---|
| Reveal from a corner | Done. Settings ▸ Hide ▸ Reveal from Corner. The Dock stays up for 1.5 s while the pointer travels from the corner to it. |
| Move & resize a window from the Dock | Done. Right-click an app ▸ Move & Resize Window: halves, maximise, centre, next display. Acts on the app's main window, not a palette, and on the display holding most of the window. |
| Live window previews | Done. Previews refresh once a second, at most four tiles per tick, and close if the icon under them goes away. |

Fixed after review: middle-click "New window" now finds the ⌘N item in any language and never presses a submenu; snapping finds the right copy of an app when two share a bundle id; recent documents stop resolving bookmarks once they have ten; the right-edge corner no longer fires on the next display's first column.

Left for later: snapped windows can still go under Dockman's own Dock (only the macOS Dock and menu bar are avoided); live refresh asks the window server for the window list each tick instead of caching it.

---

## 12. P4 status (8 December, later)

| P4 item | Status |
|---|---|
| Live Calendar and Clock icons | Done. Calendar shows today's date, Clock an analog face; one shared minute timer, only while a Clock icon is on a Dock. A custom icon still wins. |
| Custom labels | Done. Right-click ▸ Rename… now works on pinned files and folders too (apps already had it); undoable. |
| Profile switch | Done. New "Profile" widget: click for the same Profiles menu as the menu bar; hover shows the active profile. |
| Open Apps stack | Done, opt-in per Dock. Unpinned running apps collapse into one icon with a count; ⌥ while choosing hides instead. |
| How previews open | Done. Settings ▸ Window Previews Open: On Hover, Long Press (0.5 s) or ⌥-Click. |
| Show Desktop | Done. New widget: hides every app with a window; the next click brings back exactly those. |

Fixed after review: a Dock item this version can't read (e.g. a widget from a newer Dockman) is now kept in config.json and written back where it was, instead of being deleted on the next save; long press no longer swallows slow clicks or press-pause-drag; VoiceOver's press opens the app even in ⌥-Click mode; Show Desktop ignores the app switches macOS makes while hiding; Rename finds the item again if the Dock changed while the dialog was open.

---

## 13. P5 status (8 December, later)

| P5 item | Status |
|---|---|
| Launchpad-style grid | Done. "Applications" widget or menu bar ▸ Applications Grid: full-screen grid with search, pages, arrows/Return/Esc, swipe or scroll to change page. |
| Quicklinks | Done. Right-click any item ▸ Add Quicklink After…: a web link with {query}; clicking asks for the text. |
| Pin an app twice | Done. Right-click an app ▸ Add Another Copy…, with its own arguments (e.g. a Chrome profile). A second click brings back the copy it started. |
| File Actions tile | Done. Drop files for Share, Compress, Copy Path, Open With, Reveal in Finder, Move to Trash. |
| Suggested shortcuts | Done. Settings ▸ General ▸ App Shortcuts, with up to 3 suggestions for your most-used apps once Dockman has seen 20 app switches. Counts stay on this Mac. |

Fixed after review: an app copy with arguments that came from an imported Dock now asks before it runs and shows the full command (copies made on this Mac, or approved once, don't ask); app shortcuts that macOS refuses now say so in Settings; Compress stages files on their own disk and no longer fails on two files with the same name; non-file drops on the File Actions tile no longer get pinned; Share windows open in front.

---

## 14. P6 status (8 December, later)

| P6 item | Status |
|---|---|
| Smart badges | Done, on by default per Dock. A hung app gets an orange "not responding" mark; Calendar (and a running Zoom/Teams/Webex/FaceTime when the event links to it) gets a countdown when a meeting starts within 10 minutes, if Calendar access was already granted. "Update ready" skipped: no public signal. |
| Show Only When | Done. Right-click an item ▸ Show Only When: On Battery, On Power Adapter, VPN Connected, In a Meeting. Every item's menu lists hidden items to bring back. Wi-Fi network skipped: needs Location access on macOS 14+. |
| System Stats widget | Done. CPU and memory bars on the tile; click for network rates and Activity Monitor. Sleeps while the Dock is hidden. |
| Attach when touched | Done. A Dock floating above the edge slides flush and squares its corners when a window reaches it. |
| Now Playing | Dropped: needs Apple's private MediaRemote framework, locked since macOS 15.4. |

Fixed after review: desktops count as "on power"; a removed item's condition goes with it; two copies of one app keep separate conditions; "In a Meeting" without Calendar access shows the item instead of hiding it; the condition, hung-app, window and stats checks now run only when something uses them and much less often (energy).

---

## 15. P7 status (8 December, later)

| P7 item | Status |
|---|---|
| Icon swipes and pinch | Done, per Dock (Settings ▸ Docks ▸ Extras). Two-finger swipe up on an app shows its windows, down hides it, pinch closes the preview. Follows the trackpad's natural-scrolling setting. Three- and four-finger gestures skipped: private MultitouchSupport. |
| Edge file tray | Done. Push the pointer against a chosen screen edge to slide out a shelf of files; drop files on it to keep them, drag them out to use them. Settings ▸ General ▸ File Tray. |
| Modifier double taps | Done. Settings ▸ General: double-tap ⌘, ⌥, ⌃ or ⇧ to show/hide all Docks, open Search, the Applications grid or the radial menu. |
| Radial menu | Done. A ring of the first 8 apps of the Dock under the pointer, opened by a shortcut or a double tap. |

Fixed before review: hiding all Docks with a double tap is now undone at the next launch, so quitting while they're hidden can't leave the Mac with no Dock.

Fixed after review: left/right icon swipes went the wrong way; the tray could stay on screen after a drop, and could slide over a Dockman Dock on the same edge; Clear on the tray could delete real files in the Shelf folder (it now removes only its links); temporary files (screenshot thumbnails, some browser drags) are copied instead of linked, so they don't vanish; ⌘Tab or a Dockman shortcut no longer counts as a double tap; double taps ask for Accessibility when first set, and start working once it's granted; turning a Dock on or off by hand clears it from the "hidden by double tap" list; Settings warns that fn and Control double taps can also start macOS Dictation.

---

## 16. P8 status (8 December, later)

| P8 item | Status |
|---|---|
| Desktop switcher | Done. "Desktops" widget: shows the current desktop number for its display; click lists that display's desktops with window counts and switches on choice (⌃N if that shortcut is on, else ⌃←/⌃→ steps). Needs Accessibility to switch. |
| Send window to desktop N | Done, by the only route left. Apple's direct call (SLSMoveWindowsToManagedSpace) was tested on macOS 27.2 and silently does nothing for other apps' windows, so Dockman holds the window's title bar, switches desktop, and lets go. Right-click an app or a window preview ▸ Move Window to Desktop. |
| Drag a preview to a desktop | Not done: the menu above covers it; dragging onto the Desktops tile is left for later. |
| Restore layouts when a display reconnects | Done, off by default (Settings ▸ General). Window positions are saved every 45 s while 2+ displays are attached and put back 2 s after a known arrangement returns. |
| Stash windows at the edge | Done. Right-click an app ▸ Stash Window leaves a 12 pt sliver at the nearer free edge; clicking the app brings it back. All stashed windows come back when Dockman quits. |

Fixed after review: Move Window to Desktop now checks the right window is under the pointer before it presses (else it beeps), switches to the window's own desktop first, ticks the window's desktop rather than the current one, runs one move at a time, ignores real mouse motion while it holds the window, always lets go (also on quit and after a timeout), and waits for held modifier keys; the Desktops widget and the move share one shortcut reader and use arrow steps whenever several displays have their own desktops; the Desktops menu opens instantly with cached counts. Saved layouts merge instead of replacing, drop saves that finished after a display change, match windows by window ID first, and age out after 7 days. Unstash returns windows to a connected display, forgets closed windows and quit apps, and skips frozen apps.

---

## 17. P9 status (8 December, later)

| P9 item | Status |
|---|---|
| Snap layouts with drop zones | Done, off by default. Drag a window to the top of a screen and hold for 0.3 s: halves, thirds, quarters and 2/3 + 1/3 appear; drop on one to snap. Esc cancels. |
| Avoid Dock overlap | Done. Snapped windows (menu and zones) stay clear of any showing, non-auto-hiding Dockman Dock. |
| Resize tiled windows together | Done, off by default. Dragging the shared edge of two side-by-side or stacked windows moves the neighbour's edge too; stops at 200×150. |
| Dim background windows | Done, off by default (Settings or the menu bar). Everything behind the front window darkens, 5–70 %, optionally on other displays too. Nothing runs while it's off. |
| Browser tabs in previews | Done, off by default. Safari, Chrome, Brave, Edge, Arc and Chromium list each window's tabs in the preview; click one to switch to it. macOS asks for Automation once per browser. |

Fixed after review: dimming no longer darkens the document behind its own Save sheet or a dropdown, and pauses while the screen sleeps or is locked; snapped windows sit flush against the visible Dock (not its magnification space) and ignore Docks on other desktops; snapping a frozen app's window can't freeze the Docks; the snap picker follows the window under the pointer (⌘-drag works) and opens just below the top edge so it doesn't fight macOS's Mission Control drag; linked resize matches the neighbour by window ID and skips minimized windows; reading tabs can't relaunch a browser that just quit.

---

## 18. P10 status (8 December, later)

| P10 item | Status |
|---|---|
| Settings sync | Done, off by default. Pick a synced folder (iCloud Drive, Dropbox…); Docks, profiles, per-app settings and shortcuts sync, each Mac keeps its own display bindings, mode and login item. Newest wins; the replaced copy is backed up (last 5) and the apply can be undone. |
| Preview cost in Diagnostics | Done. Settings ▸ General ▸ Window Previews: Dockman's memory and CPU, kept window images and their size, Clear Preview Cache. Measures only while shown. |
| Share a window | Done. Right-click a window preview ▸ Copy Window Image / Share Window Image… / Open in Claude or ChatGPT (if installed). Nothing goes over the network; needs the Screen Recording permission previews already use. |
| User scripts on events | Done, off by default. Executables in the Scripts folder named after an event (appLaunched, displaysChanged, wake…) run with DOCKMAN_* variables, a 10 s limit, 4 at once, and a capped log. Only files the user owns and only from that folder. |
| Notch shelf | Done, off by default. Hover the notch (or drag files to it) to open a black panel with the file shelf, time, battery and next event. Optional hotspot on displays without a notch. |

Fixed after review: settings sync can no longer let a new Mac's defaults overwrite another Mac's Docks (a first sync takes the folder copy, a copy with no Docks is refused, the folder file is backed up before every write); Macs are told apart by an ID, not their name, so two "MacBook Pro"s don't loop; only shared settings leave the Mac; sync recovers from a moved folder or says why it stopped; it waits while you're editing and has a "Restore Previous Settings" button. Scripts that start background children are stopped as a whole group at the 10 s limit. Shared window images go to a private per-share folder that is cleared at the next share and at launch. The notch shelf no longer covers or takes clicks from menu-bar icons beside the notch, its stand-in hotspot matches the menu bar height, and it reads the calendar and drag pasteboard far less often.

---

## 19. On-screen round 1 (8 December)

Used live on the built-in display: hover, previews, right-click menu, Settings, search, theme gallery.

Fixed:
- **Dock ran off both screen edges** when the running and recent apps filled the room, because the pinned Downloads and Trash after them were added anyway. The running-apps zone now leaves room for the items after it; extra recents drop off, as in the macOS Dock.
- **Preview stayed open behind the right-click menu.** It now closes when the menu opens.

Added in this round: settings search (sidebar field; finds sections by title and row labels), a theme gallery (15 swatches; the current look is outlined), and dragging a window preview onto the Desktops widget to move the window.

Rating after this round: 8.5 / 10. Not yet tried live: moving windows to a desktop, snap layouts, tiled resize, dimming, the edge tray and the notch shelf. Window thumbnails show the app icon until Screen Recording is allowed.

## 20. Round 2: self-test harness (8 December)

`./scripts/selftest.sh` runs `dockman --selftest build/selftest`: 44 logic checks and 21 off-screen pictures in about 3 s, with no window on screen, no focus taken and the macOS Dock untouched. `SelfTestTests` runs the same checks under `swift test`.

Live on screen this round: background dimming works (30 % haze under the front window on both displays; stays off for a full-screen front window).

Fixed from the pictures: the notch shelf showed one file before scrolling (now about four); the tray's Clear button looked disabled because the tray never becomes key; the Keyboard hint copy was hard to read.

Rating: 9.5 / 10. What still needs a live pass with the Mac to myself: snap layouts, linked resize, moving a window to a desktop (menu and drag), dropping files on the tray and the notch.

## 21. Round 3: live drag pass (8 December)

Tried on the laptop display with real windows and synthetic mouse drags:
- Snap layouts: holding a window at the top shows the picker; dropping on the left and right halves snapped two windows side by side (756 pt each).
- Linked resize: dragging their shared edge 140 pt resized both together, no gap.
- File tray: dragging a document to the outer right edge slid the tray in; the drop parked it; moving away hid the tray.
- Notch shelf: opens on hover and on a file drag over the notch; the drop parked the file without a duplicate; it closes when the pointer leaves.

Fixed: in the notch shelf the first click on a row's remove button (and Clear) did nothing, because the panel never activates and the buttons ignored the first click. Tray and shelf buttons and rows now act on the first click.

Not tried live: moving a window to another desktop. The laptop display has one desktop, and adding one would change the user's setup; the move path is unit-tested and the drag-to-Desktops mapping is in the self-test.

Rating: 10 / 10 for everything that could be exercised on this Mac.
