# PDO Viewer

[한국어](README.md)

A free viewer that opens Pepakura Designer patterns (`.pdo`) directly on a Mac. No Wine or virtual machine needed.

## What it does

- **Shows the 3D model and the pattern side by side.** Click a part in one view to find it in the other.
- **Guides you through assembly.** Build patterns that came without instructions, one part at a time. Edges that belong together have the same number and colour in 3D and in the pattern. The app remembers your step for each file.
- **Prints and saves PDFs at life size.** Output is always 1:1.
- Shows textures, mountain and valley folds, glue flaps and text placed on the pattern.

There is no editing. Files locked against editing by their author can be viewed, but the lock is not removed.

## Install

Requires macOS 13 or later.

1. Download `PDO-Viewer-version.zip` from Releases and unpack it.
2. Move `PDO Viewer.app` to your Applications folder.
3. The app is not notarized by Apple, so macOS blocks it the first time. Try to open it once, then click **Open Anyway** in **System Settings > Privacy & Security**.

After that, double-click a `.pdo` file or drop it on a window.

## Using the assembly guide

1. Choose **Assembly** at the top.
2. Find the orange part in the pattern and cut it out. Its page is shown at the bottom.
3. Glue matching numbers together, then press `→` for the next step.
4. Turn on **Show whole model** to see where the part belongs on the finished model.

Two things to know:

- PDO files contain no building order. The order shown is a **suggestion** worked out from the edges that belong together.
- The file does not say where groups without shared edges attach to each other. The app does not guess; it shows their 3D position.

## Supported files

| Made with | Status |
|---|---|
| Pepakura Designer 2, 3, 4 | Checked with real patterns |
| Pepakura Designer 6 | Checked with simple samples |
| Pepakura Designer 5 | Same format family, expected to work, not checked |
| Pepakura Designer 1 | Different format, not supported |

If something in a file cannot be read, the app says so at the top of the window. Custom line colours and edge ID settings are not used yet.

If a file does not open, please add the output of this command to an issue. **Do not upload patterns made by other people.**

```bash
swift run pdoinfo file.pdo
```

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
