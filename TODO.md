# TODO

Feature notes, taken down on 2026-12-04. These are **what is wanted**, not
build plans. Each item gets its own plan later. "Today:" says what the repo
already has (from a quick look at the source, not tested).

## Goal

Build my own free versions of the paid Mac apps I would otherwise buy, all
inside Ultra Mac: no subscriptions, no watermarks. Own code and artwork (or
properly licensed), not copies of theirs.

Full feature lists for every app to replace: [docs/APPS.md](docs/APPS.md).

## Improve what exists

### Screenshot styling (like Shareshot)
In priority order:
- [x] Backdrop: gradient, solid, wallpaper or blurred background, with
  padding, rounded corners and shadow.
- [x] Size presets: square, 16:9, social sizes, custom.
- [x] Saved styles: apply my usual look in one click, or automatically after
  capture.
- [x] Window and browser frames.
- [x] Device frames for iPhone, iPad and MacBook (check artwork licences).
  Drawn in our own code and named Phone, Tablet and Laptop.
- [x] Several screenshots in one image.
- [ ] Shortcuts actions, so folder automations can style screenshots.
  Command-line `--style` mode instead; App Intents needs Xcode's metadata step, deferred.
- [x] Export as PNG or JPEG at any output size.
- Today: the editor has annotations, background removal, sensitive-text
  hiding and scrolling capture. Styling is built: the style editor (Style
  Screenshots…, or an automatic style after capture), backdrops, frames,
  size presets, and `--style` on the command line.
- Reference:
  <https://www.macstories.net/reviews/shareshot-1-0-pixel-perfect-screenshots-beautifully-presented/>

### Dictation pill: more glass
- [x] A stronger glassy effect on the pill near the Dock.
- Today: `Dictation/UI/DictationHUD.swift` uses tinted Liquid Glass where
  available, on a dark surface. Not yet checked on screen over bright and
  dark backgrounds.

### Dictation key: multiple keys and layers
- [x] More than one trigger for dictation, with multi-layer support.
- [ ] Per keyboard: fn/🌐 on the built-in keyboard; on the mechanical
  keyboard (different layout, no fn/🌐), a spare key that macOS does nothing
  with. Not done: picking a keyboard by device needs Input Monitoring; several keys work instead.

### Screenshot OCR
- [x] OCR for screenshots. Needed a lot.
- Today: Capture Text (⌃⌥⇧T) copies text and QR codes from any region, in any
  language Vision supports. The clothesline's and the editor's Copy Text use
  the same path (`Screenshot/TextRecognizer.swift`, `Screenshot/OCRText.swift`).
  Not yet checked on screen.

### Better clipboard manager
- [x] Better designed clipboard manager.
- Today: a list with a preview beside it, thumbnails, type filters, search,
  pins, ⌘1–9 paste, and plain-text paste with Shift-Return (`Clipboard/`).
  Not yet checked on screen.

### Optimiser
- [x] Faster, smarter, automated; it should just work in the background.
- [x] Statistics that show it is doing work and how much it saves.
- Today: files go through a bounded background queue
  (`Optimiser/Service/OptimiserQueue.swift`), it catches up on files from the
  last week after it was off, and its page shows statistics
  (`Optimiser/Dashboard/OptimiserStats.swift`, `SavingsSummary.swift`).
- Today: folder batch mode (`Optimiser/Batch/`, `Optimiser/UI/OptimiserBatchView.swift`).
  Optimise a Folder on the Optimiser page estimates (a dry run) or optimises
  images, PDFs, videos, archives and JSON/SVG on demand, replaces only smaller
  results, keeps backups unless turned off, and can restore the originals.

