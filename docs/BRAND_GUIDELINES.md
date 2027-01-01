# TeleDrive Brand Design System

TeleDrive uses a restrained, commercial macOS visual identity built around **two strictly separate brand assets**:

1. **Standalone Application Icon (`AppIcon.icns` / `TeleDrive-AppIcon-1024.png`)** — Symbol-only geometric cloud mark on a deep matte charcoal macOS squircle. Never contains text, letters, or a wordmark.
2. **In-App Logo & Wordmark (`TeleDrive-Mark.svg`, `TeleDrive-Wordmark.svg`, `TeleDrive-Logo-Light.svg`, `TeleDrive-Logo-Dark.svg`, and `TeleDriveWordmarkLockup`)** — Separate geometric cloud mark paired with editable/vector `TeleDrive` typography in a clean horizontal lockup.

## Color Palette

| Role | Name | Light Mode Hex | Dark Mode Hex | Usage |
| :--- | :--- | :--- | :--- | :--- |
| **Primary Brand** | Cyan-Teal | `#0891B2` / `#06B6D4` | `#22D3EE` / `#0EA5E9` | Primary brand accent, "Drive" wordmark accent, active highlights |
| **Secondary Brand** | Emerald-Teal | `#0D9488` / `#10B981` | `#34D399` / `#14B8A6` | Secondary cloud facet, sync & healthy indicators |
| **Deep Surface** | Matte Charcoal | `#101319` – `#20252E` | `#101319` – `#20252E` | Application icon tile background |
| **Primary Ink** | Slate Ink | `#0F172A` | `#F8FAFC` | "Tele" wordmark text and primary headings |
| **Neutral Surface** | Native macOS | `NSColor.windowBackgroundColor` | `NSColor.windowBackgroundColor` | Window chrome, sidebars, cards |

## Typography

- **Wordmark**: SF Pro Display / System Semibold (`-0.025em` tracking), two-tone optical balance: `Tele` in primary ink + `Drive` in primary brand cyan-teal.
- **Interface**: Native macOS Dynamic Type (`SF Pro` & monospaced digits for file sizes, counts, and transfer speeds).

## Usage Rules

- **Keep the UI minimal**: Display the horizontal wordmark lockup only in key brand anchors (Sidebar header, Settings About, Login header, and primary unconnected welcome state). Do not repeat the large logo across every sub-view.
- **Legibility at small sizes**: The geometric cloud silhouette is constructed from three pure circular arcs and a flat baseline so it remains recognizable at `16×16` and `32×32`.
- **Light & Dark adaptability**: Always use `TeleDrive-Logo-Light.svg` on light surfaces, `TeleDrive-Logo-Dark.svg` on dark surfaces, and `TeleDriveWordmarkLockup` inside SwiftUI so it adapts automatically to macOS appearance changes.
- **Original identity**: Never combine the TeleDrive mark with Telegram's paper-plane logo or Apple's iCloud silhouette.

## Brand Asset Files

- `Sources/TeleDrive/Resources/TeleDrive-AppIcon-1024.png` — 1024×1024 standalone app icon master
- `Sources/TeleDrive/Resources/AppIcon.icns` — Compiled macOS icon bundle (16px–1024px)
- `Sources/TeleDrive/Resources/Brand/TeleDrive-Mark.svg` — Standalone vector symbol
- `Sources/TeleDrive/Resources/Brand/TeleDrive-Wordmark.svg` — Standalone `TeleDrive` wordmark
- `Sources/TeleDrive/Resources/Brand/TeleDrive-Logo-Light.svg` — Horizontal lockup for light backgrounds
- `Sources/TeleDrive/Resources/Brand/TeleDrive-Logo-Dark.svg` — Horizontal lockup for dark backgrounds
