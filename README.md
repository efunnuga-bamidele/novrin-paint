# Novrin Paint

Painting on the Mac, from an empty canvas: natural brushes, layers and pen pressure.

- **Brushes that feel real:** pencils, ink pen, broad nib, marker, round and flat brush whose paint runs out, dry brush, watercolour with darker edges, oil that mixes with what is there, palette knife, airbrush, chalk, smudge and rubber. A pen gives pressure, tilt and turning; with a mouse the speed of the hand takes the place of pressure. Change any brush and keep it as your own.
- **Canvas** up to 8,000 × 8,000 dots. Zoom, turn and mirror the view. Five papers whose grain the brushes feel.
- **Layers** with groups, strength, 17 ways to blend, masks, clipping, and a lock for clear parts.
- **Choose** by box, ellipse, lasso or colour. **Move, scale, turn and bend.** Fill and gradient.
- **Guides:** straight line, circle, perspective with one to three points. **Mirrors:** left and right, top and bottom, or around a point.
- **Colour:** wheel, sliders, own palettes, last colours, eyedropper, and a place to mix. Blue and yellow give green there, as with real paint.
- **Undo** of up to 500 steps, and a **playback** of how the picture was painted, also as a film.
- **Export** as PNG, JPEG, TIFF, HEIC, PDF, and PSD with layers. Pictures come in as layers. Printing.

To change photos, use Novrin Studio. For plans and sketches without an edge, use Novrin Board.

## Your paintings

- While you paint, the app writes a safety copy every few seconds, also in the middle of a long stroke. After a crash the painting opens again by itself.
- A painting that you leave without saving stays on the first page until you save or delete it.
- A saved file is written completely and read back before it takes the place of the old one.
- When something else has changed the file, the app asks before it saves over it.
- A file that is damaged, or from a newer version, is never changed. The app can read what is left of a damaged one as a new painting.
- When memory or the disk gets short, the app says so.

Files end in `.npaint` and keep everything but the undo steps. The format is described in [docs/design.md](docs/design.md).

## Keys

| Key | Does |
|---|---|
| B E I | brush, rubber, eyedropper |
| G D | fill, gradient |
| M O L W | choose by box, ellipse, lasso, colour |
| V C U H | move, cut the canvas, guides, hand |
| [ ] | smaller and larger brush |
| 1 to 9, 0 | strength of the brush, 10 to 90 %, full |
| X | change the two colours over |
| ⇧ and click | straight line from the end of the last stroke |
| ⌥ | take a colour while painting |
| Space and pull | move the view |
| ⌘+ ⌘− ⌘0 ⌘1 | zoom in, zoom out, real size, whole painting |
| ⇧⌘N ⌘G ⌘J ⌘E | new layer, group, duplicate, merge down |
| ⌘D, Esc | choose nothing |
| ⌘Z and ⇧⌘Z | undo, redo |
| ⌘S ⇧⌘E ⌘P | save, export, print |

## Limits

- One painting is open at a time. Undo is forgotten when you leave it.
- Up to 200 layers; 40 on a canvas of 8,000 × 8,000 dots.
- It does not read PSD files, and writes them with 8 bits for each colour.
- A large painting needs room: about 1 GB on the disk for 20 full layers of 8,000 × 8,000 dots, often more.
- It has been tried on one Mac with Apple silicon, with invented pen movements. It has not been tried with a real drawing tablet, a real printer or on other Macs yet. It does not run on Intel.

## Privacy

It never uses the internet and needs no password. Safety copies, brushes and palettes stay in `~/Library/Application Support/Novrin Paint`.

## Install

Needs macOS 14 or later and Apple silicon. The app is not signed with a paid Apple account, so macOS blocks it the first time. Try to open it once, then choose **Open Anyway** in System Settings, Privacy & Security.

## Build

- `macos/Sources/PaintCore`: brushes, layers, undo, files and exports, without the window.
- `macos/Sources/NovrinPaint`: the app. It uses `novrin-kit`, which must be in the folder next to this one.

```bash
cd macos && swift test
```

```bash
macos/package.sh
```

The app and the disk image are then in `macos/dist`. The tests work only with invented paintings in temporary folders.

For trying things out, in a debug build only:

| Setting | Does |
|---|---|
| `NOVRIN_DATA=<folder>` | keeps everything there |
| `NOVRIN_DEMO=1` | shows an invented painting in a folder of its own |
| `NOVRIN_SNAPSHOT=<file.png>` | draws the window into a file and quits; the scenes are listed in `Demo.swift`, `NOVRIN_SIZE` is `1400x900` or `smallest`, `NOVRIN_LOOK` is `light` or `dark` |
| `NOVRIN_SELFTEST=<empty folder>` | drives the app with an invented pen, keys, menu and buttons, and ends with code 0 when all was right. `NOVRIN_PART` 1 to 4 runs only that part; `NOVRIN_MEASURE=1` measures the speed instead |
| `NOVRIN_BUDGET=<MB>` | as on a Mac with less memory |
