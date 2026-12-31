# Lineright design system

Direction: soft sapphire on warm paper. Colour is quiet, covers little, and always means something.

## Rules

1. Colour has three jobs. **Brand** (sapphire): a pale veil on the review panel header, the chosen tab, language or filter, the badge. **Right** (emerald): Accept, corrected text, success. **Issue kind**: spelling garnet, grammar amber, style amethyst.
2. Sapphire is never an action button; emerald is never a header. Large areas stay pale: `header` on top, warm paper (`surface-panel`) below. Solid sapphire is only for the badge.
3. Corrected text is always emerald, whatever the kind. Garnet on the fix makes the right word look wrong.
4. The kind colour stays at the edge: frame, label, underline, filter. Reading surfaces stay `surface-card`, opaque.
5. Colour never speaks alone. Kinds keep their pattern (spelling solid, grammar dashed, style dotted) and name; states carry an icon and a word.
6. One filled `action` button in view. In the review panel only the active row has it; the others use `fixed-bg` with `fixed-fg`.
7. The menu-bar icon stays a monochrome template image.

## Colour

Increase Contrast selects the contrast columns: text is at least 7:1, tints give way to outlines, corrected text is also underlined.

| Token | Light | Dark | Contrast light | Contrast dark |
|---|---|---|---|---|
| `brand` | `#3853AB` | `#2E3F72` | `#2440B8` | `#16286B` |
| `on-brand` | `#FFFFFF` | `#FFFFFF` | `#FFFFFF` | `#FFFFFF` |
| `brand-mark` | `#3853AB` | `#A4BCFB` | `#2440B8` | `#B9C9FF` |
| `header` | `#E5EDFF` | `#1D2640` | `#FFFFFF` | `#0B0E16` |
| `selected` | `#FFFFFF` | `#2D3B62` | `#2440B8` | `#B9C9FF` |
| `on-selected` | `#2C449B` | `#DFE8FC` | `#FFFFFF` | `#000000` |
| `action` | `#0B7552` | `#87D0AD` | `#006343` | `#62D8A6` |
| `action-hover` | `#005F41` | `#A0E2C2` | `#00402B` | `#A5F0CE` |
| `on-action` | `#FFFFFF` | `#0C1F17` | `#FFFFFF` | `#000000` |
| `fixed-bg` | `#D0F6E2` | `#183E2E` | `#FFFFFF` | `#0B0E16` |
| `fixed-fg` | `#005F41` | `#A4E5C5` | `#006344` | `#7AE3B4` |
| `surface-card` | `#FFFFFF` | `#1F2129` | `#FFFFFF` | `#0B0E16` |
| `surface-panel` | `#FAF7F2` | `#15171D` | `#FFFFFF` | `#0B0E16` |
| `ink` | `#222630` | `#EEEBE5` | `#000000` | `#FFFFFF` |
| `muted` | `#5E636F` | `#AAAEB8` | `#505869` | `#A8B1C5` |
| `line` | `#E7E2DA` | `#35383F` | `#5A6275` | `#8E98AE` |
| `control-line` | `#818693` | `#70747F` | `#3A4152` | `#B9C2D6` |
| `focus` | `#3853AB` | `#A4BCFB` | `#2440B8` | `#B9C9FF` |
| `spelling` | `#9C3B44` | `#F9A2A4` | `#6E0022` | `#F2808D` |
| `spelling-tint` | `#FEEBEB` | `#462627` | `#FFFFFF` | `#0B0E16` |
| `spelling-frame` | `#FECACA` | `#793F41` | `#6E0022` | `#F2808D` |
| `grammar` | `#835A12` | `#DBB784` | `#745000` | `#FFCF7D` |
| `grammar-tint` | `#FAEEDF` | `#3B2E1A` | `#FFFFFF` | `#0B0E16` |
| `grammar-frame` | `#EED5B2` | `#664E2A` | `#745000` | `#FFCF7D` |
| `style` | `#6D4E96` | `#C8B0F0` | `#7530AE` | `#D1A8FF` |
| `style-tint` | `#F3ECFF` | `#342B43` | `#FFFFFF` | `#0B0E16` |
| `style-frame` | `#E0D0FD` | `#5A4973` | `#7530AE` | `#D1A8FF` |
| `success` | same as `action` | | | |
| `attention` | same as `grammar` | | | |
| `danger` | same as `spelling` | | | |

Text pairs meet 4.5:1 in light and dark; focus rings and control outlines meet 3:1. `-frame` colours are decorative.

## Type

System font. Weights 400 and 600; 700 only in `count`.

| Style | Size/line | Weight | SwiftUI |
|---|---|---|---|
| `count` | 28px/32px | 700 | system(size: 28, weight: .bold), monospacedDigit |
| `title` | 15px/20px | 600 | title3 semibold |
| `phrase` | 15px/22px | 400 | title3 |
| `headline` | 13px/16px | 600 | headline |
| `body` | 13px/18px | 400 | body |
| `callout` | 12px/16px | 400 | callout |
| `caption` | 11px/14px | 400 | subheadline |

