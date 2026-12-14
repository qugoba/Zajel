---
name: "Zajel — Phoenix (زاجل — العنقاء)"
description: "Volcanic minimalism dark-first RTL design system for Zajel, an offline high-speed P2P file transfer app by NAWAT · Phoenix Team."
---

## Overview

Zajel — Phoenix (زاجل — العنقاء) embodies **refined volcanic minimalism** tailored for an Arabic-first (`dir="rtl"`), offline, ad-free, high-speed peer-to-peer file transfer experience built by **نواة · فريق فينكس (NAWAT · Phoenix Team)**.

The interface communicates speed, trust, and precision without visual noise: deep volcanic obsidian surfaces, crisp `1px` structural borders, zero drop-shadow elevation, and zero neon blur. Two warm accents divide the core mental model cleanly—**Phoenix Ember** (`#EB5A28`) for outgoing **Send** actions and **Golden Amber** (`#E5A93C`) for incoming **Receive** actions and peer discovery.

## Colors

The palette is dark-mode default, anchored on volcanic obsidian (`#0E0B0A`) with warm-tinted dark surfaces (`#181311` and `#231C19`) and warm ivory typography (`#F7F3EE`).

- **Background (`#0E0B0A`):** Volcanic obsidian canvas.
- **Surface (`#181311`):** Primary card and grouped list container with `1px solid #2E2521` borders.
- **Surface Elevated (`#231C19`):** Secondary chips, shortcut buttons, PIN capsules, and sticky action bars.
- **Phoenix Ember (`#EB5A28`):** Primary Send accent, active tab underlines, selection checkmarks, and radar core.
- **Golden Amber (`#E5A93C`):** Secondary Receive accent, peer device rings, and 6-digit security PINs.
- **Semantic Status:** Success (`#34C77B`) for readiness and completion; Error (`#F04438`) for cancel/destructive actions and alerts.

```yaml
colors:
  background: "#0E0B0A"
  on-background: "#F7F3EE"
  surface: "#181311"
  on-surface: "#F7F3EE"
  on-surface-variant: "#A89B93"
  surface-elevated: "#231C19"
  on-surface-elevated: "#F7F3EE"
  outline: "#2E2521"
  outline-variant: "#3D312C"
  phoenix-ember: "#EB5A28"
  phoenix-ember-deep: "#AD3300"
  golden-amber: "#E5A93C"
  on-golden-amber: "#0E0B0A"
  success: "#34C77B"
  on-success: "#0E0B0A"
  error: "#F04438"
  on-error: "#0E0B0A"
  pure-white: "#FFFFFF"
  pure-black: "#000000"
```

## Typography

**IBM Plex Sans Arabic** handles all Arabic UI copy, headings, labels, and navigation with crisp geometric legibility. **Inter** with `tabular-nums` handles numeric readouts—transfer speeds, file sizes, percentages, ETAs, and 6-digit PIN codes—preventing horizontal jitter during live updates.

```yaml
typography:
  display-speed:
    fontFamily: "Inter"
    fontSize: 48px
    fontWeight: 600
    lineHeight: 54px
    letterSpacing: -1px
    fontFeature: "tnum"
  display-pin:
    fontFamily: "Inter"
    fontSize: 24px
    fontWeight: 700
    lineHeight: 32px
    letterSpacing: 4px
    fontFeature: "tnum"
  headline-lg:
    fontFamily: "IBM Plex Sans Arabic"
    fontSize: 24px
    fontWeight: 700
    lineHeight: 32px
  headline-md:
    fontFamily: "IBM Plex Sans Arabic"
    fontSize: 20px
    fontWeight: 700
    lineHeight: 28px
  title-md:
    fontFamily: "IBM Plex Sans Arabic"
    fontSize: 16px
    fontWeight: 600
    lineHeight: 24px
  body-md:
    fontFamily: "IBM Plex Sans Arabic"
    fontSize: 14px
    fontWeight: 400
    lineHeight: 22px
  body-sm:
    fontFamily: "IBM Plex Sans Arabic"
    fontSize: 12px
    fontWeight: 400
    lineHeight: 18px
  label-lg:
    fontFamily: "IBM Plex Sans Arabic"
    fontSize: 15px
    fontWeight: 600
    lineHeight: 20px
  label-md:
    fontFamily: "IBM Plex Sans Arabic"
    fontSize: 13px
    fontWeight: 600
    lineHeight: 18px
  label-sm:
    fontFamily: "IBM Plex Sans Arabic"
    fontSize: 11px
    fontWeight: 500
    lineHeight: 16px
  mono-num:
    fontFamily: "Inter"
    fontSize: 13px
    fontWeight: 600
    lineHeight: 18px
    fontFeature: "tnum"
```

