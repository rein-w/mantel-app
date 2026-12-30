# FamilyKit

The shared look and behaviour of Oblong, Lantern, Abacus, Hourglass and Grab.

- Look at every part: `swift run Gallery`
- Test: `swift test`
- Use it: `.package(path: "family-kit")`, then `.product(name: "FamilyKit", package: "family-kit")`

| Need | Use |
|---|---|
| Colours, spacing, corners, sizes, times | `Palette`, `Space`, `Corner`, `Measure`, `Timing`. `Palette.x.color` for SwiftUI, `.ns` for AppKit |
| Bottom row | `ButtonRow { NeutralButton("Cancel", cancels: true) {…}; MainButton("Save") {…} }` |
| Main button of another size or changing title | `.mainButtonStyle()` |
| Delete | `DeleteButton("Delete Note")`, and `confirms: true` for the filled last step |
| Back, close | `BackButton {…}`, `CloseButton {…}` (floating panels only) |
| Orange switches and sliders, grey buttons | `.familyTint()` on the outermost view. `.neutralButtonStyle()` turns one button back to grey |
| Popover | `.popoverFrame()` |
| Shortcut recorder | `KeyRecorder("Left Half", keys: $keys, problem:…, userOf:…) { isRecording in … }`. Convert to and from `ShortcutKeys`; keep the app's saved format |
| Settings window | `SettingsWindow(pages: [SettingsPage("General", symbol: "gearshape") { Form {…} }])`, or `.settingsPageStyle()` on each tab of a SwiftUI Settings scene |
| Rows in it | `LoginRow()`, `PermissionRow(…)`, `AboutPage(credits:acknowledgements:)`, `RestoreDefaultsRow($value, defaults:)`. Pop-up menus: `.plainMenu()` |
| First run | `WelcomeWindow(name:steps:onFinish:)` with `WelcomeStep`. Pictures `permission` and `finished` are in `Pictures` |
| Permission given or taken away | `PermissionWatch(isGranted:onChange:).start()` |
| Short message | `Pill.shared.show("Copied", .success)` |
| Notice, empty | `NoticeBar(…) { Button… }`, `EmptyState(…)` |

Buttons look grey in a background window. That is how a Mac behaves. To see their colours, look at a window that is in front.
