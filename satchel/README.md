# Satchel

Satchel is a changed version of [CopyQ](https://github.com/hluk/CopyQ) 17.0.0 by Lukas Holecek and others, changed in December 2026. Like CopyQ, it is free software under the GNU General Public License, version 3 or later.

`satchel.patch` holds every change, against CopyQ commit `d0c179f75c04974bfe801289ea6e58a1a49535fc`.

## Build it

You need CMake and Qt 6.11.1 for macOS. In this folder:

```bash
git clone https://github.com/hluk/CopyQ source
git -C source checkout d0c179f75c04974bfe801289ea6e58a1a49535fc
git -C source apply ../satchel.patch
cmake -S source -B build -DCMAKE_BUILD_TYPE=Release -DCMAKE_PREFIX_PATH=<your Qt folder>/6.11.1/macos \
  -DWITH_PLUGINS=ON -DWITH_TESTS=OFF -DWITH_AUDIO=OFF -DWITH_KEYCHAIN=OFF -DWITH_NATIVE_NOTIFICATIONS=OFF -DWITH_QCA_ENCRYPTION=OFF
cmake --build build
```

The app also needs Qt’s libraries and the plugins copied inside it, which `macdeployqt` helps with. Put the finished `Satchel.app` in this folder, or give its path in `SATCHEL_APP`, and `scripts/build-app.sh` includes it.

These steps haven’t been tried on a fresh Mac yet.
