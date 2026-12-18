# Ripple

**English** | [简体中文](README.zh.md)

A native BitTorrent client built for **macOS Tahoe (26+)** with Apple's **Liquid Glass** design language and a collapsible three-column layout inspired by Apple Music, powered by the Rust BitTorrent engine [`librqbit`](https://github.com/ikatson/rqbit) via UniFFI.

## Features

- **Liquid Glass Three-Column UI**: Collapsible sidebar (status filters & quick actions), searchable/sortable download list with a floating bottom glass status capsule, and collapsible right-hand inspector (Overview, Files, Peers, Trackers).
- **GitHub-Style Piece Tile Matrix**: Real-time per-piece completion heatmaps for both the whole torrent and individual files—complete with 5-level green intensity scaling, diagonal-striped light-gray tiles for skipped/unselected pieces, hover piece tooltips, and one-click switching between tile walls and linear progress bars.
- **Pre-Download File Selection & Folder Tree**: Preview `.torrent` files and `magnet:` links before starting, browse collapsible folder trees with tri-state checkboxes, and adjust selected files at any time.
- **Global & Per-Task Controls**:
  - Global Settings (`⌘,`): download folder, DHT, uTP, UPnP, LSD, IPv4-only, fixed/random port, SOCKS5 proxy, peer/init/request-window tuning, global speed limits (hot-applied), seed ratio auto-pause, default trackers, blocklist URL, and fastresume.
  - Per-Task Overrides: custom save folder, per-torrent rate limits, peer limit, file filter regex, custom trackers, and start paused.
- **Smart Resume & Cross-Client Takeover**: Automatically runs SHA-1 piece-by-piece verification to resume existing partial files (from removed Ripple tasks or other BitTorrent clients), with smart multi-file subfolder matching that avoids double-nesting.
- **Native macOS Integration**:
  - System `.torrent` document association and `magnet:` URL scheme handler, plus drag-and-drop for `.torrent` files, magnet links, and infohashes.
  - Multi-selection batch actions and keyboard shortcuts (`Space`, `Delete`, `⌘⌫`).
  - Stays active in the background when the main window is closed, rendering live ↓/↑ speed pills directly onto the Dock icon with a live Dock menu.
  - macOS download completion notifications and automatic sleep prevention while transfers are active.

## Project Structure

```text
ripple/
├── project.yml                  # XcodeGen project specification
├── scripts/
│   └── build-rust.sh            # Builds Rust engine, UniFFI Swift bindings, and XCFramework
├── crates/
│   ├── Cargo.toml               # Rust workspace
│   ├── ripple-engine/           # librqbit wrapper and UniFFI FFI exports
│   └── uniffi-bindgen/          # Local uniffi-bindgen CLI binary
└── swift/
    ├── Frameworks/              # Generated RippleEngineFFIInternal.xcframework
    ├── RippleCore/              # Swift models, piece bitmap, settings, and TorrentStore
    ├── RippleApp/               # SwiftUI Liquid Glass macOS app and Dock renderer
    └── RippleTests/             # RippleCore unit tests
```

## Requirements

- macOS 26.0+ (Tahoe) on Apple Silicon (`aarch64-apple-darwin`)
- Xcode 26+ (with macOS 26+ SDK)
- Rust toolchain (`cargo`, `rustc`)
- [XcodeGen](https://github.com/yonaskolb/XcodeGen) (`brew install xcodegen`)

## Build & Run

1. Build the Rust engine and generate Swift UniFFI bindings + XCFramework:
   ```bash
   ./scripts/build-rust.sh release
   ```
2. Generate the Xcode project and open it:
   ```bash
   xcodegen generate
   open Ripple.xcodeproj
   ```
3. Run unit tests from the command line:
   ```bash
   cargo test --manifest-path crates/Cargo.toml -p ripple-engine
   xcodebuild test -project Ripple.xcodeproj -scheme Ripple -destination 'platform=macOS'
   ```
