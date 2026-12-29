# Novrin Paint for Mac: first version

Painting from nothing: natural brushes, layers, pen pressure. Photos are the work of Novrin Studio, plans that of Novrin Board.

## Safety rules

These come before every feature. When a rule and a feature disagree, the feature goes.

1. **A crash loses at most a few seconds.** Everything that changes is written into a working copy in the app's own folder two seconds after the last change, and at least every five seconds while painting goes on, also in the middle of a long stroke. After a crash the app opens it again by itself.
2. **Saving writes a new file beside the old one, reads it back completely, and only then swaps them**, in one step.
3. **A file that is damaged or from a newer version is never overwritten.** Of a damaged one the app offers to open what can still be read, as a new painting without a file.
4. **A file that something else has changed since it was opened or saved is not overwritten without a yes.** The app compares file number, size and time before each save.
5. **Dots that were painted are never changed again.** A tile (below) is only replaced by another tile. So undo, saving and exporting beside the painting cannot mix two states.
6. **When something of the picture cannot be read back from the disk, saving over the user's file stops.** An incomplete picture never takes the place of a complete one.
7. **Memory has a limit.** What is over it goes to the disk. When that is not possible, the app says so, and refuses large steps before the Mac gets into trouble.
8. **Files from strangers have limits on size and on work**, checked before anything is unpacked.
9. **No network.**

## Dots

- **Tiles** of 128 × 128 dots. An empty tile takes no room. A filled area shares one tile.
- **Each dot is four 16-bit floating numbers**: red, green, blue, already multiplied with the cover, and the cover. That is 8 bytes a dot, and at least 2,048 steps for each colour. Eight bits would show bands after a few soft strokes.
- **Colours are kept and blended on the eye's scale** (the curve of sRGB), as in other painting programs, so blend modes look as expected and a PSD looks the same elsewhere. A painting is either **standard (sRGB)** or **wide (Display P3)**; that is chosen at the start and written into every export.
- Masks and the selection have one number for each dot.
- What lies outside the canvas is always empty.

## Memory and the working copy

All tiles belong to one **store**. It writes each new tile, packed, into files in the working folder (`Work/<number>/tiles-….log`, 128 MB each). A tile that is written may be thrown out of memory and is read again when it is needed; those not used for the longest time go first. The limit in memory is a quarter of the Mac's memory, between 1 and 6 GB. One large job can make more than that: when tiles take a quarter more than the limit, whoever makes or loads the next one waits until older ones are on the disk.

The working copy is these files and one small file, `state`, that says which tile lies where. The small file is replaced in one step, after the tiles are on the disk. Files in which nothing is used any more are deleted; files that are mostly unused are packed together.

Packing: the four numbers apart, the difference to the neighbour, high and low bytes apart, then LZ4. It is exact.

When writing fails (disk full), the painting stays in memory, the app says so and tries again. When what cannot be put away is more than half of the Mac's memory, it warns; above 70 % it refuses new layers and strokes until there is room.

**Undo** keeps whole pictures: a list of tiles for each layer. Because tiles never change, a step costs only the tiles that are new in it. It holds up to 500 steps and at most 8 GB of dots before packing, or a quarter of the free disk; the oldest go first. Undo is forgotten when the painting is closed.

All large work (filling, moving, turning, export, saving) runs beside the window, one job after the other; strokes have a queue of their own. A stroke that begins while a job runs is painted when the job is done.

## How brushes work

The hand gives places with time, pressure, tilt and turn. A mouse has no pressure: there the speed is used, slow is firm, fast is light. **Steadying** lets the brush follow the hand with a delay (up to 0.25 s), and catches up at the end. The places become a smooth curve, and the curve becomes **steps** with even distances. Steps depend only on the places, not on when the window asks for them: the same stroke gives the same dots, always. Chance (bristles, scatter) comes from a number made from the first place of the stroke.