## Space, shape, size

- Space: `space-1` 4px, `space-2` 8px, `space-3` 12px, `space-4` 16px, `space-5` 20px
- Radius: `radius-mark` 4px, `radius-control` 8px, `radius-card` 12px, `radius-panel` 16px, `radius-frame` 18px. `radius-frame` is `radius-card` plus `frame-width`, so nested corners stay concentric.
- Size: `frame-width` 6px, `underline` 2.5px, `control-height` 28px, `card-width` 332px, `panel-width` 480px
- Shadow: the system window shadow, only on what floats over other apps. In dark mode the panel and badge also get a 1 pt outline.

## Components

- **Correction card**: 6 pt frame in `{kind}-frame`, opaque interior, kind label, the sentence with the fix in place (`fixed-fg` on `fixed-bg`), explanation, Accept, Ignore. Alternatives are secondary buttons. Without surrounding text, fall back to "old → new".
- **Review panel**: `header` with tabs, the count and the language switch; kind filters and suggestion rows on paper below. The chosen filter is outlined in its colour; the active row is outlined in `{kind}-frame`.
- **Rewrite view**: same header; only the new words get `fixed-bg`.
- **Badge**: solid sapphire capsule, 76 × 34 pt.
- **Setup and models**: rows on `surface-card`; pending uses `attention`, ready uses `success`, errors use `danger`.
- **Focus**: solid 2 pt ring in `focus`, offset 2 pt.

A filter or Accept button changes colour over 0.25 s. Panel and card motion is in `Theme.Motion`. Icon motion is below. Reduce Motion removes all movement.

## Icons

26 Lucide 1.87.0 shapes (ISC), unmodified, one per function, in [design/icons](design/icons/). Thin rounded outline, never filled. Open [the gallery](design/icons/gallery.html) in a browser to play, slow down and scrub each motion.

- Sizes and stroke on the 24 grid: 16 → 1.9, 20 → 1.7, 24 → 1.5, 32 → 1.35. Increase Contrast: 2.2 at 16 and 20, 1.9 at 24 and 32.
- Up to 20 pt: one colour, that of the text beside it. From 24 pt: the part that tells the story takes its role colour (neutral icons use `brand-mark`), the rest is `ink`. That coloured part is also the part that moves.
- Each icon has one motion, played once, 0.4 to 0.9 s with ease in and out, on a gesture or a state change. Only "Checking" loops. The correction card opens with its icons still: nothing moves by itself while the user writes.
- `Icon.tempo` stretches every motion at once.
- The resting icon is always complete. Under Reduce Motion nothing moves or draws.
- Build them as SwiftUI shapes: `trim` draws a stroke, transforms do the rest, so motion works on macOS 14. The menu-bar icon is the lines and check of the app icon in one colour.
- No wands or sparkles for AI; rewriting is a pen.

| Function | Icon | Motion | Plays when |
|---|---|---|---|
| Spelling | `spell-check` | check draws | filter selected |
| Grammar | `whole-word` | line joins two words | filter selected |
| Style | `feather` | sways once | filter selected |
| Checking | `scan-text` | lines pulse in turn | **loops**, only while checking |
| Check complete | `list-checks` | items tick in order | check finishes |
| Partial check, errors | `triangle-exclamation-point` | mark taps | appears |
| LanguageTool unavailable | `unplug` | plug comes apart | appears |
| Text too long | `ruler` | marks count up | appears |
| Ready | `circle-check` | check draws | becomes ready |
| Step missing | `circle-exclamation-point` | mark taps | appears |
| Accept, selected | `check` | check draws | click |
| Close | `x` | quarter turn | hover |
| Change to | `arrow-right` | nudges right | row becomes active |
| Why? | `circle-question-mark` | mark tilts | hover |
| Add to Dictionary | `book-plus` | plus turns in | click |
| Rewrite | `pen-line` | pen writes a line | tab opens |
| Replace text | `text-cursor-input` | cursor advances | click |
| Copy | `copy` | copy leaves the stack | click |
| Download | `download` | arrow drops into tray | hover |
| Import Folder | `folder-input` | arrow enters folder | hover |
| Remove | `trash-2` | lid lifts | hover |
| Accessibility (not used yet: the setup row shows its state instead) | `circle-person-arms-spread` | figure opens its arms | window opens |
| Model on this Mac | `cpu` | core beats | activated |
| Unchanged text | `lock` | shackle shuts | appears |
| Shortcuts | `keyboard` | space bar is pressed | window opens |
| Personal dictionary | `book-a` | letter is written | window opens |

## App icon

Three lines in the kind colours and an emerald check, on paper: [lines-check.svg](design/app-icon/lines-check.svg). `lines-check-small.svg` has bolder shapes for 16 and 32 px.
