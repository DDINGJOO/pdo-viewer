# PDO Viewer

[한국어](README.md)

A free viewer that opens Pepakura Designer patterns (`.pdo`) directly on a Mac. No Wine or virtual machine needed.

## What it does

- **Shows the 3D model and the pattern side by side.** Click a part in one view to find it in the other.
- **Guides you through assembly.** Build patterns that came without instructions, one part at a time, from the inside to the outside. Edges that belong together have the same number and colour in 3D and in the pattern. The app remembers your place for each file.
- **Writes an assembly manual.** The same guide as a printable PDF: what to cut, what it becomes and where it goes, with a warning when something has to go inside before you close a piece.
- **Prints and saves PDFs at life size.** Output is always 1:1.
- Shows textures, mountain and valley folds, glue flaps and text placed on the pattern.

There is no editing. Files locked against editing by their author can be viewed, but the lock is not removed.

## Install

Requires macOS 13 or later.

1. Download `PDO-Viewer-version.zip` from [Releases](https://github.com/DDINGJOO/pdo-viewer/releases/latest) and unpack it.
2. Move `PDO Viewer.app` to your Applications folder.
3. The app is not notarized by Apple, so macOS blocks it the first time. Try to open it once, then click **Open Anyway** in **System Settings > Privacy & Security**.

After that, double-click a `.pdo` file or drop it on a window.

## Moving around the pattern

- **Move:** drag with the left button, use the wheel, or scroll with two fingers
- **Zoom:** use the magnifier buttons at the top right, press `⌘` `+` / `⌘` `-`, pinch, or hold `⌘` and turn the mouse wheel
- **See a whole page:** `⌘` `0`
- **Pick a part:** click it

Drag the 3D model to turn it. Zoom with the magnifier buttons, the mouse wheel or by pinching. If you see its back first, press the round arrow button; the app remembers the side for each file.

## Using the assembly guide

1. Choose **Assembly** at the top.
2. Find the part that is coloured in 3D in the pattern and cut it out. Its page is shown at the bottom.
3. Glue matching numbers together, then press `→` for the next step.
4. Turn on **Show whole model** to see where the part belongs on the finished model.
5. Click other parts as you like; your place is kept. **Return to step N** takes you back.

To have it on paper, press **Save assembly manual** at the top. This takes seconds for 250 parts and about a minute for more than 2,000.

Things to know:

- PDO files contain no building order. The order shown is a **suggestion**, worked out by measuring on the 3D model what lies inside and what covers it. Try the fit without glue first.
- The file does not say how groups without shared edges attach to each other. "Meets" and "goes inside" are measured 3D positions, nothing more.
- Large models are built one neighbourhood at a time, so now and then a part has to go into a place that is almost closed. The guide points this out in red.
- A part enclosed by several groups together comes at the right time, but there is no separate note telling you to put it inside.
- The file does not say which side is the front either, so the manual speaks of "one side" and "the other side".

## Supported files

| Format version | Made with | Status |
|---|---|---|
| 4 | Pepakura Designer 2 | Checked with 2 real patterns |
| 5 | Pepakura Designer 3 | Checked with 1 real pattern |
| 6 | Pepakura Designer 4 | Checked with 16 real patterns |
| 6 | Pepakura Designer 6 | Checked with simple samples only |
| 6 | Pepakura Designer 5 | Expected to work, not checked |
| other | Pepakura Designer 1 and others | Not supported |

If something in a file cannot be read, or some parts are not printed, the app says so at the top of the window. Not done yet:

- Custom line colours and edge ID settings are not used.
- Old files do not always say which language their texts are in, so names may look wrong. The app tells you when it had to guess.

If a file does not open, please add the output of this command to an issue. **Do not upload patterns made by other people.**

```bash
swift run pdoinfo file.pdo
```

### Adjusting the manual

From the command line you can set the title, section names, notes, the front of the model and what the sheets are called. Everything is optional, and names that do not exist are reported as errors.

```bash
swift run -c release pdoinfo --guide manual.pdf --options guide.json file.pdo
```

```json
{
  "title": "My robot",
  "frontAngle": 180,
  "notes": ["Build the left arm once more from the mirrored sheet."],
  "sections": [
    { "title": "Body", "objects": ["Body"], "note": "Start here." },
    { "title": "Head", "parts": [12, 13, 14] }
  ],
  "sheets": { "3": "Booklet p. 4" },
  "places": { "12": "Booklet p. 11" }
}
```

`objects` are names of 3D objects. The numbers in `parts` and `places` are the part numbers the app shows after `#`. `frontAngle` is the direction the model faces, in degrees.

## Build

The Command Line Tools are enough; Xcode is not required.

```bash
xcode-select --install     # if you do not have them yet
scripts/test.sh
scripts/build-app.sh       # puts the app and a zip in dist/
```

## License

[MIT](LICENSE). This project is not affiliated with Tama Software, the maker of Pepakura Designer.

There is no official documentation of the PDO format. The format notes of [pdo-tools](https://github.com/dpethes/pdo-tools) and [pepakura-pdo-toolkit](https://github.com/jbhbububuv/pepakura-pdo-toolkit) were used as a reference; the code was written from scratch.
