# Interface

How Ultra Mac applies Apple's
[Human Interface Guidelines](https://developer.apple.com/design/human-interface-guidelines)
on macOS.

| Surface | Rule applied |
| --- | --- |
| Menu bar | Clicking the icon opens a menu, not a popover. Commands show their shortcuts; related ones sit in submenus. The icon can be hidden (Settings, or ⌘-drag it out); opening the app again brings the window back. |
| App menus | While a window is open: the standard Ultra Mac, File, Edit, View, Window and Help menus, so ⌘C, ⌘V, ⌘W and ⌘, work. |
| Settings | A separate window on ⌘, with toolbar panes (General, Permissions), titled after the pane, reopening on the last one. |
| Main window | System title bar and toolbar. A sidebar with one row per feature; a feature with several pages, such as Dictation, switches them inside its panel. Search fields in the toolbar. |
| Features | Every feature, Dictation included, is treated alike: one sidebar row and one entry in the menu bar menu. All Features reads like an app store: a large title, a section per category, and two-column cells with an app-style icon, name, summary and a Get or Open pill. Hairline dividers separate rows. |
| Pages | Grouped forms with standard controls, system colors and text styles. A feature's switch, settings, shortcuts, then removal. A feature's Overview is a header (icon, title, status, switch) over titled cards (setup, practice, stats); stat tiles stack at large text sizes, and the cards dim while the feature is off. |
| Lists | Per-row commands in a More menu and the context menu. The dictionary is a two-column table. |
| Alerts | Destructive actions ask first; the destructive button is never the default. |
| Permissions | Asked for when a feature or a button needs them, never at launch. |
| Writing | Title-style capitals for menus, buttons and headings; sentence-style for setting names. An ellipsis means more is needed before anything happens. |
| Dynamic Island | Opening gives optional two-part trackpad feedback. Hover starts the first tap on entry. Switching pages gives none. Brief notices appear ahead of playback. Reduce Motion keeps the equaliser still. Reduce Transparency makes the background opaque. |
| Dictation navigation | The page picker uses a menu in narrow windows and a segmented toolbar control when space permits. Permission actions include the permission name in their accessibility labels. |
| Recorder | Tinted Liquid Glass on macOS 26 and later, darkened for contrast. Honors Reduce Motion, Reduce Transparency and Increase Contrast, and announces messages to VoiceOver. |
| Clipboard | A list with a preview of the selected item beside it. Single click selects; Return or double-click pastes; Shift-Return pastes plain text. Keyboard: arrows move, ⌘1–9 paste a row, ⌘F searches, Tab cycles the type filters, ⌘P pins and ⌘⌫ deletes. Per-row commands in a More menu and the context menu. |
| Emoji picker | A borderless overlay that does not activate Ultra Mac and closes when it loses the keyboard. A large search header with a back button and category menu, eight tiles a row, and two floating footer capsules (selection; Paste to the front app, GIFs, Actions). Frequently Used first. Single click selects; Return or double-click pastes. Keyboard: arrows move in the grid, Tab cycles categories, ⌘C copies, ⇧⌘C copies the name, ⌘K shows actions, ⌘I asks Apple Intelligence. The same commands are in the context menu. Suggestions arrive in their own section and never block typing. ⌘2 or the footer button (⌘1 goes back; ⌃⌥, from anywhere) shows a GIF grid with the same keys; its search placeholder reads "Search KLIPY"; ⌘K: Paste, Copy GIF, Copy GIF Link. |
| Style editor | Preview on the left, inspector on the right (backdrop, size, frame, shadow, corners). Copy (⌘C) copies the picture, Save… (⌘S) writes it to a file, Done (Return) closes. Save as New Style…, Rename… and Delete… sit in the inspector; Delete asks first. |
| Writing panel | Opened by ⌃⌥G (check) or ⌃⌥R (rewrite) on the selected text, with a Check and Rewrite tab. Return replaces the text in the front app, ⌘C copies it, ⌘1/⌘2 switch tabs, numbers apply a suggestion (check) or choose a tone (rewrite), ⌥⌘F runs Fix All, Escape closes. Arrows and Tab move between issues. A rewrite is always shown first and never applied without a button. |
| Underlines | Click-through squiggles (red spelling, green grammar) drawn over the front app, hidden while scrolling or typing and back after a pause. The suggestion card appears when the caret enters a flagged word and never takes the keyboard, so the app being typed in keeps its caret. |
| Cleaner | A sidebar section with eight pages, ⌘1–⌘8: Checkup, Cleanup, Protection, Performance, Applications, Clutter, Disk Analyzer and Settings. Checkup runs one scan across five areas and shows a card per area that has findings; each card opens its page. Area pages use a hero header, grouped native lists and a selection bar with Review. Protection is labelled not an antivirus. Disk Analyzer is a sunburst or treemap with hidden and purgeable space shown apart. Motion and accessibility follow the Cleaner redesign spec (§1.6–1.7). Scans only read. Nothing is removed without a review list; removal moves items to the Trash with Undo, except items already in the Trash, which ask first. Memory is shown, never "freed". |
| Optimise a Folder | A sheet from the Optimiser page. Estimate is a dry run. Files are replaced only when smaller; originals go to a backup folder unless turned off; results are listed per file. |
| Look | One set of values in `Sources/UltraMacCore/UI/Look.swift`, used by every custom surface. Corner radii: 6 for rows, keys and chips, 10 for tiles and cards, 13 for app-style icons, 20 for floating panels. Lists take the system selection color; tiles and cards take an accent tint with a 2-point outline when chosen. Red means spelling or an error, green means grammar. Type uses text styles, never fixed sizes. A new surface takes these values rather than its own numbers. |

Feature-specific surfaces that are their own thing, such as Poke's pointer,
the clothesline and Lid Fold's effect, keep their look; their menus are
standard ones.

`scripts/build.sh` records the SDK the app was built with. Without that,
macOS draws it in its pre-macOS 26 style.

## Accessibility verification, 15 December 2026

The interactive checks used macOS Accessibility actions and the accessibility
tree of an isolated development build. The checks covered the following paths.

- **Dictation** — All six pages were selectable at 1120 × 760. At 760 × 510
  the original segmented control disappeared. The revised window exposed a
  Page menu, and the two setup buttons identified Microphone and Accessibility
  separately.
- **Dynamic Island** — The accessibility press action opened and closed the
  Island. Home, Apps and Customise were reachable. The Haptics toggle exposed
  its state and retained the selection across close and reopen. A model test
  verifies one feedback sequence per opening and none on tab changes.
- **Optimiser** — The batch sheet opened and closed. The Images switch
  reported its changed state. Estimate and Optimise were disabled before
  folder selection. No user files were processed in this check.
- **Other navigation** — The main sidebar reached Clipboard History,
  Screenshots and all eight Cleaner pages. This was a navigation check only.

The checks did not verify spoken VoiceOver output, every keyboard traversal,
the physical sensation on a trackpad, or the full set of display preferences.
For manual testing, repeat opening the Island with hover, click, swipe and the
shortcut on a Force Touch trackpad. Confirm tab selection gives no additional
pulse. Check spoken labels with VoiceOver and revisit the panels with Reduce
Motion, Reduce Transparency and Increase Contrast enabled.
