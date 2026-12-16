# Bear Shot

A lightweight menu-bar screenshot app for macOS 14 or later (Apple silicon and Intel).

## Install

1. Download **BearShot-x.y.z.zip** from the [latest release](https://github.com/jchebert1/BearShot/releases/latest)
   and double-click it to unzip.
2. Drag **Bear Shot.app** into your **Applications** folder.
3. Open it. Bear Shot isn't notarized by Apple, so the first time macOS says it can't verify the app.
   Click **Done**, then go to **System Settings › Privacy & Security**, scroll down, and click
   **Open Anyway** next to the Bear Shot message. Confirm once more. You only do this once.
4. Press **⇧⌘A** to take a screenshot. macOS asks for **Screen Recording** permission: turn Bear Shot on,
   then click **Reopen Bear Shot** (macOS applies the permission after a restart of the app).

Bear Shot lives in the menu bar (camera icon) and starts automatically at login. To remove it, quit it
from the menu bar and drag it from Applications to the Trash.


### Updating from SnapMark

Bear Shot used to be called SnapMark. Install Bear Shot as above; the first time it opens it moves your
screenshots and history to the new folders and moves the old SnapMark.app to the Trash. Your shortcuts,
settings and Screen Recording permission carry over.

macOS doesn't let the renamed app take over SnapMark's login item, so one manual step remains to keep it
starting at login: in **System Settings › General › Login Items**, select **SnapMark**, click **−**, then
turn on **Launch Bear Shot at login** in Bear Shot's Settings.

## Use it

| Action | How |
|---|---|
| Capture an area | **⇧⌘A** (changeable), or menu-bar icon › Capture Area. The screen freezes and a pixel loupe follows the pointer. Drag to select; **arrow keys** move the pointer exactly 1 px (⇧ = 10 px); **Space** switches to window mode; **Esc** cancels. |
| Capture a window / full screen | Menu-bar icon › Capture Window / Capture Full Screen |
| See every screenshot | **⇧⌘H** (changeable), menu-bar icon › Screenshot History…, or open Bear Shot from Applications |
| Change a shortcut | Settings › Keyboard: click the shortcut, then press 2–3 keys (1–2 modifiers + a key) |

Every capture is **copied to the clipboard** immediately. The editor opens after each capture
(you can turn that off in Settings). There is only ever one editor window: a new capture, or another
screenshot opened from History, replaces what it shows (your edits to the previous one are saved). Any mark you add **replaces the clipboard** with the marked-up image
about 0.3 s later, so you can just paste.

### Editor tools (single-key shortcuts)

| Key | Tool |
|---|---|
| V | Select / move. Drag corner dots to resize; ⌫ deletes; arrow keys nudge |
| A | Arrow (hold ⇧ to snap to 45°) |
| R | Box (⇧ = square) |
| O | Circle (⇧ = perfect circle) |
| H | Highlighter |
| T | Text: click, type, Return to finish (⌥Return for a new line). Double-click text to edit it |
| P | Pixelate, to hide sensitive info |
| C | Crop. "Undo crop" in the toolbar restores the full image |

Colors: 8 swatches plus a custom color picker. The **size slider** (1–24 pt) sets line thickness;
text and pixelate block size grow with it.
Picking a color or size while a mark is selected changes that mark.
If the window is too narrow for the whole toolbar, use the ‹ › buttons at its edges (or scroll sideways)
to reach the hidden tools; Copy and Done always stay visible. ⌘Z / ⇧⌘Z undo and redo.
⇧⌘S saves a copy anywhere.

### Zoom and the pixel loupe

- Zoom with a trackpad pinch, ⌘-scroll, ⌘+ / ⌘−, or the zoom menu in the toolbar.
  ⌘0 = actual size, ⌘9 = fit to window. Zoom ranges from 10% to 3200%.
- When zoomed in, scroll or hold **Space** and drag to move around.
- At high zoom, pixels show with hard edges, and a pixel grid appears from about 1400%.
- **L** (or the ⌖ toolbar button) shows a loupe beside the pointer: 17 × 17 magnified pixels, the exact
  pixel position, and its hex color. It is always on for Crop, which snaps to whole pixels.

### Image quality

Captures are never compressed or scaled down. Area and full-screen captures read every physical pixel
of the display (2× on Retina) in its own color space (Display P3 where supported), and are saved as
lossless PNG with the matching DPI, so they paste at the right size. Marked-up versions are also
rendered at full resolution as lossless PNG.

### Where files go

- `~/Pictures/Bear Shot/`: the final images (marked-up versions overwrite these).
- `~/Library/Application Support/Bear Shot/`: untouched originals plus edit data, so marks stay editable later.

Deleting a screenshot in History moves its image to the Trash.

## First run

1. macOS asks for **Screen Recording** permission. Turn on Bear Shot in
   System Settings › Privacy & Security › Screen & System Audio Recording, then quit and reopen Bear Shot.
2. Bear Shot adds itself as a login item, so it starts with your Mac. Toggle this in Settings.

## Build from source

Needs only the Xcode Command Line Tools (`xcode-select --install`).

```bash
./build.sh
```

This compiles in release mode (build files go in `~/Library/Caches/BearShot-build`, outside OneDrive),
bundles and signs `Bear Shot.app`, installs it to `/Applications` and launches it.

Signing uses a self-signed certificate, **SnapMark Local Signing**, in your login keychain
(create it once with `Scripts/make-signing-cert.sh`). Every build is signed with the same certificate,
so macOS keeps Bear Shot's Screen Recording permission across rebuilds. Without the certificate,
`build.sh` falls back to ad-hoc signing, and macOS then asks for the permission again after each rebuild.
To remove the certificate later, delete "SnapMark Local Signing" in Keychain Access.

`./build.sh --package` builds a universal app (Apple silicon + Intel) and zips it for a release,
without installing it. The zip is written to `~/Library/Caches/BearShot-build/dist/`.

Developer hooks: `BearShot --render-test in.png out.png` renders every tool onto an image.
`BearShot --overlay-test in.png prefix` renders the capture screen's hover and drag states.
`BearShot --capture-test out.png` captures each display and prints its size and color space.
`BearShot --open image.png` opens a file in the editor.
