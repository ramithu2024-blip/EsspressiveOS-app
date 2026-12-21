# Esspressive OS Studio

A shared Flutter companion for Android and Linux desktop. It edits the
appearance of the Esspressive OS 240×240 clock, previews it in a circular
display, imports local TTF/OTF fonts, rasterizes clock/date text and official
Nerd Font status glyphs into antialiased BMF1/BMF2 batches without Pillow, converts wallpapers to RGB565
big-endian, and exports a deployable asset bundle with SHA-256 content names.
It never asks for, saves, or transmits Wi-Fi credentials.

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
`esspressive-assets/appearance-v1.json`, `font-clock-<sha256>.bmf`,
`font-date-<sha256>.bmf`, seven content-hashed `icon-nf-md-<name>-<sha256>.bmf`
batches, and optionally
`wallpaper-<sha256>.rgb565be`. Text batches use BMF1; supplementary Nerd Font
codepoints use BMF2 with 32-bit Unicode records. Files are
generated on-device/host locally; no font or wallpaper upload is performed.
Publish the files to an HTTPS asset host and ensure the manifest's batch and
wallpaper URLs point to those hosted files before using it as a firmware
manifest. RGB565 output is exactly 240×240×2 bytes, big-endian per pixel.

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

## Device API (assumption / coordination contract)

The current firmware has not yet implemented a REST API; it exposes its setup
portal only. This client therefore defines the proposed **versioned v1** API
contract and does not claim compatibility with a device until firmware support
is added. The client enforces HTTPS and uses JSON:

* `GET /api/v1/settings` → settings object
* `PUT /api/v1/settings` with `{schema:1, timezone:"Australia/Sydney",
  clock:{size,color,center_x,baseline_y}, date:{size,color,center_x,baseline_y}}`
  → 2xx JSON response (or empty body)
* Device appearance settings must not include Wi-Fi credentials. No Wi-Fi
  provisioning endpoint is exposed by this app.

Timezone uses a supported IANA name; the device translates it into POSIX rules
and handles daylight-saving transitions automatically. This API currently
transmits timezone and appearance settings only. Exported appearance
assets must be published separately to an HTTPS host; the device's
`wallpaper_url` and each `batch_url` in `appearance-v1.json` must be absolute
HTTPS URLs (the exported bundle uses content-addressed local filenames until
published). The firmware asset manifest remains schema 1 and BMF1 version 1.

## Verification

Automated tests cover settings serialization and HTTP rejection. The BMF1
generator uses Flutter's font engine for glyph coverage and computes the same
CRC32 and little-endian records as firmware. Real device API integration cannot
be verified until firmware implements the documented endpoints.