| Way | Brushes | What happens |
|---|---|---|
| Distance | ink pen, marker, watercolour | For each dot, how deep it lies inside the stroke. From it come sharp edges (ink), an even see-through layer (marker), or a dark rim and a light middle with an uneven edge (watercolour) |
| Flow | pencil, chalk, airbrush, rubber | Each step adds a little. The height of the paper decides where pencil and chalk catch |
| Bristles | round, flat, dry brush, oil | 40 to 260 bristles, each with its own place, width, paint and colour. Each draws its own line. Paint runs out along the way, then only the high places of the paper take it. Oil bristles take up what lies on the canvas and mix it; light falls on the ridges |
| Smudge | smudge | The brush carries a patch of the picture along |

A stroke is first collected by itself and then laid onto the layer as a whole, so it does not become darker where it crosses itself (except where flow should add up). Watercolour and marker multiply with what lies below on the same layer.

**Mixing** in oil and in the mixing area does not take the average of red, green and blue, which would make grey of blue and yellow. The colour is spread over eight bands of light with soft borders, and the bands are mixed like pigments (weighted geometric mean). Blue and yellow give green.

Every brush has: size, strength, flow, hardness, shape and angle, grain, scatter, how long the paint lasts, taking up, bristles, relief, rim, steadying, and how much pressure, tilt and speed change size and flow. A changed brush can be saved as an own one.

**Paper**: smooth, drawing paper, watercolour paper, canvas, laid. Made in code, 512 × 512 dots that repeat without a seam, spread evenly from 0 to 1. The size can be changed. It guides the brushes and can be shown as a light relief.

## Straight lines, guides, symmetry

⇧ makes a straight line from the last stroke's end or from the press. Guides change the places before the brush sees them: **line** (all strokes run parallel to it), **circle** (around its middle), **perspective** (one to three vanishing points; the first dots of a stroke choose one). **Symmetry** paints each step several times: mirrored left and right, top and bottom, both, or turned 2 to 16 times, also with mirroring. One stroke with its copies is one step of undo.

## Layers

A tree of layers and groups. They are blended with each other first, and the result is laid on the paper. So a layer set to multiply darkens the layers below it, not the paper, and an export without paper looks the same.

Each layer has a name, eye, strength, blend mode, a lock, clipping to the layer below, and can have a mask. Paint layers can lock their clear parts. A group is blended by itself first, then laid down as one.

Blending is that of the W3C and PDF rules: normal, multiply, darken, colour burn, screen, lighten, colour dodge, add, overlay, soft light, hard light, difference, exclusion, hue, saturation, colour, luminosity. Clipped layers are blended onto their base first and keep its cover.

## Choosing, moving, filling

Box, ellipse, lasso, and colour (joined or everywhere, with a tolerance); each new, added, or taken away; soft edge; turned around. Brushes, filling and clearing keep to it. Move, scale, turn, pull the corners, or bend with a net of 3 × 3 handles: the source is kept until the end, so many small changes do not blur it more than one. A move by whole dots is exact. While pulling, a quick picture is shown; the exact one follows when the hand rests.

Fill: joined area of similar colour, on the layer or on everything visible, grown by one dot so that no rim stays. Gradient: line or circle, from the colour to the second one or to clear.

## Document `.npaint`

One file. All numbers little endian.

```
"NOVRINPAINT\n" · version (4 bytes) = 1
records: kind (4 bytes) · packing (4) · length (4) · CRC-32 (4) · content
    TILE  one tile: 0 as it is, 1 packed as above, 2 one value for all dots
    LIST  the tiles of one layer, mask or selection: number of the file (4), length (4), place (8) for each; 0 is empty
    BLOB  pictures of the playback (JPEG)
    INFO  JSON: size, colour space, paper, layers, guides, playback, each with the place of its LIST
end: place of INFO (8) · its whole length (4) · CRC-32 of these 12 bytes (4) · "NPAINTED"
```

The `state` of the working copy has the same form; its lists point into the tile files (file number above 0). A higher version is refused. Numbers out of range are brought into it; numbers that are none become 0; every step the app allows gives a file that it can read.

