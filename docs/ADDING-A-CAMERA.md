# Adding a camera

Photo Super App imports from **any** camera's memory card or USB connection already, because the
importer reads files. What it needs from contributors is *knowledge* of cameras: their EXIF names,
file types, card layout, how RAW and JPEG files pair up, which wireless routes exist, and where the
official firmware pages are. That knowledge lives in two data files, so most contributions need no
Swift at all.

| File | What it holds |
| --- | --- |
| `CameraTransfer/Core/Catalog/CameraCatalog.json` | Brands and models: EXIF Make/Model strings, file types, DCIM folder and file-name patterns, pairing rule, card types, connection routes and their status. Bundled into the app. |
| `tools/firmware/tracked.json` | Cameras and lenses whose firmware the weekly workflow checks. |
| `CameraTransfer/Core/Catalog/FirmwareVersions.json` | Written by the workflow only (do not edit by hand). Bundled into the app. |

The app is **offline**: it only ever talks to cameras on local addresses, and a test
(`CameraTransferTests/OfflineGuaranteeTests.swift`) scans the Swift sources to keep it that way. Web
addresses belong in the JSON data and in docs, never as string literals in Swift.

## 1. Add a model to `CameraCatalog.json`

Find the brand (`"id": "sony"`, `"canon"`, ...) and add an entry to its `models`:

```json
{
  "id": "sony-ilce-7m4",
  "name": "Alpha 7 IV",
  "exifModels": ["ILCE-7M4"],
  "verification": "official",
  "source": "https://support.d-imaging.sony.co.jp/app/sdk/en/index.html",
  "cardTypes": ["CFexpress Type A", "SD"],
  "unverifiedFields": ["cardTypes"]
}
```

Rules (the unit tests enforce them):

- `id`: lower-case letters, digits and dashes, starting with the brand id; unique.
- `exifModels`: the TIFF/EXIF **Model** strings exactly as the camera writes them (check with
  `exiftool -Make -Model photo.jpg`). Add every variant you have seen (`"RICOH GR IIIx"`,
  `"RICOH GR IIIx HDF"`). If you do not know them, leave the list empty **and** add `"exifModels"` to
  `unverifiedFields`. Never guess.
