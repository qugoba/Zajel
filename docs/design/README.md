# Zajel — Design («زاجل — العنقاء» · NAWAT-ORG / Phoenix)

Design Tokens, Stitch Reference Screens, and Flutter Spec (Material 3, RTL-First, zero blur bloat).
`lib/core/theme/app_theme.dart` is the single source of truth for all colors, radii, and typography.

## Color Tokens (`ZajelColors` ThemeExtension)

| Token | Dark (default) | Light | Role |
| --- | --- | --- | --- |
| `bg` | `#0E0B0A` | `#FAF7F2` | Scaffold background (volcanic ash / warm ivory) |
| `surface` | `#181311` | `#FFFFFF` | Cards, lists, sheets |
| `surfaceElevated` | `#231C19` | `#F2ECE4` | Secondary tiles, stat chips, sticky bars |
| `border` | `#2E2521` | `#E5DDD3` | Crisp 1dp borders and dividers |
| `textPrimary` | `#F7F3EE` | `#1A1412` | Primary headings and body text |
| `textSecondary` | `#A89B93` | `#6E615A` | Metadata, hints, captions |
| `send` | `#EB5A28` | `#D14313` | Phoenix Ember — Send action, active accents |
| `receive` | `#E5A93C` | `#B87D14` | Golden Amber — Receive action, secondary highlights |
| `success` | `#34C77B` | `#168A4E` | Completed transfers, ready dot |
| `error` | `#F04438` | `#C81E1E` | Errors, cancel actions |

## Typography & Radii
- Arabic UI: `IBM Plex Sans Arabic`; Latin/Numbers: `Inter` with `FontFeature.tabularFigures()`.
- `speedHero`: `Inter` SemiBold `48sp` / `1.1` (`tabularFigures`).
- Screen padding `16dp`, card gap `12dp`, card radius `16dp`, controls `12dp`, pills `999dp`.
- Dark mode elevation `0` with `1dp` border; light mode soft `elevation: 1`.

## Archived Stitch Screens
- Full Design System spec: [`DESIGN.md`](DESIGN.md)
- Reference HTML mockups:
  1. [`html/01-home.html`](html/01-home.html) — Home
  2. [`html/02-file-picker.html`](html/02-file-picker.html) — File Picker
  3. [`html/03-discovery.html`](html/03-discovery.html) — Discovery Radar
  4. [`html/04-qr-show.html`](html/04-qr-show.html) — QR Show & PIN
  5. [`html/05-qr-scan.html`](html/05-qr-scan.html) — QR Scanner
  6. [`html/06-transfer-progress.html`](html/06-transfer-progress.html) — Transfer Progress
  7. [`html/07-done.html`](html/07-done.html) — Transfer Done
  8. [`html/08-settings.html`](html/08-settings.html) — Settings
