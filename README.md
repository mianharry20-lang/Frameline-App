# Frameline

Photo editing software for Mac, by Haris. Native Swift / SwiftUI / Core Image app.

- **Library**: catalog, ratings, flags, colour labels, keywords, collections, filters, Survey view
- **Develop**: white balance, tone, presence, HSL, curves, effects (glow, starburst), crop, masks, spot heal, presets, history, before/after
- **AI Cull**: finds blurry shots, closed eyes and duplicates, picks the best of each burst (runs on the Mac)
- **Edit with Claude**: connector for Claude Desktop
- **Export**: JPEG, TIFF, PNG, HEIC
- Light/dark crystal theme, keyboard shortcuts, fast with very large catalogs

## Build

Every push that touches `mac/` builds the app on GitHub Actions (macOS 15), runs the self-tests,
and publishes `Frameline-mac.zip` to the `mac-latest` release.

Local build on a Mac (macOS 14+, Xcode command line tools):

```sh
cd mac && ./build.sh      # -> mac/dist/Frameline.app
```

Install steps: see `mac/Resources/INSTALL.txt`.

**User guide (Roman Urdu, with screenshots):** [docs/user-guide](docs/user-guide/README.md)