- `verification`: `official` (the manufacturer's own page lists the model; put that page in `source`),
  `community` (an open-source data set such as rawspeed's `cameras.xml`), or `app` (one of the app's
  own cameras; then `appCamera` names its `CameraModel`).
- `unverifiedFields`: every field you filled in from memory rather than a source.
- `testedFirmware` (optional): `{"version": "1.11", "note": "..."}` once someone has tested the app's
  routes with that firmware on a real camera.

Brand-level fields: `exifMakes` (EXIF **Make** strings), `files` (lower-case extensions without the
dot for `raw`, `photo`, `video`, `sidecars`; regular expressions for `dcimFolderPatterns` and
`fileNamePatterns`; the pairing rule and notes; `verified` with a note saying what was checked),
`versionScheme` (how firmware versions compare, see below) and `sources` (URL + what it supports +
the date you read it).

### Routes

Each brand lists `routes`. A route applies to all models unless it has a `models` list; entries
naming a model replace the brand-wide entry of the same kind for that model.

| `route` | Meaning |
| --- | --- |
| `card-reader` | The card in a reader / the Files app. Works for every camera. |
| `usb` | The camera over USB through ImageCaptureCore (PTP or mass storage). |
| `usb-tether` | A desktop tethering SDK (no iOS build). |
| `ftp-push` | The camera uploads to an FTP server (the app runs one). |
| `wifi-api` | An HTTP / PTP-IP API on the camera's Wi-Fi. |
| `bluetooth` | A Bluetooth LE protocol (wake, remote). |

| `status` | Use when | `source` |
| --- | --- | --- |
| `supported-in-app` | The app implements it **today**. | The Swift file, e.g. `CameraTransfer/Core/RicohClient.swift` |
| `protocol-documented` | The manufacturer publishes documentation. | Its URL |
| `community-reverse-engineered` | An open-source project implements it. | The project URL |
| `unknown` | Nothing found. | (none) |

Never mark a route `supported-in-app` unless the code does it; the tests check the cited file exists.

## 2. Test

There is no Mac requirement for data changes: push a branch and GitHub Actions runs
**Build and test** (simulator build plus all unit tests). The catalog tests
(`CameraTransferTests/CameraCatalogTests.swift`) check that the JSON loads, ids are unique, aliases are
non-empty, extensions are lower-case, statuses are valid and every non-unknown route has a source;
add a lookup line for your model to `testLookupByEXIF`. On a Mac, press Cmd-U in Xcode.

## 3. How the wireless clients are structured

Each wireless camera family has a small client in `CameraTransfer/Core/` that implements
`CameraClient` (`ping`, `deviceInfo`, `listPhotos`, `thumbnailData`, `download`, `finishSession`):

- `RicohClient` + `RicohParser` (+ `RicohBLE` for the Bluetooth wake): Ricoh GR `/v1` HTTP API.
- `OlympusClient` + `OlympusParser`: OM System / Olympus OI.Share HTTP (`get_imglist.cgi`).
- `DJI/DJIClient` (+ datalink, BLE wake, R SDK remote): DJI Osmo Action 6, experimental.
- `FTPServer` / `FTPSession`: receives files a camera pushes over FTP (Sony FTP Transfer).

All HTTP goes through `CameraHTTP` and `LocalSession`, which refuse any non-local address
(`NetworkPolicy`). Parsers are pure functions with their own tests built from captured responses, so
a new client can be developed against recorded camera replies before anyone has the camera.
`CameraModel` (in `RemotePhoto.swift`) lists the cameras with their own screens; adding one there is
a UI change and should be discussed in an issue first.

## 4. Best first contributions: officially documented protocols

| Brand | Protocol | Documentation | Notes |
| --- | --- | --- | --- |
| GoPro | Open GoPro (BLE + HTTP on Wi-Fi `10.5.5.9:8080`, or USB) | <https://gopro.github.io/OpenGoPro/> | MIT-licensed, includes media list and download. HERO9 Black and later, MAX 2, LIT HERO, MISSION 1. The best first client. |
| Canon | Camera Control API (CCAPI), HTTP over Wi-Fi | <https://asia.canon/en/campaign/developerresources/camera/cap> | Free developer-programme registration for the reference; CCAPI is activated per camera. Community notes: <https://github.com/camerahacks/canon-api> |
| Sony | Camera Remote SDK / Camera Remote Command (PTP extension) | <https://support.d-imaging.sony.co.jp/app/sdk/en/index.html> | Windows/macOS/Linux SDK, no iOS build; content transfer is supported. FTP Transfer bodies: <https://support.d-imaging.sony.co.jp/app/transfer/en/devices/cameras.php> |
| DJI | R SDK over Bluetooth LE | <https://github.com/dji-sdk/Osmo-GPS-Controller-Demo> | Osmo Action 4 / 5 Pro / 6 and Osmo 360; the app already uses it for the Action 6 remote. |
| Fujifilm | Camera Control SDK | <https://www.fujifilm-x.com/special/camera-control-sdk> | USB or TCP/IP; no iOS build. |
| Panasonic | LUMIX SDK (USB tether, Windows) | <https://av.jpn.support.panasonic.com/support/global/cs/soft/tool/sdk.html> | Wi-Fi `cam.cgi` is community-known (libgphoto2 `camlibs/lumix`). |
| Nikon | FTP upload (Z9, Z8, Z6III, Z5II) | Each camera's online manual at onlinemanual.nikonimglib.com | Uses the app's FTP server; untested. |

Before you copy anything from another project, check its licence (the app is GPL-3.0) and add it to
`THIRD-PARTY-NOTICES.md`.

## 5. Firmware checks

The app never checks for firmware online. Instead the **Firmware check** workflow
(`.github/workflows/firmware-check.yml`) runs weekly in GitHub Actions:

1. `python3 -m unittest discover -s tools/firmware -p "test_*.py"` runs the page-parser tests
   against saved pages in `tools/firmware/fixtures/`.
2. `tools/firmware/firmware_check.py` downloads each official page in `tracked.json` (one request per
   page, robots.txt respected, a pause between requests, identified as this project's checker),
   parses the newest version, and writes `FirmwareVersions.json` with a status per product:
   `ok`, `fetch-failed`, `parse-failed` or `manual`. It never guesses a version; a failed check keeps
   the last good values with their original date.
3. If a fact changed (a version, status, date of release or address; not just the check date), it
   pushes the branch `firmware-data` and opens a pull request (never a commit to `main`), and opens
   or updates an issue "Firmware: <camera> <version> released; check app compatibility" per new
   version (for DJI, per new release notes). Without permission to open pull requests or issues, it
   prints the diff and the notices in the job summary instead. Because date-only runs change nothing,
   the `checked` date in the app's data is the last check that found a change.

Pushing a change under `tools/firmware/` runs the same job as a dry run (tests and a check, nothing
published). `firmware_check.py --offline-fixtures DIR` reads saved pages instead of the web, and
`--dump-pages` prints trimmed copies of the fetched pages to the log for writing a new parser.

| Product | Page | Read |
| --- | --- | --- |
| Ricoh GR IV | ricoh-imaging.co.jp English support page | automatically (`ricoh-support`) |
| Sony ILCE-7CR and FE lenses | support.d-imaging.sony.co.jp firmware page per model | automatically (`sony-dimaging`; lenses use versions such as `02`) |
| DJI Osmo Action 6 | dji.com downloads page | manual: the version is inside a PDF; the newest release notes link and date are recorded |
| OM System OM-3, OM-5, M.Zuiko lenses | OM System support download page | manual: OM System ships firmware through OM Workspace and the page lists no versions |

To track a product, add it to `tools/firmware/tracked.json`:

```json
{"id": "ricoh-gr-iv", "kind": "camera", "brand": "Ricoh", "name": "GR IV",
 "catalogModelId": "ricoh-gr-iv", "parser": "ricoh-support",
 "pageURL": "https://www.ricoh-imaging.co.jp/english/support/digital/gr4_s.html"}
```

Lenses use `"kind": "lens"` and `exifLensModels` (the EXIF LensModel strings) instead of
`catalogModelId`; set `"exifLensModelsVerified": false` until someone has checked them in a real file. If no parser fits the page, use `"parser": "manual"`: the workflow then records the
page for a person to check instead of scraping it badly. To add a parser, write a function in
`firmware_parsers.py` that raises `ParseError` whenever the page is not exactly as expected, save a
trimmed copy of the page under `fixtures/` (no scripts or tracking code), and add a test.

In the app, `FirmwareAdvisor` compares the bundled data with the version a camera reports (EXIF
Software of imported files, or the Ricoh `/v1/props` firmware field) using the brand's
`versionScheme`: `decimal` (`1.1` = `1.10` < `1.2`, used by Ricoh, Sony, OM System) or `components`
(`1.2` < `1.10`).
