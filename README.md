# EspOS Tether

**EspOS Tether** is a shared Flutter companion for Android and Linux desktop. It edits the
appearance of the EspOS 240×240 clock, previews it in a circular
display, imports local TTF/OTF fonts, rasterizes clock/date text and official
Nerd Font status glyphs into antialiased BMF1/BMF2 batches without Pillow, converts wallpapers to RGB565
big-endian, and exports a deployable asset bundle with SHA-256 content names.
The appearance editor does not handle Wi-Fi credentials. The separate
first-time installation wizard can send them directly to a USB-paired device;
credentials are not persisted by the companion app.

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

The v1 JSON-lines protocol is implemented for USB serial at 115200 baud and
authenticated WSS at `wss://<device>:443/api/v1/serial`. Pair each device over
USB first: Tether reads the device ID, SHA-256 TLS certificate fingerprint,
and pairing token over the attached serial console, authenticates, and stores
the pairing in platform secure storage. Wi-Fi connections require a saved
pairing and enforce the exact certificate fingerprint; there is no
accept-any-certificate or cleartext fallback. The firmware also exposes
`GET /api/v1/device` for device metadata.

The Linux desktop build uses libserialport; Android uses the Android USB host
serial API and prompts for USB access. Refresh the USB device list after
connecting the board. The Wi-Fi host field accepts a device hostname/IP, with
an optional port. Bonjour/mDNS discovery is not wired into this UI yet.

For first-time installation, open **First-time setup wizard · USB only** and
select the connected USB device. The device requests admin and Wi-Fi passwords
in private, obscured prompts; values use dedicated secret frames and never enter
shell text or command history. SSID and timezone settings use the shared config
registry. Credentials travel only over paired USB and are never sent through the
recovery AP.

**Runtime settings & terminal** exposes the device registry's list/get/set/reset,
diff/save operations and the remote shell over paired USB or authenticated WSS.
Firmware owns validation and persistence. **Theme sources** edits the supported
manifest/repository/branch registry keys. Unsupported registry entries remain
visible but disabled.

**Backup & recovery** exports and restores non-secret settings through the
paired authenticated USB/WSS registry connection. Backups are tied to the
device ID; Wi-Fi/admin credentials and raw flash contents are excluded. Restore
is confirmed and applies settings sequentially, so an interruption can leave a
partial restore. Full-flash backup/restore is not supported, and Tether never
sends backup requests to the recovery AP.
Appearance editing in the visual preview remains local unless supported
appearance registry entries are reported by the device. Production OTA trust
still needs a separately provisioned production signing root.

## Verification

Automated tests cover JSON-lines secret prompting/cancellation, the runtime
config UI and output codec, theme management, backup/recovery gating,
setup wizard, settings serialization, HTTPS rejection, palette hosting, and
BMF1/BMF2 generation. The BMF1
generator uses Flutter's font engine for glyph coverage and computes the same
CRC32 and little-endian records as firmware. Hardware checks are documented in
the firmware OTA safety notes.