## Layout & Spacing

Mobile-first single-column layout (`390px` viewport) with `dir="rtl"` set on `<html>`. Uses a `4px` base unit and `16px` horizontal page padding, with `12px`–`16px` vertical rhythm between major blocks.

```yaml
spacing:
  xs: 4px
  sm: 8px
  md: 12px
  lg: 16px
  xl: 20px
  2xl: 24px
  3xl: 32px
```

## Elevation & Depth

**Zero elevation.** No drop shadows, no ambient glows, and no `backdrop-blur` glassmorphism. Hierarchy is established strictly through surface tone stepping (`#0E0B0A` → `#181311` → `#231C19`) and crisp `1px solid #2E2521` hairline borders.

## Shapes

Consistent geometric radii unify cards, controls, and status pills:
- `16px` (`lg`) for major cards and hero action buttons
- `12px` (`md`) for secondary buttons, shortcut tiles, and inputs
- `20px` (`xl`) for the centered QR presentation card
- `999px` (`full`) for readiness pills, device badges, and progress bars

```yaml
rounded:
  sm: 8px
  md: 12px
  lg: 16px
  xl: 20px
  2xl: 24px
  full: 999px
```

## Motion & Micro-interaction

Fast, mechanical transitions (`100ms`–`200ms`) on `transform`, `opacity`, and color only. Radar rings pulse subtly with `opacity` and `scale` without heavy blur.

```yaml
motion:
  tap-feedback:
    duration: 100ms
    delay: 0ms
    timingFunction: ease-out
  state-transition:
    duration: 180ms
    delay: 0ms
    timingFunction: cubic-bezier(0.2, 0, 0, 1)
```

## Voice & Content Strategy

- **Language:** Arabic-first (`dir="rtl"`), concise, direct, and technical-friendly without jargon.
- **Brand Signature:** `نواة · فريق فينكس · الإصدار 1.0.0` appears at the bottom of Settings.
- **Numerals & Units:** File sizes (`MB`, `GB`), transfer speeds (`MB/s`), percentages, and 6-digit PINs render in `Inter` with `tabular-nums` and `dir="ltr"` where appropriate so decimal points and units align cleanly inside RTL sentences.
- **Do's and Don'ts:**
  - **Do:** Set `dir="rtl"` and `lang="ar"` on every screen `<html>`.
  - **Do:** Keep `0` elevation (no shadows, no `backdrop-blur`, no neon glow blobs).
  - **Don't:** Use arbitrary hex values or generic Tailwind colors in screen HTML; use only tokens from `tailwind.config.js`.
  - **Don't:** Use emojis as icons; use Material Symbols Outlined or crisp inline SVGs (for the Zajel geometric origami phoenix emblem and QR/brand motifs).

## Components

Component implementations live as individual HTML sticker sheet files in
`components/`. Each file contains the canonical, styled HTML components with
`<!-- COMPONENT: name -->` comment markers. Read each file before use.

- **Button** → `@components/button.html` — `button-primary`, `button-icon`, `button-with-icon`
- **Card** → `@components/card.html` — `card-elevated`, `card-action`, `card-interactive`, `card-interactive-2`
- **Tabs** → `@components/tabs.html` — `tabs-horizontal`, `tabs-with-icon`
- **Typography** → `@components/typography.html` — `typography-display`, `typography-body`, `typography-label`
