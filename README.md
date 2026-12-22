# EspOS Tether

**EspOS Tether** is a shared Flutter companion for Android and Linux desktop. It edits the
appearance of the EspOS 240×240 clock, previews it in a circular
display, imports local TTF/OTF fonts, rasterizes clock/date text and official
Nerd Font status glyphs into antialiased BMF1/BMF2 batches without Pillow, converts wallpapers to RGB565
big-endian, and exports a deployable asset bundle with SHA-256 content names.
The appearance editor never asks for, saves, or transmits Wi-Fi credentials.

## Run and build

```sh
flutter pub get
flutter run -d linux
flutter run -d <android-device-id>
flutter test
flutter analyze
flutter build linux --release
flutter build apk --release
```

The desktop target requires Flutter's Linux toolchain. Android builds additionally
require an installed Android SDK, accepted licenses, and a connected/emulated
device is only required to run, not build.

## Use

Import a font for each face; optionally override the icon font; choose an image
if desired; adjust colors, size and positions while observing the 240×240
circular preview. The simulator's Wi-Fi dropdown previews connected,
disconnected, and configuring states. **Export assets** writes
`esspressive-assets/appearance-v1.json`, `palette.json`, four palette-value
documents, `font-clock-<sha256>.bmf`,
`font-date-<sha256>.bmf`, seven content-hashed `icon-nf-md-<name>-<sha256>.bmf`
batches, and optionally
`wallpaper-<sha256>.rgb565be`. Text batches use BMF1; supplementary Nerd Font
codepoints use BMF2 with 32-bit Unicode records. Files are
generated on-device/host locally; no font or wallpaper upload is performed.
Choose any HTTPS asset base URL in the export panel. Publish the complete bundle
at that location before using it as a firmware manifest. RGB565 output is
exactly 240×240×2 bytes, big-endian per pixel.

The firmware's canonical asset tooling, schema and existing default assets are
in [EsspressiveOS-assets](https://github.com/ramithu2024-blip/EsspressiveOS-assets).
Firmware behavior and device setup are documented in
[EsspressiveOS](https://github.com/ramithu2024-blip/EsspressiveOS).
The official icon glyphs are `nf-md-wifi` U+F05A9, `nf-md-wifi_lock` U+F16BF,
`nf-md-wifi_lock_open` U+F16C0, `nf-md-wifi_cog` U+F16BE,
`nf-md-wifi_alert` U+F16B5, `nf-md-wifi_sync` U+F16C7, and
`nf-md-connection` U+F1616. The selected text font is used for icons when its Unicode cmap
contains all seven; otherwise the app's bundled official FantasqueSansM Nerd
Font fallback is used, while clock/date retain their selected faces. An
explicit icon-font override is available. The full fallback font stays in the
companion app/generator environment and is never included in device exports.
The bundled fallback font's upstream licensing terms are in
`assets/fonts/NERD_FONTS_LICENSE.txt`.

## Device connection status

The identity panel shows the Tether version and can request `GET
/api/v1/device`, which returns a stable device ID, hardware profile, chip
revision, firmware version, and protocol version. The firmware currently
exposes this endpoint only on its plaintext first-boot recovery server; Tether
requires HTTPS, so live discovery is not yet available. Settings writes, USB
provisioning, and authenticated companion sessions need a paired transport.
Wi-Fi credentials are not sent over the open setup network. The Backup &
Restore card is informational until the USB recovery protocol and verified
backup format exist.

## Verification

Automated tests cover settings serialization, HTTPS rejection, palette hosting,
and BMF1/BMF2 generation. The BMF1
generator uses Flutter's font engine for glyph coverage and computes the same
CRC32 and little-endian records as firmware. Real device integration and
provisioning cannot be verified until firmware implements an authenticated
pairing/USB protocol.
