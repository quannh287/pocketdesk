SwiftUI app (macOS 26) in `Sources/FocusDesk`; `apps/ios` builds the phone UI from the same sources.

```
swift run                 # macOS app
FOCUS_DEMO=1 swift run    # sample data, no ADO calls
swift test
```

The Rust core (host) is linked into the app:

```
scripts/macos-core.sh     # build core/crates/host-ffi and generate the Swift binding; run before swift build
scripts/macos-app.sh      # package PocketDesk.app (statically linked core, .icns, ad-hoc signed) and install it to /Applications
```