### Emoji and symbol search
- [x] Extremely fast emoji search.
- [x] If nothing matches, use AI to suggest the closest emoji I can use.
- [x] Take inspiration from the picker in my screenshot (looks like
  Raycast's; dictated as "Wake", confirm): search field at the top, category
  filter, Frequently Used row, large grid, Return pastes into the front app,
  ⌘K for more actions.
- Idea: show normal matches instantly as I type, and run the on-device model
  (Foundation Models) only when they come up empty or I ask, so typing never
  waits on AI.
- [x] Unicode symbol search (arrows, math, currency, technical).
- [ ] Skin-tone choice.
- Today: `Sources/UltraMacCore/Emoji/` contains the picker and Unicode data;
  `scripts/generate-emoji-data.sh` regenerates the bundled catalog. Not yet
  checked on screen.

### GIF search
- [x] GIF search in the same picker as emoji search.
- Today: ⌘2 in the emoji picker searches KLIPY with your own free key
  (`Emoji/GIF/`). Not yet checked on screen or with a real key.

### Spelling and grammar checker (Grammarly across the Mac)
- [x] Check spelling and grammar as I type or on selected text, in any app.
- [x] Like Grammarly, system-wide: underline mistakes, suggest fixes, apply
  with one click, and offer rewrites for clarity and tone.
- Today: `Sources/UltraMacCore/Writing/`. Not yet checked on screen.
- [ ] Underlines in Electron apps without Accessibility, Google Docs and
  terminals (needs an OCR fallback).

## Files and automation

### Cut and paste files with ⌘X
- [ ] ⌘X cuts files in Finder and ⌘V moves them to the new place.
- [ ] ⌘X in text fields (such as renaming) keeps cutting text as normal.

### Disk space map
- [ ] File search that shows what is taking up space on my disk.
- [ ] Graphical circles view (like DaisyDisk's rings) to browse into folders
  and find the big things.

### Folder automations
- [ ] Point it at a specific folder (tag one folder) and act on it.
- [ ] Automatic renaming.
- [ ] Sort by my own rules; move into subfolders or other folders.
- [ ] Clean up Downloads: judge what is important, move things around, tidy,
  remove clutter.
- [ ] Understand files with Apple Intelligence / Foundation Models, OCR and
  file contents: work out what kind of document it is and categorise it.
- [ ] My own rules and a system prompt, e.g. "if it contains this, move it
  here".
- [ ] Statistics on what the automations did.

### Mac cleaner and app cleaner
- [x] "Clean my Mac": find junk files and remove them.
- [x] App cleaner.
- Today: `Cleaner/`, a user-space module with a sidebar section of eight
  pages (⌘1–⌘8): Checkup (one scan, a card per area with findings),
  Cleanup (junk by risk), Protection (not an antivirus), Performance
  (memory, startup items, maintenance), Applications (uninstaller with
  leftovers, updates, orphans), Clutter (large and old, duplicates,
  similar photos), Disk Analyzer (sunburst and treemap) and Settings.
  Removal always goes through `Cleaner/Safety/DeletionEngine.swift` after a
  review list: items move to the Trash with Undo. Not in v1: a privileged
  helper, `/Library` caches, system logs, shell commands (`brew`, `simctl`,
  Docker), disabling startup items, and "freed RAM" claims. Still to check by
  hand: scans with and without Full Disk Access, Review, Dry Run, Move to
  Trash, Undo, uninstalling a throwaway app, treemap keys and VoiceOver.

### DMG installer
- [ ] Opening a DMG shows a pop-up instead of the drag-to-Applications
  window.
- [ ] Press "Install app", authenticate (e.g. with Touch ID), done.
- [ ] Clean up after installing: delete the DMG. (Dictated as "delete the
  clipboard"; confirm.)

### Uninstaller
- [ ] Find every file that belongs to an app, hidden ones included.
- [ ] Let me choose what to keep and what to delete.
- [ ] Mainly to remove the junk and caches an app leaves behind.

### Stash / temp tray (like Dropover)
- [ ] Temporary tray to hold files and info, then move them wherever I want
  or send them to someone.

### Converter
- [ ] File converter.

### Homebrew updater
- [ ] Updater for Homebrew. (Dictated as "home to updater"; confirm.)

## Capture, audio and notes

### Meeting notes recorder (replace Granola)
- [ ] Record the whole meeting.
- [ ] Speaker detection: who is saying what.
- [ ] Screenshots of the app the meeting is in, taken during the meeting.
- [ ] Remove filler words.
- [ ] Generate meeting notes, and create things from those notes.

### Transcriber
- [ ] Transcription tool.

### Screen recorder
- [ ] High-quality screen recording with an editor.

### Notepad
- [ ] Notepad with built-in converter and calculator, like Numi and Raycast
  Notes.

### Searchable work timeline (like OpenHistory)
- [ ] Timeline of my work that I can search.
- References: <https://openhistory.sh>,
  <https://github.com/ztratar/openhistory>

## Windows, menu bar and screen

### Window switcher (Alt-Tab)
- [ ] Alt-Tab that shows the open windows of each app; hover an app to see
  and pick one of its windows.

### Window management
- [ ] Window management with custom dimensions.

### Monocle (focus blur)
- [ ] Blur everything but the window in use; shake the pointer to toggle.
- Reference: <https://trymonocle.app/>

### Menu bar hider (like Bartender)
- [ ] Hide menu bar items so it does not overflow.
- [ ] A second capsule under the menu bar showing the hidden items.

### Dynamic Island
- [ ] Calendar and upcoming events.
- [ ] Integrations with other things.
- [ ] Media controls.
- [ ] Possibly the system stats too.

### Menu bar calendar
- [ ] Mini calendar in the menu bar with the full calendar view.
- [ ] Quick list of what is on for a chosen day.
- [ ] Shares the calendar integration with the Dynamic Island.

### Volume mixer
- [ ] Separate volume per app, and per website that is playing.
- [ ] May live in the Dynamic Island.

### System stats (like Stats)
- [ ] Fans, temperatures, CPU, GPU, RAM and similar.
- [ ] Where it lives is open: its own menu bar icon, the Dynamic Island, or a
  tab in the Ultra Mac menu.

## Focus and system

### Screen time and blocking
- [ ] Time spent per screen/app, with analysis.
- [ ] Block distracting things.
- [ ] Pomodoro timers and focus sessions to work in.
- [ ] Manage screenshots from here too.

### Kill switch
- [ ] Menu bar button for the end of the day: one click quits all apps and
  background processes, ready to restart or shut down.

### Cleaning mode
- [ ] Black out the screen, or dim it very low.
- [ ] Lock input so the keyboard and trackpad can be wiped safely.
- [ ] Exit by a deliberate gesture, e.g. Escape 5 times, or chosen keys
  pressed a set number of times.

### Keep awake
- [ ] Lid closed, display asleep, Mac still running background work.

### Tweaks
- [ ] A section of toggles for commands I would otherwise keep looking up,
  e.g. instant Dock auto-hide and Dock animation speed.

## All features from the app lists

Everything these apps do, to be built into Ultra Mac. Overlaps between apps,
and with the sections above, get merged when each feature is planned. Links
and prices are in [docs/APPS.md](docs/APPS.md).

### From Calendar, notes, writing

#### Practical (calendar and reminders in the menu bar)

- [ ] Reads and writes macOS Calendar and Reminders across all accounts
- [ ] Menu bar: what is next, quick add (⌥⌘N), countdown to next meeting
- [ ] Natural-language add of events and reminders: durations, alerts,
      repeats, contacts and invites (@name), places with arrive/leave alerts
      (#place)
- [ ] Edit by typing the change, with a preview card
- [ ] Search (⌘F), keyboard navigation, undo
- [ ] Join button for Zoom, Meet, Teams (⌘J)
- [ ] Screenshot or image to event, read on device (incl. QR ticket link)
- [ ] Invitations: send, answer, undo
- [ ] Reminders: snooze, done, overdue stay in red
- [ ] Swipe actions, drag items to another day, right-click menu
- [ ] Calendar groups (⌘1–⌘9), optionally tied to a Focus
- [ ] Time zones: zone menu, per-event zones, city search
- [ ] Special days (birthdays, clock changes, holidays, solstices)
- [ ] Leave Time from Apple Maps travel time
- [ ] File attachments as iCloud Drive links; note/repeat indicators
- [ ] Shortcuts, Siri, widgets, accessibility options

#### Antinote (scratchpad)

- [ ] Temporary notes, swipe between them, auto-delete
- [ ] Plain text paste, checklists by keyword, link shortening
- [ ] Math, unit and currency/crypto conversion, reactive variables
- [ ] Sum, average, counts, reading ease, search
- [ ] Image to text, AutoPaste of everything copied
- [ ] Stopwatch, countdown, pomodoro
- [ ] Export to Apple Notes, Obsidian, Bear, txt, Markdown, PDF
- [ ] Global hotkey, Dock or menu bar, pin on top, over full screen
- [ ] Themes and theme maker, grid paper, custom shortcuts and keywords
- [ ] Raycast and Alfred, optional encrypted iCloud sync

#### Cotypist (autocomplete everywhere)

- [ ] Inline next-word suggestions in most apps; Tab accepts word or line
- [ ] On device and offline, learns your vocabulary, optional iCloud sync
- [ ] Typo correction, number-key picks, `:emoji` suggestions
- [ ] Works in terminals (AI coding agents), optional in code editors
- [ ] Battery saving settings, many languages

#### FluxMarkdown (Quick Look for Markdown)

- [ ] Mermaid, KaTeX, GFM tables/tasks/alerts, code highlighting
- [ ] Vega, Vega-Lite, Graphviz charts
- [ ] Table of contents, YAML frontmatter table, .tsv preview
- [ ] Export PDF and HTML, zoom, remembered position, themes

#### Textream (teleprompter)

- [ ] Word tracking by speech, auto-scroll, or voice-activated scroll
- [ ] Notch overlay, floating window or fullscreen; external display, Sidecar,
      mirroring
- [ ] Remote view in a browser by QR code, director mode
- [ ] Waveform, progress, tap a word to jump, fonts and colours
- [ ] PowerPoint notes import, multi-page script files
- [ ] Hidden from screen recordings and calls; multilingual

### From Meetings and dictation

#### Granola (meeting notes)

- [ ] AI notes from transcription that build on your typed notes
- [ ] Records computer audio, no bot; any meeting app, or in person
- [ ] Calendar sync, join notification, pre-meeting brief (paid)
- [ ] Action items, follow-up emails, project plan drafts
- [ ] Chat across meetings, shared folders, note templates
- [ ] Voice typing, multiple languages
- [ ] Integrations (Slack, Notion, HubSpot, Zapier…), MCP, API
- [ ] iPhone, Android, Watch, Windows; private by default

#### Handy (offline dictation)

- [ ] Shortcut, speak, text pasted; push-to-talk or toggle; custom shortcut
- [ ] Runs locally, menu bar indicator

#### TypeWhisper (dictation and transcription)

- [ ] System-wide dictation, file transcription
- [ ] Prompts/workflows, per-app profiles, history, dictionary, snippets
- [ ] Local models or cloud APIs

### From Screenshots and recording

#### CleanShot X

- [ ] Capture area, window, fullscreen, self-timer, scrolling
- [ ] Crosshair, magnifier, freeze screen, all-in-one mode with size lock
- [ ] Annotate: crop, pixelate, blur, 4 arrow styles, spotlight, counter,
      pencil, highlighter, shapes, line, text styles; combine images; editable
      project files; colour picker
- [ ] Background tool: 20 backgrounds, own images, presets, auto balance,
      aspect ratio, padding, alignment
- [ ] Quick access overlay after capture, drag and drop, restore closed
- [ ] Recording: MP4 or GIF, FPS/quality, mic and system audio, Do Not
      Disturb, click and keystroke display, camera, hide desktop clutter
- [ ] Video editor: smart zoom, cursor smoothing and styles, backgrounds,
      landscape/square/vertical, motion blur
- [ ] Pinned floating screenshots with opacity and lock
- [ ] OCR and QR reading, 30+ languages, on device
- [ ] Capture history (1 month)
- [ ] Cloud sharing: links, passwords, expiry, comments, transcripts, teams

#### Shottr

- [ ] Area, window, fullscreen, scrolling capture
- [ ] Text, drawing, highlighter, spotlight, arrows, shapes, steps, magnifier
- [ ] Backdrops with gradient, shadow, rounded corners
- [ ] Pixelate, blur, remove objects; OCR and QR
- [ ] Combine and overlay images, resize, rotate, pin
- [ ] Ruler, guides, zoom, colour picker (OKLCH, APCA contrast)
- [ ] Filename templates, hotkeys, URL API, Raycast/Alfred, S3 upload

### From Clipboard, files, compression

#### Paste (clipboard)

- [ ] Unlimited history, search with app and date filters
- [ ] Pinboards for snippets, links, colours, templates; shared boards
- [ ] Sync across Mac, iPhone, iPad
- [ ] Suggests the next paste with Apple Intelligence
- [ ] MCP access for AI tools; rules to ignore passwords and sensitive apps

#### MacPacker (archives)

- [ ] Browse archives as folders, Quick Look without extracting, nested
      archives
- [ ] 45 formats; create and edit ZIP/7z, split volumes, passwords (AES-256)
- [ ] Compress from Finder or by drop; drag files out

#### Clop (optimiser)

- [ ] Optimise copied images, screen recordings, audio, PDFs
- [ ] Video crop, GIF, speed, mute, encode
- [ ] Drop zone at the cursor, preset zones and pipelines, batch
- [ ] Convert to WebP, AVIF, HEIC/HEVC, AV1, JPEG XL, WebM; per-folder rules
- [ ] Fit under a target size, downscale/crop hotkeys, PDF crop
- [ ] Watched folders, CLI, MCP, Dropshare and shelf app integrations

#### Forel (folder automation)

- [ ] Watch folders; match name, extension, kind, size, tags, label, content
- [ ] Move, copy, rename, tag, label, trash, uncompress
- [ ] Text matching in documents and PDFs; scripts and Shortcuts
- [ ] Dry run, history, undo, menu bar status, local database
- [ ] OCR, import into Photos/Music/TV

#### Prefab (project templates)

- [ ] Folder structure and starter files as templates; import from a project
- [ ] Placeholders in names and contents (incl. Pages and Numbers)
- [ ] Create from Finder, menu bar or URL; run git, installs, editor
      afterwards
- [ ] Watched folders that rename, convert, resize, tag, sort; export
      templates

#### Folder Peek

- [ ] Folders in the menu bar, customisable, several in one item
- [ ] Open, preview, image/video dimensions, drag and drop
- [ ] Global shortcuts, open at pointer, open in a chosen app, Shortcuts

#### macUSB (bootable USB)

- [ ] Creates bootable drives; downloads macOS installers from Apple
- [ ] Checks Windows/Linux ISOs, splits large .wim files
- [ ] Windows setup bypass options, older-installer certificate workaround

### From Cleaning, system, all-in-one

#### Mole (cleaner)

- [x] Clean caches, leftovers, installers, system data, Trash, with review
- [ ] Cleanup of AI tool versions, caches, sessions, models
- [ ] App updates (App Store, Sparkle, Electron, Homebrew), startup items
- [x] Full uninstall with leftovers; maintenance tasks
- [x] Disk treemap with drill-down
- [ ] Live CPU, memory, GPU, disk, network, battery, thermals, fans, processes
- [ ] Menu bar HUD, camera/mic privacy check, clean-screen lock, keep screen
      on
- [ ] Fan control, Wi-Fi low latency, hide desktop icons, cut in Finder,
      display toggles, network speed test, charge protection

#### Vorssaint (all-in-one, closest to Ultra Mac)

- [ ] App switcher and Dock previews, Dock click actions, window layouts and
      snapping, quit app with last window
- [ ] Scroll inversion and smoothing, focus follows mouse, mouse buttons,
      middle click, key debounce, text snippets, Super key, ⌘Q/⌘W protection
- [ ] Clipboard history, plain paste, cut in Finder, shelf, clean URLs, DMG
      installer
- [ ] Per-app volume, output switching, device priority, mic mute
- [ ] Keep awake, brightness, XDR boost, Bluetooth off on sleep
- [ ] Quick panel and toggles, colour picker, screen OCR/QR, cleaning mode,
      media compression, cleaner, uninstaller, Homebrew and app updates,
      screenshot, camera preview, radial menu, scratchpad, command bar,
      recording, wallpaper, kill process, port manager
- [ ] Dynamic Island: music, calendar, notifications, timer, battery alerts,
      lyrics, downloads, AI agent usage, region watching
- [ ] System monitor and fan control

#### Amphetamine (keep awake)

- [ ] Sessions: indefinite, timed, until a time, while downloading or an app
      runs
- [ ] Control display sleep, screen saver, lid-closed sleep, lock, mouse
      movement
- [ ] Triggers: display, USB/Bluetooth, app, battery, power, network, VPN,
      audio output, drive, CPU, idle
- [ ] Lid-closed mode, keep drives awake, auto-end on low battery
- [ ] Hotkeys, AppleScript, menu bar icons and time, launch at login

### From Windows, Dock, input

#### DockDoor

- [ ] Dock hover shows all windows, incl. minimised and other Spaces
- [ ] Alt-Tab switcher with search; previews in Command-Tab
- [ ] Close/minimise from previews, trackpad gestures, window snapping
- [ ] Folder hover, music controls and lyrics, quick quit, filters,
      AppleScript

#### Monocle (focus blur)

- [ ] Blurs everything but the window in use; shake the pointer to toggle/peek
- [ ] Ambient or deep blur, tint, grain; app groups, ignored apps,
      multi-display, Stage Manager
- [ ] Auto-hide menu bar and Dock, shortcuts

#### Alcove (Dynamic Island)

- [ ] Notifications, live activities, swipe gestures, custom HUDs, lock screen
      widgets, fluid animation

#### Hyperkey

- [ ] Caps Lock or a modifier becomes ⌃⌥⌘⇧; or remap Caps Lock to another key
- [x] Ultra Mac already has a Hyper key module

#### MiddleClick

- [ ] Three-finger click or tap as middle click; finger count and tap tuning

#### LinearMouse

- [ ] Per-app, per-device, per-display profiles
- [ ] Separate scroll direction for mouse and trackpad
- [ ] Pointer speed and acceleration, button and scroll remapping

#### MacTap

- [ ] Knock on the laptop or desk (1–3 knocks) to run actions, per app
- [ ] Media, window, system, shortcut, shell and AppleScript actions

#### Headjust (posture)

- [ ] Tracks head position with supported AirPods/Beats; flow score, notch
      indicator, stillness reminder, history, on device

### From Droppy

#### Droppy (Dynamic Island, shelf and add-ons)

- [ ] Dynamic Island on any Mac, with or without a notch, also on external
      displays
- [ ] Notch shelf with widgets, customisation and Dynamic Glass look
- [ ] Command Center, Live Activities, Playing Next, Now Playing
- [ ] System HUDs
- [ ] File tray: drag in and out, zip/unzip, shrink photos and PDFs, pinned,
      tracked and glass folders
- [ ] Clipboard history: text, links, colours, code, images
- [ ] Lock screen: motion art, depth clock, word-by-word lyrics, queue
- [ ] Floating player in three sizes, swipe to skip, motion artwork
- [ ] Beam: send photos, files and text from phone to Mac, encrypted
- [ ] Cloud share links with size limits and 3-day expiry
- [ ] iPhone and Android companions with encrypted sync
- [ ] Pauses background work when locked or asleep; low battery mode
- [ ] 28 languages
- [ ] Add-ons that can be switched on or off, run only when on
- [ ] Add-ons, system: Cleaner, Audio Control, Notifications, Stay Awake,
      KeyWipe, Keys, Batteries, System Stats, Lid Fold,
      Camera
- [ ] Add-ons, productivity: Calendar, Meetings, Notes, Calculator, Pomodoro,
      Breather, Teleprompter, Quick Translate, Text Capture, Element Capture,
      Remove Background, Voice Transcribe, Emoji Picker, Magnify, Action Ring,
      DropClip
- [ ] Add-ons, windows and input: Window Snap, DockDoor, LiquidMouse, Mechey,
      Thaw, Fringe, Termi-Notch, Finder Services
- [ ] Add-ons, integrations: Agents, AI Stats, OpenRouter Usage, MCP, Plane
      Tasks, Things 3, Obsidian, Alfred Workflow, CleanMyMac, LocalSend,
      Spotify, Apple Music Controls, Kaset, Lyrics
- [ ] Add-ons, other: Weather, Thunderstorm, Stocks & Crypto, Sales, Xcode
      Builds, Devly, Pixpaw, Droppy Cloud

## Cleaner redesign

- [ ] Sidebar: Cleaner section with eight rows; ⌘1–⌘8 switch; section
      collapses and remembers; badges appear only after a scan; All Features →
      Open on Cleaner lands on Checkup with the row highlighted.
- [ ] Checkup: idle hero looks polished in Light and Dark Mode and with a
      different accent color; Run Checkup animates the ring and orb; areas tick
      off; cards appear staggered; only areas with findings get a card; the
      clean-areas line reads naturally; clicking a card opens its page; VoiceOver
      hears the finish announcement.
- [ ] Cleanup: grouped rows, no "Nothing found" tiles; the group checkbox shows a
      dash when partly selected and VoiceOver says "mixed"; Review → Dry Run →
      Move to Trash → Undo works; Empty Trash Items asks first.
- [ ] Protection: on a clean Mac shows "All Clear" with the not-an-antivirus
      note and the XProtect version; with a test plist placed in
      `~/Library/LaunchAgents` that points to `/tmp/x` it shows "Worth a Look",
      Move to Trash… works and Undo puts it back.
- [ ] Performance: numbers match Activity Monitor roughly (CPU, memory); Quit…
      asks first and the app quits politely; links open the right System
      Settings panes; nothing claims to free memory.
- [ ] Applications: at least one Sparkle app shows a correct status; an App
      Store app's "Update" opens its App Store page; turning off "Check for app
      updates online" makes everything "Unknown" with the reason; Uninstall…
      sheet works end to end on a throwaway app.
- [ ] Clutter: duplicates, similar images and large files are collapsible;
      "Select All but Newest" works; the last copy is never removable.
- [ ] Disk Analyzer: Home and Macintosh HD scans; sunburst and treemap both
      draw; hover, drill in/out, breadcrumb, ⌘[; protected items are locked;
      capacity bar shows Scanned / Hidden / Purgeable / Free and totals match
      Finder's Get Info within a few GB; Review and Remove… removes and the map
      rescans.
- [ ] Accessibility pass: Reduce Motion (no tilt, no drift, opacity-only
      transitions), Reduce Transparency (no blur/glass, solid cards), Increase
      Contrast (orb rims and card borders visible), VoiceOver through every
      page, Full Keyboard Access reaches every button.
- [ ] UI performance: with the Cleaner idle, Ultra Mac uses ~0 % CPU in
      Activity Monitor (no idle animation).

## Next step

Pick an order, then write a plan for each item.
