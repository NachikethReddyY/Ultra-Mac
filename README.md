# Ultra Mac

One menu bar icon that is a hub for lots of small, fun Mac mini-apps.
Click the icon for a menu of their commands; **Open Ultra Mac** shows the
window where you set them up, and **Settings…** (⌘,) holds login, menu bar
and permission settings. Install only the features you want. The interface
follows Apple's [Human Interface Guidelines](docs/INTERFACE.md).

## Build and run

On macOS 15 or later with the Swift toolchain, run:

```sh
./scripts/build.sh
open build/UltraMac.app
```

For repeat builds that should keep the macOS Accessibility grant, set
`CODESIGN_IDENTITY` to a stable signing identity (for example, a local
signing certificate). The default ad-hoc identity (`-`) changes the app's
code identity across rebuilds, so macOS may require granting Accessibility
again.

Install and enable **Dictation** from **Features** to type by voice: hold
**fn/🌐**, speak, and let go, or press it twice to talk hands-free. Several
keys can work at once: fn/🌐 on the built-in keyboard, a right ⌘, ⌥ or ⌃, or a
spare key such as F13 on another keyboard. Each key can dictate normally,
dictate in a chosen style, or edit the selected text by voice. Speech is
recognised on the Mac (Parakeet or Apple speech), cleaned up by Apple
Intelligence, and styled per app. Dictation's Overview lists anything still to
set up; set **Press 🌐 key to → Do Nothing** in Keyboard settings. See
[docs/DICTATION.md](docs/DICTATION.md).

**Dynamic Island** gives a two-part trackpad pulse on supported Macs. With hover
enabled, the first tap occurs on entering the notch and the second on opening. Change **Trackpad feedback when opening** on its feature page or
**Haptics** in Customise. Short notification sounds, including WhatsApp Web
alerts, are filtered from Now Playing.

Turn on Poke from the menu bar's **Features** menu. Press **⌃⌥P** to toggle
the pointer overlay or **⌃⌥T** to toggle Presentation Mode. To change Poke
settings, open Ultra Mac and select Poke in the sidebar.

Install and enable **Wallpaper** from **Features** to browse installed macOS
still images and import your own. Choose Fill, Fit, or Span across connected
displays, and use the slideshow or assign shortcuts for the next and previous
wallpapers. Install and enable **Lid Fold** from **Features** to animate the
built-in screen on a MacBook with a supported lid-angle sensor. Lid Fold keeps
the fold at the current angle and reverses it when the lid opens. Set your
normal viewing angle on the Lid Fold page.

**Clipboard History** keeps what you copy. Press **⌘⇧V** to open it. A single
click selects an item and shows its preview; Return or a double-click pastes
it, and Shift-Return pastes plain text. ⌘1–9 paste a row by number. Its More
menu and right-click menu hold the same commands.

Install and enable **Emoji & Symbols** from **Features**. Press **⌃⌥.** to
search emoji and Unicode symbols (arrows, math, currency, ⌘⌥⇧…) by name or
slang. Return pastes into the front app and keeps your clipboard. ⌘K shows more
actions. When nothing matches, Apple Intelligence (macOS 26 or later) suggests a
few emoji, best first.

The picker floats over whichever app you are in, on any Space, and closes
when you click elsewhere. Press **⌘2** in it (⌘1 goes back), or **⌃⌥,** from
anywhere, to search GIFs from
[KLIPY](https://klipy.com). Save your own free key on the **Emoji & Symbols**
page first ([get one](https://partner.klipy.com/)); until then nothing is sent.
Only what you type in GIF mode goes to KLIPY, and a test key allows 100
requests an hour. Return pastes the GIF and keeps your clipboard; ⌘C copies it
and ⇧⌘C copies its link.

Install and enable **Spelling & Grammar** from **Features**, then allow
Accessibility on its page. It underlines spelling mistakes (red) and grammar
mistakes (green) as you type, in apps that expose their text, and clicking a
word shows suggestions you can apply with one click. Select text and press
**⌃⌥G** to check it, or **⌃⌥R** to rewrite it with Apple Intelligence (macOS 26
or later). Nothing you check or rewrite leaves the Mac.

**Screenshots** can copy text or QR codes from any part of the screen: press
**⌃⌥⇧T** for Capture Text, in any language Vision supports. **Style
Screenshots…** in the Screenshots menu opens the style editor for one or more
files. A style adds a backdrop, padding, a window, browser, phone, tablet or
laptop frame, and a size preset. Choose an automatic style in the editor to
style each new capture as it is taken. Styles also work from Terminal, and a
shell script (such as Shortcuts' Run Shell Script action or a Folder Action)
can call the same command:

```sh
build/UltraMac.app/Contents/MacOS/UltraMac --style "Clean" --output ~/Desktop shot.png
```

Options: `--output` (a file or folder), `--format png|jpeg`, `--width <px>`,
and `--combine` (put every input into one picture). Give `--style` no name to
use the automatic style, or the first built-in style when none is set.

**Optimiser** shrinks images that land in folders you add, in the background,
through a bounded queue so a large drop does not stall the Mac. When it starts
again it catches up on files that arrived in the last week, but never before
you added the folder. Its page shows the files it has optimised, bytes saved
per day and per folder, and the biggest win. Optimised images replace the
originals, and no copy is kept. Watched folders skip multi-frame images.

**Optimise a Folder** scans a folder on demand. Changing file types refreshes
the selection. Estimate previews potential savings. Batch runs keep backups
by default. Restore Originals checks the backup and the optimised content
before replacing a file. Older backups without fingerprints can restore a
missing file but will leave an existing file alone.

## Permissions

| Feature | macOS permission |
| --- | --- |
| Dictation | Microphone, Accessibility |
| Spelling & Grammar | Accessibility |
| Screenshots | Screen Recording |
| Poke | None |
| Presentation Mode | Accessibility |
| Lid Fold | Screen Recording |

Nothing is asked for at launch. **Settings → Permissions** shows each one
and asks when you press its button.

To use Presentation Mode, allow Ultra Mac in **System Settings → Privacy &
Security → Accessibility**. Share your entire screen instead of a single
window so viewers can see the pointer overlay.

## Status

The menu bar shell, module enablement, Poke settings, pointer overlay,
tap sound and Presentation Mode are built. Screenshot styling, Capture Text,
the clipboard panel and the Optimiser queue are built too. On-screen
appearance, live hotkeys, event capture, audio and screen sharing still need
manual verification. Launch at login is planned. See
[docs/DESIGN.md](docs/DESIGN.md).