**When parts of the disk cannot be read.** A lost part is counted, and from then on nothing is saved over a file. The number of lost parts is kept in the working copy too, so painting over them and starting again does not hide it. “Save the Rest…” reads everything once, names how many parts are missing, asks for a place, and is a yes for that one file and that number. Exporting and printing ask as well. A save belongs to the painting it was asked for: if another one was opened while it waited, nothing is written. A painting that comes back from the working copy with missing parts is a new painting: it no longer knows its file, so it cannot replace the complete one. While the dots are still in memory, a bad place on the disk is no loss: they are written again somewhere else. Saves run one after the other. A kept painting that another copy of the app has open is not deleted.

**Limits**: canvas 8 to 8,000 dots on a side. Up to 200 layers, and for large canvases fewer: 160,000 tiles if all were full (40 layers at 8,000 × 8,000; a mask counts as a quarter). Groups up to 8 deep. File up to 40 GB, INFO up to 16 MB. Names up to 200 letters. These hold in the app and when reading.

## Export and import

- PNG (8 or 16 bits), TIFF (16), HEIC and JPEG (quality; clear becomes white in JPEG), PDF (one page). With the profile sRGB or Display P3. No personal data.
- **PSD** with layers: 8 bits, groups, masks, clipping, blend modes, names, and the finished picture. Paper relief is not in it. What the reader needs is checked with macOS' own reader and with a strict reader in the tests.
- Pictures come in as a new layer, at most as large as the canvas, up to 200 MB and 100 million dots. The first picture of a file is used.
- Printing: fits the page.

## Playback

After each step the finished picture is kept small (at most 960 dots, JPEG; taken from what the screen shows, so it costs next to nothing), up to 240 pictures and 25 MB together. When there are more, every second one is dropped and from then on only every second step is kept. So it stays under about 25 MB, however long the work takes. It can be played in the app, and exported as a film (H.264).

## Window

Tools at the left, brushes beside them, the canvas in the middle, colour and layers at the right, the settings of the tool above the canvas. The window is dark like the family; the ground around the canvas is a quiet grey that follows light and dark, because colours beside a painting change how it looks.

The canvas is drawn by Metal from one texture for each step of zoom; only tiles that changed and can be seen are blended again, on all cores. At rest nothing runs.

When the window changes in the middle of a stroke (a line of warning, another size), the place of the hand is still counted as at the start of the stroke, so the line does not jump.

**One painting at a time.** The first page shows new, open, the paintings that are kept in the app, and the last files. Leaving a painting never asks: what is not in a file stays in the app until it is saved or deleted there. When a file is opened that has such changes, the app asks which of the two is meant. At the next start the last painting opens by itself. If that should ever stop the app, the start after it shows the first page.

## Measured

On an M1 Max, 8,000 × 8,000 dots, 20 layers that are painted all over, a pen that sends 200 places a second for two seconds across the whole window.

| | 6 GB for tiles (this Mac) | 2 GB (a Mac with 8 GB) |
|---|---|---|
| The window's answer to the pen, 99 of 100 | under 10 ms | under 9 ms |
| Paint finished after the pen went up, whole painting seen | 0.05 to 0.9 s | 0.06 to 0.65 s |
| The same, zoomed in | 0.04 to 0.12 s | 0.03 to 0.11 s |
| Memory of the app after ten strokes | 6.8 GB | 2.2 GB |
| Undo | 0.05 s | 0.05 s |
| Saving | 0.5 s | 0.6 s |
| At rest | 0.2 % of one core | 0.3 % |

One pencil run had single answers of 30 to 55 ms. The strokes are 300 points to each side in two seconds, so with the whole painting in view they cross about 3,000 to 8,000 dots; brushes were 40 to 1,500 dots wide. The painting was made of colour gradients, which pack well: 600 MB on the disk. A real painting takes more.

## Parts

`PaintCore` (no window, tested) and `NovrinPaint` (the app, on NovrinKit and NovrinUI).

## Later

- Effects and filters, text, vector shapes, selection by painting.
- Pass-through groups. PSD import. 16-bit PSD.
- Brushes from pictures; brush files to pass on.
- CMYK, HDR.
- Several paintings side by side. Animation.
- Windows, Linux, Android.
