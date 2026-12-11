# Interface

How Ultra Mac applies Apple's
[Human Interface Guidelines](https://developer.apple.com/design/human-interface-guidelines)
on macOS.

| Surface | Rule applied |
| --- | --- |
| Menu bar | Clicking the icon opens a menu, not a popover. Commands show their shortcuts; related ones sit in submenus. The icon can be hidden (Settings, or ⌘-drag it out); opening the app again brings the window back. |
| App menus | While a window is open: the standard Ultra Mac, File, Edit, View, Window and Help menus, so ⌘C, ⌘V, ⌘W and ⌘, work. |
| Settings | A separate window on ⌘, with toolbar panes (General, Permissions), titled after the pane, reopening on the last one. |
| Main window | System title bar and toolbar, laid out like System Settings. A sidebar with one row per feature, each with a small colored icon tile; a feature with several pages, such as Dictation, switches them with a segmented control in the toolbar. Search fields in the toolbar. A page's main command (Run Checkup, Refresh) is the toolbar's primary action. |
| Features | Every feature, Dictation included, is treated alike: one sidebar row and one entry in the menu bar menu. All Features is a grouped form: a pane header, a section per category, and a row per feature with its icon, name, summary and a capsule Get or Open button. |
| Pages | Grouped forms with standard controls, system colors and text styles. Every feature page opens with a pane header (`PaneHeader`: icon tile, name, summary, status, on/off switch), then settings, shortcuts and removal. Dictation's Overview is the same form: header, setup steps, practice, stats and audio file; stat tiles stack at large text sizes, and sections are disabled while the feature is off. |
| Empty and progress states | `ContentUnavailableView` for empty, intro and no-results states. Progress uses the system's progress bar or spinner, never custom rings. Window content does not fade or lift in. |
| Lists | Per-row commands in a More menu and the context menu. The dictionary is a two-column table. |
| Alerts | Destructive actions ask first; the destructive button is never the default. |
| Permissions | Asked for when a feature or a button needs them, never at launch. |
| Writing | Title-style capitals for menus, buttons and headings; sentence-style for setting names. An ellipsis means more is needed before anything happens. |
| Recorder | Tinted Liquid Glass on macOS 26 and later, darkened for contrast. Honors Reduce Motion, Reduce Transparency and Increase Contrast, and announces messages to VoiceOver. |
| Clipboard | A list with a preview of the selected item beside it. Single click selects; Return or double-click pastes; Shift-Return pastes plain text. Keyboard: arrows move, ⌘1–9 paste a row, ⌘F searches, Tab cycles the type filters, ⌘P pins and ⌘⌫ deletes. Per-row commands in a More menu and the context menu. |
| Emoji picker | A borderless overlay that does not activate Ultra Mac and closes when it loses the keyboard. A large search header with a back button and category menu, eight tiles a row, and two floating footer capsules (selection; Paste to the front app, GIFs, Actions). Frequently Used first. Single click selects; Return or double-click pastes. Keyboard: arrows move in the grid, Tab cycles categories, ⌘C copies, ⇧⌘C copies the name, ⌘K shows actions, ⌘I asks Apple Intelligence. The same commands are in the context menu. Suggestions arrive in their own section and never block typing. ⌘2 or the footer button (⌘1 goes back; ⌃⌥, from anywhere) shows a GIF grid with the same keys; its search placeholder reads "Search KLIPY"; ⌘K: Paste, Copy GIF, Copy GIF Link. |
| Style editor | Preview on the left, inspector on the right (backdrop, size, frame, shadow, corners). Copy (⌘C) copies the picture, Save… (⌘S) writes it to a file, Done (Return) closes. Save as New Style…, Rename… and Delete… sit in the inspector; Delete asks first. |
| Writing panel | Opened by ⌃⌥G (check) or ⌃⌥R (rewrite) on the selected text, with a Check and Rewrite tab. Return replaces the text in the front app, ⌘C copies it, ⌘1/⌘2 switch tabs, numbers apply a suggestion (check) or choose a tone (rewrite), ⌥⌘F runs Fix All, Escape closes. Arrows and Tab move between issues. A rewrite is always shown first and never applied without a button. |
| Underlines | Click-through squiggles (red spelling, green grammar) drawn over the front app, hidden while scrolling or typing and back after a pause. The suggestion card appears when the caret enters a flagged word and never takes the keyboard, so the app being typed in keeps its caret. |
| Cleaner | A sidebar section with eight pages, ⌘1–⌘8: Checkup, Cleanup, Protection, Performance, Applications, Clutter, Disk Analyzer and Settings. Checkup runs one scan across five areas and shows a grouped card per area that has findings; each card opens its page. Area pages open with a header box (area icon, headline number, caption), then grouped lists and a selection bar with Review. Run, Run Again and Stop sit in the toolbar. Protection is labelled not an antivirus. Disk Analyzer is a sunburst or treemap with hidden and purgeable space shown apart. No decorative gradients, glass cards or hover lifts. Scans only read. Nothing is removed without a review list; removal moves items to the Trash with Undo, except items already in the Trash, which ask first. Memory is shown, never "freed". |
| Optimise a Folder | A sheet from the Optimiser page. Estimate is a dry run. Files are replaced only when smaller; originals go to a backup folder unless turned off; results are listed per file. |
| Look | One set of values in `Sources/UltraMacCore/UI/Look.swift`, used by every custom surface. Corner radii: 6 for rows, keys and chips, 10 for tiles and cards, 20 for floating panels; icon tiles (`FeatureIcon`) scale theirs to about 22% of their side. Icon sizes: 20 in the sidebar, 24 in rows, 40 in cells, 48 in pane headers, 64 in empty states. Color is for meaning (icons, status), not decoration. Lists take the system selection color; tiles and cards take an accent tint with a 2-point outline when chosen. Red means spelling or an error, green means grammar. Type uses text styles, never fixed sizes. A new surface takes these values rather than its own numbers. |

Feature-specific surfaces that are their own thing, such as Poke's pointer,
the clothesline and Lid Fold's effect, keep their look; their menus are
standard ones.

`scripts/build.sh` records the SDK the app was built with. Without that,
macOS draws it in its pre-macOS 26 style.
