# Esspressive OS Studio

A shared Flutter companion for Android and Linux desktop. It edits the
appearance of the Esspressive OS 240×240 clock, previews it in a circular
display, imports local TTF/OTF fonts, rasterizes the required digits/punctuation
into antialiased BMF1 batches without Pillow, converts wallpapers to RGB565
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

Import a font for each face; choose an image if desired; adjust colors, size and
positions while observing the 240×240 circular preview. **Export assets** writes
`esspressive-assets/appearance-v1.json`, `font-clock-<sha256>.bmf`,
`font-date-<sha256>.bmf`, and optionally `wallpaper-<sha256>.rgb565be`.
The fixed font repertoire is `0123456789:-`, matching firmware. Files are
generated on-device/host locally; no font or wallpaper upload is performed.
Publish the files to an HTTPS asset host and ensure the manifest's batch and
wallpaper URLs point to those hosted files before using it as a firmware
manifest. RGB565 output is exactly 240×240×2 bytes, big-endian per pixel.

The firmware's canonical asset tooling, schema and existing default assets are
in [EsspressiveOS-assets](https://github.com/ramithu2024-blip/EsspressiveOS-assets).
Firmware behavior and device setup are documented in
[EsspressiveOS](https://github.com/ramithu2024-blip/EsspressiveOS).
This companion's generated BMF1 bytes match the assets repo's format; unlike
its current Python generator, it does not depend on Pillow.

## Device API (assumption / coordination contract)

The current firmware has not yet implemented a REST API; it exposes its setup
portal only. This client therefore defines the proposed **versioned v1** API
contract and does not claim compatibility with a device until firmware support
is added. The client enforces HTTPS and uses JSON:

* `GET /api/v1/settings` → settings object
* `PUT /api/v1/settings` with `{schema:1, clock:{size,color,center_x,baseline_y},
  date:{size,color,center_x,baseline_y}}` → 2xx JSON response (or empty body)
* Device appearance settings must not include Wi-Fi credentials. No Wi-Fi
  provisioning endpoint is exposed by this app.

This API currently transmits appearance settings only. Exported appearance
assets must be published separately to an HTTPS host; the device's
`wallpaper_url` and each `batch_url` in `appearance-v1.json` must be absolute
HTTPS URLs (the exported bundle uses content-addressed local filenames until
published). The firmware asset manifest remains schema 1 and BMF1 version 1.

## Verification

Automated tests cover settings serialization and HTTP rejection. The BMF1
generator uses Flutter's font engine for glyph coverage and computes the same
CRC32 and little-endian records as firmware. Real device API integration cannot
be verified until firmware implements the documented endpoints.
