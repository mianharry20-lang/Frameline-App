# Bildfang and Filmfang for iPhone

iOS 17 or newer · iPhone SE (2nd gen) / XR / XS and every newer iPhone · no licence or trial on iPhone.

The apps share their engines with the Mac apps (`mac/Sources/SBH`, `filmfang/Sources/Filmfang`); only the screens in
`ios/Bildfang` and `ios/Filmfang` are phone-specific. `.github/workflows/ios-apps.yml` builds both, tests them in the
iPhone Simulator (iPhone SE, iPhone 16, iPhone 16 Pro Max) with screenshots, and makes unsigned `.ipa` files for real
iPhones. Everything is published to the `ios-latest` release.

## Install on an iPhone with a free Apple ID (no paid developer account)

1. On a Mac or Windows PC, download `Bildfang-iPhone.ipa` and/or `Filmfang-iPhone.ipa`.
2. Install **Sideloadly** (sideloadly.io, free, macOS and Windows).
3. Connect the iPhone with a cable; on the iPhone tap **Trust** and enter the passcode.
4. Drop the `.ipa` into Sideloadly, type your Apple ID, press **Start**, enter the password (and the code if asked).
5. On the iPhone: **Settings › Privacy & Security › Developer Mode** → on → restart.
6. **Settings › General › VPN & Device Management** → your Apple ID → **Trust**.
7. Open the app.

With a free Apple ID the install lasts 7 days: connect the iPhone and press **Start** in Sideloadly again (photos,
videos and edits stay). A free Apple ID can have 3 such apps at a time. A paid Apple Developer account ($99 a year)
makes it 1 year and allows TestFlight / App Store.

With Xcode instead: open `ios/ShotByHarisMobile.xcodeproj` (generate it with `xcodegen` in `ios/`), choose your
Apple ID as the team for the target, pick the iPhone and press Run.
