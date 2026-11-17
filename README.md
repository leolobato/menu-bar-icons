<p align="center">
  <img src="docs/assets/app-icon.png" alt="Menu Bar Icons app icon" width="160" />
</p>

# Menu Bar Icons

A small macOS app that keeps your menu bar tidy, with a floating bar for hidden icons.

- Prioritize the icons you want in the menu bar. Icons that don't fit move to the overflow bar.
- Click the menu bar button to access hidden icons. Right-click for Settings.
- Automatically show all icons when the primary display has no notch.

Requires macOS 15 or later. Enable Accessibility and Screen Recording in Settings → Permissions. Quit other menu bar managers before using it.

## Build

Requires Xcode 26+, XcodeGen (`brew install xcodegen`), and a Developer ID Application signing certificate.

```sh
cp Configuration/LocalSigning.xcconfig.example Configuration/LocalSigning.xcconfig
# Set DEVELOPMENT_TEAM to your team ID in that file.
make install
```

Installs to `/Applications/MenuBarIcons.app`. The signing configuration is gitignored; optionally set `APP_BUNDLE_ID` there to use your own bundle ID.

`make build` only builds. `make test` runs core and settings tests. `make test-native` checks native menu interactions and requires Accessibility and Screen Recording permissions.

The app uses private macOS APIs and is not sandboxed.

## License

[MIT](LICENSE)
