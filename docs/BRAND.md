# Galley's brand

<img src="brand/galley-mark.svg" width="96" alt="Galley's mark">

## The idea

A **galley** is the proof a press pulls before the real run, so people can mark it while a
change is still cheap. Galley does the same for an app. Each round is a fresh proof of every
frame, reviewers pin marks to it, and the earlier proofs stay in the stack. The mark draws
exactly that, and nothing else:

- **This round's proof**, in paper, with its lines set around the mark.
- **The round before**, in slate, still behind it, because nothing is erased.
- **One mark**, in proof red, the same red as an open mark on the canvas.

## Colours

| Name | Hex | Used for |
|---|---|---|
| Ink | `#161A23` | The mark's tile, the manifest's theme and background, and the browser's `theme-color` |
| Paper | `#F5F0E6` | The current proof |
| Slate | `#8A91A1` | Earlier rounds |
| Proof red | `#E5484D` | The mark. It is the canvas's open-mark colour (`marks.dart`), so the two say the same thing. |
| Rule | `#CFC6B5` | The proof's lines |

## The files

| File | For |
|---|---|
| [brand/galley-mark.svg](brand/galley-mark.svg) | 48 px and up: app icons, docs, and anywhere the mark stands alone |
| [brand/galley-favicon.svg](brand/galley-favicon.svg) | 32 px and below. The proof's lines are dropped, since at 16 px they blur to grey. |
| [../tool/brand.sh](../tool/brand.sh) | Renders every icon the canvas ships from those two SVGs |

The canvas build (`packages/galley_web/web`) carries the favicon as SVG, PNG and ICO, the
manifest's icons (plain and maskable), and an apple-touch-icon. Every host serves the canvas
build, so a server such as one behind an app's own domain shows Galley's mark in the tab with
nothing to configure. `test/web_shell_test.dart` fails if an icon the page or manifest names is
missing or the wrong size, or if the shipped favicon has drifted from its source.

To change the mark, edit the SVGs, run `tool/brand.sh` (it needs `rsvg-convert` and
ImageMagick 7), and release, since the canvas is pinned by its hash (docs/RELEASING.md).

## Using it

- Keep the mark on its ink tile. The tile is what lets it read on both light and dark tab
  bars.
- Leave a quarter of the mark's width clear around it.
- Don't recolour the mark, and don't put a second mark on the proof. One red mark is the whole
  idea.
- The name is written **Galley**, capitalised, in the surrounding text's own typeface. There
  is no separate wordmark.

## What was rejected

- **The mark on the proof's corner.** It read as an unread-notification badge, which says
  "something is waiting for you", not "this has been marked".
- **A comment bubble with one sharp corner as the mark.** It read well, but it is the comment
  pin of a widely used design tool, and Galley should not look like that tool.
- **Shipping a font for a wordmark.** It would add a licence and a download to every canvas
  for one word.

## Not done

- **The canvas's own accent colour is still `#0D99FF`** (`app.dart`), a blue borrowed from that
  same design tool. Moving it to the brand's colours is a change to every screen of the canvas,
  and is left for its own step.
- The mark has not been checked as a home-screen icon on a real iOS or Android device, only as
  rendered images.
