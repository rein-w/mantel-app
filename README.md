# Mantel

One Mac app for the little jobs you do all day. It holds eight small tools, and each one is off until you switch it on.

| Tool | What it does |
|---|---|
| **Hourglass** | Times your work and breaks, or simply counts down |
| **Lantern** | Warms the screen’s colours in the evening |
| **Oblong** | Moves and resizes windows with shortcuts or by dragging |
| **Kettle** | Keeps your Mac awake, for a set time or until you switch it off |
| **Grab** | Copies text from anything on the screen |
| **Satchel** | Keeps what you copied, so you can paste it again |
| **Abacus** | Notes that do sums, with units and exchange rates |
| **Tray** | Holds files and pictures while you drag them somewhere else |

If another app already tints your screen, use only one of the two, or it will be tinted twice.

There are no accounts and no tracking. Only Abacus goes online, to fetch exchange rates.

## Build it

There is no download yet, so you build it yourself. You need a Mac with Apple silicon, macOS 27 and Xcode 27.3 or later.

To try it with throwaway data and without real shortcuts:

```bash
scripts/build-app.sh --dev
open "build/Mantel Dev.app"
```

To build the real one, then drag it to Applications:

```bash
scripts/build-app.sh
open build
```

macOS remembers permissions by the app’s signature. By default the app has no lasting signature, so macOS may ask for permissions again after each build. To avoid that, make a code signing certificate in Keychain Access and give its name: `MANTEL_SIGNER="My Certificate" scripts/build-app.sh`.

Satchel is a separate program and is left out unless you build it first. See [satchel](satchel/README.md).

## Test it

```bash
swift test
```

Some tests need `Mantel Dev.app` built first, and are skipped without it.

## Find your way around

- `Sources/Mantel`: the menu bar icon, list, settings and first run
- `Sources/MantelCore`: switching tools, shortcuts, permissions and helper programs
- `Tools`: the code for each tool
- `family-kit`: the shared look. See every part with `swift run --package-path family-kit Gallery`
- `satchel`: the changes to CopyQ that make Satchel

## Licence

Mantel is free software under the [GNU General Public License](LICENSE), version 3 or later. It comes with no warranty.

## Thanks

Satchel is built from [CopyQ](https://github.com/hluk/CopyQ) by Lukas Holecek and others. Thank you.
