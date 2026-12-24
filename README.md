# Camera Transfer

An iPhone app (Swift + SwiftUI, iOS 17+) that copies photos and videos (JPEG, RAW, video) from:

- **OM System OM-3**: the app connects to the camera's own Wi-Fi network over HTTP.
- **OM System OM-5**: assumed to use the same Wi-Fi protocol as the OM-3 (unverified on an OM-5). It is a separate camera in the app with its own folder, address setting and history.
- **Ricoh GR IV**: the app pairs with the camera over Bluetooth LE, wakes its Wi-Fi, joins that network, then downloads over HTTP.
- **DJI Osmo Action 6**: import from its microSD card in a card reader, or from the camera connected by USB-C in USB Mode (the dependable route). A Bluetooth **Remote** uses DJI's official remote protocol. **Wi-Fi transfer** is experimental: it uses DJI Mimo's media protocol as reverse-engineered by the community, and has not been tried with this app on a real Action 6.
- **Sony A7CR (ILCE-7CR)**: the camera's built-in *FTP Transfer* feature sends files to a small FTP server that runs inside the app.

The app has five tabs: **Cameras** (one row per camera, in the order above, with how it connects and its current status; tap a row to open that camera's screen, and the last one you opened reopens at launch), **Import** (memory cards and cameras connected by USB, see below), **Library**, **Cull** (picking the sharp frames of bursts) and **Settings**. Leaving a camera's screen does not stop anything: an armed auto-transfer, a running FTP server or an import keeps running.

By default the app **does not read your photo library**. Files go into the app's own Documents folder, which you can see in **Files > On My iPhone > Camera Transfer**. You can also add files to Photos, either one by one or automatically after each download. That uses *add-only* permission, so the app can add photos but can never see the ones already there. You can choose **Full library (offline)** access in Settings to get import albums and "already in Photos" detection (see "Photos library access").

There are no analytics, no accounts and no third-party libraries (a few protocol details and test captures come from MIT-licensed open-source projects; see [THIRD-PARTY-NOTICES.md](THIRD-PARTY-NOTICES.md)). The app makes no network requests except to your camera on the local network, and this is enforced in code and by tests (see "Offline by design"). Bluetooth is used to switch on the Ricoh's Wi-Fi and read its battery, and to remote-control the DJI Osmo Action 6 and ask it for its Wi-Fi details.

Optional **auto-transfer modes** send the full-size JPEG of each new shot straight to Photos (add-only) while both batteries are healthy (see below).

Optional **RAW catch-up** (Library tab) pairs the RAW files that turn up later (from a card reader, a folder or the camera) with the field JPEGs already in Photos. It and culling photos already in Apple Photos (Cull tab) are the only features that ever ask for more than add-only access: RAW pairing only if you turn it on (see below), culling only when you choose Apple Photos as its source.

---

## Build and run

1. You need a Mac with **Xcode 16 or later**.
2. Open `CameraTransfer.xcodeproj`.
3. Select the **CameraTransfer** target > **Signing & Capabilities**:
   - Choose your **Team**. A free personal Apple ID works, but apps signed that way stop working after 7 days, so you have to rebuild and reinstall them. A paid developer account lasts a year.
   - Change the **Bundle Identifier** from `com.example.CameraTransfer` to something unique, e.g. `com.yourname.CameraTransfer`. Also change the test target's bundle id, or just leave it, since tests run in the Simulator.
4. Connect your iPhone, select it as the run destination and press **Run** (Cmd-R).
   The first time, you may need to turn on **Developer Mode** on the iPhone (Settings > Privacy & Security > Developer Mode), and trust the developer certificate (Settings > General > VPN & Device Management).
5. Unit tests: choose an iPhone Simulator and press **Cmd-U**.

### Hotspot Configuration entitlement (automatic Wi-Fi joining)

The app asks iOS to join the Ricoh's Wi-Fi for you with `NEHotspotConfiguration`. That needs the **Hotspot Configuration** capability, which is declared in `CameraTransfer/CameraTransfer.entitlements` and wired up through `CODE_SIGN_ENTITLEMENTS`.

- With a paid developer account, Xcode's automatic signing should add the capability for you.
- With a **free personal team**, this capability may not be available (unverified). If signing fails with an error that mentions `com.apple.developer.networking.HotspotConfiguration`, remove it:
  1. Target **CameraTransfer** > **Signing & Capabilities**: delete the *Hotspot Configuration* capability if it is listed, **or**
  2. Build Settings: clear **Code Signing Entitlements** (`CODE_SIGN_ENTITLEMENTS`). You can also delete the key from `CameraTransfer.entitlements`. If you use XcodeGen, remove the `CODE_SIGN_ENTITLEMENTS` line from `project.yml`.

  The app still works without it. When automatic joining fails for any reason, it shows the network name and a **Copy password** button so you can join in Settings > Wi-Fi, then tap **Continue**.

### If the project does not open (XcodeGen fallback)

The `.xcodeproj` file was written by hand in the Xcode 16 "synchronized folders" format. If Xcode refuses to open it, you can regenerate it from `project.yml`:

```sh
brew install xcodegen
cd CameraTransfer        # the folder that contains project.yml
xcodegen                 # overwrites CameraTransfer.xcodeproj
```

You can also make a new iOS App project called `CameraTransfer` in Xcode (SwiftUI, Swift). Then drag the `CameraTransfer/Core` and `CameraTransfer/UI` folders and `CameraTransferApp.swift` into it, set *Info.plist File* to `CameraTransfer/Info.plist`, and set the deployment target to iOS 17.

---

## Using it

When the app first touches the network, iOS asks whether it may "find and connect to devices on your local network". Tap **Allow**, or nothing will work. You can change this later in Settings > Privacy & Security > Local Network.

### Ricoh GR IV

On stock firmware the GR IV's Wi-Fi cannot be started from the camera menu. A paired phone has to ask for it over Bluetooth LE, and this app does that.

**One-time pairing.** According to public reverse engineering (not yet confirmed with this app on a real camera), the GR IV uses standard Bluetooth LE Secure Connections with Numeric Comparison. It accepts a pairing request **only** while its screen shows "Start pairing. Connect to the camera from GR WORLD."; at any other time it refuses, disconnects, and repeated attempts can lock it out for a while. The QR code on the camera's pairing screens is only a download link for Ricoh's GR WORLD app.
1. On the camera: MENU > **Wireless Communication** > **Action Mode** > On.
2. If this iPhone was paired before: delete it under the camera's **Paired Devices**, and forget **GR_xxxxxx** in iOS Settings > Bluetooth.
3. On the camera: **Pairing** > **Execute Pairing**, then press OK past the "Install and start GR WORLD" screen(s) until it shows **"Start pairing. Connect to the camera from GR WORLD."**
4. In the app (Cameras > Ricoh GR IV > *Bluetooth pairing*), tap **Pair camera**.
5. iOS shows a **Bluetooth Pairing Request** with a 6-digit code. Check that it matches the camera, tap **Pair**, then press OK on the camera.

The app makes exactly one protected request per tap (it reads the camera's serial number, which is what makes iOS ask for pairing) and waits up to 90 seconds with the link open. It never retries by itself and enforces 15 seconds between attempts. After pairing it registers the phone's name with the camera. If the camera or iOS later drops the pairing, the app says so and offers **Clear pairing**; forget the camera in iOS Settings > Bluetooth and pair again.

The **debug log** shows every Bluetooth step: advertisement data, every service (labelled Camera Information, Camera, Shooting, GPS, Bluetooth control, WLAN control) and characteristic with its properties, Device Information values, and the exact error domain and code of each failure. **Share log** (or Copy) sends the full log with the app version, iOS version and device model at the top.

**Scan camera QR code** (on the GR IV, OM-3 and OM-5 screens) reads a QR code shown by the camera with the iPhone's camera, shows the raw text and hex, adds both to the debug log and keeps the last one. The code may contain a password for your camera, so share it with care. On the OM-3 and OM-5, a code in the OM System "OIS1"/"OIS3" format (format as documented by the open-source project olympus-view-and-delete; verified there for a TG-6 and an OM-1, not yet for the OM-3/OM-5) or a standard `WIFI:` code is decoded and the app offers to join the camera's Wi-Fi (with the manual-join fallback).

**Every time**
1. Tap **Connect**. The app reconnects to the paired camera (retrying every 3 s, growing to 15 s, for up to 2 minutes; if the first link after a wake-up drops it reconnects once), wakes the camera's Wi-Fi over Bluetooth and reads its network name and password. If the first Wi-Fi join fails, it waits 15 seconds and tries once more. Then it joins the network (iOS asks you to confirm) and waits for the camera to answer. Finally it shows the model, firmware and files, from both internal memory and the SD card; the battery is shown in the status bar at the top of the screen.
2. If automatic joining is not possible (no entitlement, or the password came back unreadable/encrypted), the app shows the network name and a **Copy password** button. Join in Settings > Wi-Fi, come back and tap **Continue**.
3. Filter, select and download as before. Files are saved to `Camera Transfer/Ricoh GR IV/<storage>/<camera folder>/`.
4. **Disconnect** ends the camera's Wi-Fi session (`/v1/device/wlan/finish`) and asks the camera over Bluetooth to switch Wi-Fi off.

**Connect without Bluetooth** skips the Bluetooth step if the phone is already on the camera's Wi-Fi, and is also how you test against the mock server. The debug log at the bottom of the tab shows every Bluetooth and network step, including any extra Wi-Fi characteristics the camera exposes.

The default camera address is `http://192.168.0.1`. You can change it in Settings.

### OM System OM-3 and OM-5

1. On the camera, start the smartphone Wi-Fi connection (MENU > Setup > Wi-Fi/Bluetooth settings). The camera shows its SSID and password (and a QR code). Choose the private / Wi-Fi option if it asks.
2. Join that network in **Settings > Wi-Fi** on the iPhone, or use **Scan camera QR code**.
3. Open **Cameras > OM System OM-3** (or OM-5), tap **Connect**, then select and download files as for the Ricoh.
4. Files are saved to `Camera Transfer/OM System OM-3/<camera folder>/` (or `OM System OM-5/`).

Both default to `http://192.168.0.10`, each with its own setting. The OM-5 steps are assumed to match the OM-3's and are unverified. Because both cameras use the same protocol and address, the app checks the model name the camera reports and refuses to store one camera's files as the other's. When the reported name is not recognisable, auto-transfer runs only for the one you last connected to by hand.

### DJI Osmo Action 6

The DJI screen has three parts. The camera must have been activated once in DJI Mimo (a one-time step the camera requires), and its wireless connection must be on (swipe down > Settings > Wireless Connection).

**Import from card or USB (dependable).** Put its microSD card in a card reader, or connect the camera with a USB-C cable and turn on **USB Mode** on the camera (swipe down > Settings > USB Mode). The entry at the top of the DJI screen opens the **Import** tab, which finds either automatically; see *Import tab* below.

**Remote (DJI's official protocol, Bluetooth).** Tap **Connect remote**. The first time, the camera shows a prompt: confirm it on the camera. Later connections are accepted without a prompt. The remote shows the camera's mode, resolution and frame rate, battery, storage left and recording state where the camera reports them, and offers **Shutter** (a press of the camera's shutter button: a photo in photo mode, start/stop otherwise), **Start recording**, **Stop**, **Mode** and **Sleep**. It is written from DJI's published R SDK protocol (Osmo-GPS-Controller-Demo), which lists the Action 6. Reports from other projects suggest an Action 6 may send only its mode name and parameter line, not the numeric status; then storage shows "not reported" and the battery "—" (unless the camera's separate battery push arrives). The actions are exposed through a small protocol (`DJIRemoteControlling`) so a future Apple Watch app can call them.

**Wi-Fi transfer (experimental).** Tap **Connect**. Over Bluetooth the app pairs with the camera (the first time the camera asks you to confirm), wakes it and reads its Wi-Fi name and password, asks iOS to join that network (confirm **Join**; if that is not possible, the manual-join card shows the network and password), then opens the camera's UDP "datalink" (port 9004, after a short TCP connection to port 7001), puts the camera in playback mode, pages through the file lists of the SD card and the internal storage (45 files per page) and shows them in the usual grid. Files download over HTTP (`http://192.168.2.1/v2?storage=N&path=...`) straight to disk, resuming with HTTP Range requests if the connection drops. Photos (JPG), RAW (DNG, found next to a JPG shot in JPEG+RAW mode, which the camera does not list) and videos (MP4) are shown; the low-resolution .LRF proxies are not. Thumbnails come from the camera's own `MISC/THM` files. Filters, *All new*, the auto-transfer modes (the camera battery comes from the camera's own status pushes; see "Camera battery readings" under Status and known unknowns), *After download, also add to Photos* and RAW catch-up's camera route work as for the other cameras. Videos are added to Photos only when **Also add videos downloaded over Wi-Fi (DJI) to Photos** (in the Import tab's import options, off by default) is on and the importer's **Import** choice includes videos. **Disconnect** takes the camera out of playback mode; there is no documented command to switch its Wi-Fi off, and its access point goes to sleep by itself when idle. **Connect without Bluetooth** opens the Wi-Fi session when the iPhone is already on the camera's network.

What is official and what is not:

| Part | Source | Status |
| --- | --- | --- |
| Remote: connection, status, shutter, record, mode, sleep | DJI's R SDK protocol documentation (Osmo-GPS-Controller-Demo) | Official, untested with this app on a device |
| Bluetooth pairing, wake, Wi-Fi name and password | Community reverse engineering (osmo-sync, Osmosis) | Experimental |
| UDP datalink, playback mode, media list | Community reverse engineering (osmo-sync, Osmosis) | Experimental |
| HTTP downloads, thumbnails, DNG files | Community reverse engineering (osmo-sync, Osmosis) | Experimental |

A DJI firmware update can break any experimental part. Limits from iOS:

- An iPhone cannot wake a sleeping camera: DJI's wake-up is a Bluetooth broadcast with custom manufacturer data, which iOS apps cannot send. Wake the camera with one of its buttons.
- iOS does not give apps the phone's Bluetooth MAC address, which DJI's remote connection request carries. The app makes up a random, locally administered MAC and device id once per install (as osmo-sync does), and the camera remembers the remote by those. The media path pairs with a random 32-character identifier made once per install; **Pair with the shared identifier** (under Wi-Fi transfer) sends the identifier other third-party apps use instead, as a fallback.
- The app cannot choose the Bluetooth packet size (MTU); iOS negotiates it and the log shows it. Frames are split to fit.
- The remote and the Wi-Fi transfer never use the camera's Bluetooth at the same time (DJI's two protocols are not mixed on one connection); connecting one disconnects the other.

The **debug log** at the bottom of the DJI screen shows every Bluetooth frame sent and received in hex (frequent status pushes are sampled), Bluetooth errors with their domain and code, the datalink's handshake, registration, playback and list steps, and HTTP status codes. The Wi-Fi password is never logged in full (only its last two characters). **Share log** sends it with the app version, iOS version and device model.

### Import tab (memory cards and USB cameras)

The **Import** tab is the one importer for everything that comes in by cable. The **Import from card or USB** entries (at the top of the DJI screen, and at the bottom of the OM-3, OM-5 and GR IV screens) open it.

**Sources and detection**
- A memory card in a USB-C card reader, or a camera connected with a USB-C cable (in storage, MTP or PTP mode), is detected automatically with Apple's ImageCaptureCore framework (`ICDeviceBrowser`) and shown at the top of the tab; no folder picking. The app asks iOS for access to connected cameras' contents once (`requestContentsAuthorization`); iOS uses the camera usage description for this.
- **Choose folder...** is the second source type for anything the device browser does not show: pick the card, its DCIM folder or any folder in the Files picker (remembered for next time). Subfolders are searched; proxies and sidecars (.LRF, .THM, .SRT, .AAC, .WAV) and hidden files are ignored.
- Both kinds of source sit behind one `ImportSource` protocol (list, thumbnail, metadata, copy original to a file with progress, delete).

**Browsing**
- Grid grouped by capture day with section headers (**Select** in a header selects that day). Pinch to change the thumbnail size; at the smallest sizes the grid groups by month, then by year. Thumbnails load lazily with a bounded memory cache and a 300 MB disk cache.
- Tap a photo for a full-screen preview: swipe between items, tap to hide the controls, (i) for the EXIF inspector (camera, lens, exposure, aperture, ISO, focal length, date, whether there is a location, size, dimensions, and which camera it will be filed under).
- **Select**, then tap, or drag sideways across thumbnails to select a range; Select All / None; the selected count and size are shown. With nothing selected, Import takes everything shown.
- On iPad (full width) the grid sits beside a large preview with the inspector; drag the divider to resize.
- **Filter**: photos / RAW / videos, file extension, camera model, date range, and **Only not yet imported** (on by default).

**Importing**
- Before starting you see the counts and sizes per kind, the source, the destination and a space estimate (information only). Options (remembered): what to import (everything, RAW only, JPEG only, photos only, videos only); RAW+JPEG as **one Photos item** (default, ORF preferred over ORI) or as separate items; skip RAWs whose JPEG the app already put in Photos (RAW catch-up pairs those instead; on by default); destination **Photos library** (default; with Full library access into an album), **this app's folder** (`<camera or Other camera>/Imported/<date>/`), or **Share...** (the original files are offered in the share sheet; nothing is recorded or deletable); optionally also keep a copy in the app's folder.
- Items are imported one by one in capture-time order. Originals are copied unchanged, in 4 MB chunks from file URLs (never loaded into memory), so multi-GB videos work and **Stop** reacts within a chunk; partial files are removed.
- **Robustness**: after every item its result is appended to a journal on disk, and every verified file goes into the import ledger. A copy counts as done only after its size matches and Photos confirms the new item. If the app is killed, crashes, the cable is pulled or you stop, the import can be **resumed** and never imports a finished item again. A failing item is listed with its reason and the next one continues; **Retry these** tries the failed and skipped ones again.
- **Free space**: there is never a blanket "not enough space" error. Before each item the app compares its size (twice for Photos, which keeps its own copy) plus 300 MB with the volume's real available capacity; an item that does not fit is skipped with the reason and the import carries on.
- **Already imported** is recognised by original file name + capture time to the second + size (or path + size + modification time when the date is unknown), from several pluggable sources: this importer's ledger, the old card import's history, and every photo the app added before (auto-transfer, downloads, RAW catch-up), plus, with Full library access, the whole Photos library. Such items are marked and hidden by default. A shot whose field JPEG you deleted from Photos counts as unwanted.
- **In the background**: on iOS 26 and later the import runs as a continued background task with the system's progress display (you can cancel it there). On older systems the current item finishes after you leave the app and the import resumes when you come back.
- **Delete from card after import** (off by default, and off again for each new card unless you choose to remember it): after the import, a button shows how many files can be deleted; you confirm the count. Only files whose import was verified in that session are deleted; locked cards and cameras that refuse are reported.
- A summary (imported, already imported, skipped for space, failed, deleted from the card) and a persistent import log (Settings > Logs and Troubleshooting > Import Log, with Share); the Cull Log sits beside it.
- Imported photos are filed under a camera when the EXIF model is one of the app's cameras (OM-3, OM-5, GR IV, A7CR, Osmo Action 6), so the Library and RAW catch-up keep working; otherwise under "Other camera".

Limits: the importer is **untested on real devices and cards**. ImageCaptureCore on iOS documents no file-size or count limits, but its behaviour with each camera's USB modes is unknown (see "Status and known unknowns"). Progress also shows as a **Live Activity** on the Lock Screen and in the Dynamic Island (iPhone; title, count or percent, phase, time left, and Paused / Needs you / Done), drawn by the small CameraTransferLiveActivity widget extension. It is updated only by the app on the device (no push, no network), at most every few seconds; when iOS suspends the app it reads "Paused". If Live Activities are switched off in Settings, nothing changes otherwise. On iOS/iPadOS 26 the system's own background-task progress can appear beside it. Albums: see below.

### Sony A7CR (FTP)

The A7CR does not serve files over HTTP. Instead, it *sends* files to an FTP server, and the app is that server.

1. Put the iPhone and the camera on the same network. Either:
   - turn on **Personal Hotspot** on the iPhone and connect the camera to it (camera MENU > Network > Wi-Fi > Access Point Set.), or
   - connect both to the same Wi-Fi router.
2. In the app's **A7CR** tab, turn the **FTP server** on. The tab shows the IP address(es), port (default **2121**), user name and password. A random password is created on first launch; you can change it in Settings.
3. On the camera, go to MENU > Network > Transfer/Remote > **FTP Transfer Func.** > **Server Setting** and pick a server slot. Enter:
   - **Host name**: the address the app shows. On Personal Hotspot it is usually `172.20.10.1`.
   - **Port**: 2121 (or whatever the app shows)
   - **User / Password**: as shown in the app
   - **Passive Mode**: On
   - **Secure Protocol**: Off
   - Directory: leave empty
4. Turn on FTP Function, select that server slot, then use **FTP Transfer** to send images (choose JPEG, RAW or both). **Auto FTP Transfer** can send each shot as you take it.
5. **Keep the app open in the foreground** while files transfer. iOS suspends background apps, and that stops the server. The screen does not auto-lock while the server runs.
6. Received files appear in the activity log and in `Camera Transfer/Sony A7CR/`.

Sony's menu names differ slightly between firmware versions. Look for "FTP Transfer" under the Network menu.

### Auto-transfer modes

Pick a mode at the top of any camera tab or in Settings:

| Mode | Auto-transfer runs while |
| --- | --- |
| Off (the default) | never (auto-transfer off) |
| Default | phone **and** camera battery are both above 75% |
| Battery saver | both above 90% |
| Gonna charge soon | both above 25% |

Thresholds are strictly "above": at exactly 75% Default pauses. A phone that is charging always passes the phone check. In the Simulator the phone battery is unknown, which is allowed. The app always shows why it is running or paused, e.g. "Paused: phone at 62%, Default mode needs above 75%."

- **What is sent:** only the full-size JPEG of each new shot (no RAW, no video). It goes straight into Photos with add-only access, which the app asks for when you first pick an auto mode.
- **Keep a copy in the app folder** (Settings, off by default): when off, the app's own copy is deleted once it is safely in Photos. If adding to Photos fails, the file is kept and the error is shown.
- **Only new shots:** when you switch an auto mode on, the next listing records what is already on the card. Those files are never auto-imported.
- **Ricoh:** when the camera is switched on (Bluetooth notification) or the app comes to the foreground, the app wakes Wi-Fi, joins, then checks for new JPEGs every 3 seconds. Camera battery comes from the GR IV's Bluetooth Battery Level characteristic or the `battery` field of `/v1/props`.
- **DJI Osmo Action 6 (experimental):** after it has paired once, the app runs the Bluetooth wake, joins the camera's Wi-Fi and opens the datalink when the app comes to the foreground, then re-reads the newest page of the file list every few seconds. Camera battery comes from the camera's battery push (Bluetooth or the Wi-Fi datalink); until one arrives it is unknown.
- **OM-3:** join the camera's Wi-Fi manually. The app then polls the same way. The OM-3's battery cannot be read, so **Allow when camera battery is unknown** (Settings, on by default) decides.
- **Sony:** with an auto mode on, each JPEG the camera sends over FTP is added to Photos. Only the phone battery is checked. When it is too low, the FTP server stops and restarts by itself when the battery allows again. On the camera, turn on **Auto FTP Transfer** and set the transfer target to **JPEG only**.
- **Background limits:** iOS does not let this run hands-off in the background. A file in progress can finish briefly after you leave the app, but iOS drops the camera Wi-Fi about a minute after the app leaves the foreground, and the FTP server stops too. Keep the app open while transferring.

### Library tab

- Browse saved files for each camera. Thumbnails come from ImageIO, which uses the JPEG previews embedded in DNG, ARW and ORF files.
- Tap a file for a QuickLook preview. Long-press for **Share**, **Save to Photos (add-only)** and **Delete**.
- Tap **Select** to share, save or delete several files at once. If you save a JPEG and a RAW with the same name together, Photos stores them as a single RAW+JPEG item.

### Cull tab (picking the sharp frames of bursts)

The **Cull** tab groups shots into bursts and suggests the sharpest, best frames of each one, so long wildlife bursts can be thinned out quickly. It runs entirely on the device with Apple's frameworks (Vision, ImageIO, Core Graphics); there are no downloaded or bundled models and the app makes no network connections.

**Sources:** a card, USB drive or folder (Files picker; subfolders are searched; remembered for **Open again**), the app's own Library, or Apple Photos. A RAW and a JPEG/HEIF with the same name in the same folder are one shot (OM System ORF+ORI+JPG too).

**How it works**

1. **Bursts.** Frames of one camera (EXIF model) are grouped by capture time including sub-second EXIF (SubSecTimeOriginal, and OffsetTimeOriginal when present). A frame joins the burst if the pause before it is at most max(0.6 s, 3 × the burst's median frame interval), and the file counter (last 4 digits of the name, wrapping at 9999) continues. A run is split where Vision's image feature print shows a scene change, and consecutive near-identical bursts a few seconds apart are merged. Singles are bursts of one.
2. **Per frame** (from the JPEG, or the RAW's embedded preview, at about 2048 px; RAWs are never demosaiced in bulk): the subject is found with Vision's foreground instance mask (iOS 17), else objectness saliency, else a centre-weighted region. Focus is measured on the luminance inside the subject: Sobel gradient energy at two scales with the estimated sensor noise subtracted (so high-ISO grain does not count as detail), normalised for brightness. Also measured: whole-frame and background sharpness (to catch "background in focus, subject soft"), a motion-blur hint (gradient direction anisotropy), clipped highlights/shadows on the subject, subject size and whether it touches the frame edge, face capture quality for people shots, and Apple's aesthetics score on iOS 18 and later.
3. **Ranking** is relative within each burst: a frame is "soft" compared with its siblings. Sharpness on the subject dominates, with penalties for motion blur, clipped highlights, a cut-off subject or a sharper background, and small bonuses for a larger subject and aesthetics. Suggestions: **Best pick** (1 for bursts of up to 5 frames, 2 up to 20, 3 beyond; adjustable), **Keep candidate** (close to the best; the strictness slider sets how close), **Near-duplicate** of a better pick, **Soft**, and **Unusable** (an absolute floor only for black/white or detail-free frames).

Results are cached on the device (Application Support/Culling, keyed by file name + capture time + size, or by Photos identifier + modification date), so re-opening a card or resuming after the app was closed is instant. Analysis runs a few frames in parallel; bursts can be reviewed as soon as they are analysed. Keep the app open while it analyses (the screen stays on).

**Reviewing:** each burst shows its suggested picks and counts. In a burst: filmstrip with badges (sharpness rank, suggestion, decision), a large image with pinch zoom, **100% on subject** (or double-tap; one image pixel per screen point, review images are capped at 5000 px), and **Compare** (two frames side by side with synchronised zoom and pan). **Keep / Reject / Clear** buttons, swipe up to keep and down to reject (at fit size), left/right for frames; **Accept suggestions** and **Reject all but picks** for the whole burst. On iPad with a keyboard: P keep, X reject, U clear, ←/→ frames, ↑/↓ bursts, space 100%, C compare, Return or Tab next burst. **Details** shows the measured values behind each suggestion; **Tuning** changes strictness, picks per burst and burst-gap sensitivity and re-ranks instantly from the cache.

**Decisions** (keep / reject / undecided) are saved per shot across launches. Nothing happens to files or photos until you choose an action:

- Card or folder: **Add keepers to Photos** (add-only; RAW+JPEG as one item, the ORF for ORF+ORI), **Copy keepers to the app's Library**, and, only if **Offer to delete rejects from cards** is on in Settings, **Delete rejects from the card** (only shots you marked reject; read-only cards are reported).
- App Library: **Delete rejects** and **Add keepers to Photos**.
- Apple Photos: with **Full access** the app lets you choose recent photos, a day, a date range, this app's own imports or an album (optionally without Favorites). With **Limited access** you pick photos in iOS's picker. With add-only access the app explains what it needs and can ask. Images are requested from this device only; originals that are only in iCloud are judged from a smaller local copy (marked lower confidence) or skipped, unless **Allow Photos to download iCloud originals** is on (then Apple's Photos downloads them, not this app). **Apply without deleting** (the default) adds rejects to the album "Cull – Rejects" and keepers to "Cull – Keepers" (Full access only) and can mark keepers as Favorites or, on iOS 27, give unrated keepers 1 star. **Delete rejects** is a separate button: one request that iOS confirms; deleted photos stay in Recently Deleted for about 30 days.
- **Export**: a CSV of every file's decision and suggestion, or a plain list of keepers and rejects.

**Limits:** it judges sharpness and obvious faults, not the decisive moment, pose or expression: always look at the picks. Subject detection can miss small, distant or camouflaged animals; then the centre of the frame is judged, which the details show. Scores are only comparable within a burst. The thresholds are first guesses and **none of this has been tried on a real device or real wildlife bursts yet.**

### RAW catch-up and pairing

In the field, auto-transfer puts the JPEG of each shot into Photos straight away. Days later the RAWs (ORF/ORI from the OM-3, DNG from the GR IV, ARW from the Sony) become available. iOS has **no API to attach a RAW to an existing Photos item**, so RAW catch-up creates a **new** RAW+JPEG item, copies over what it can from the field JPEG (favorite, hidden, location, date, and on iOS 27 and later also the caption, keywords and star rating) and then deletes the field JPEG.

Open it from the top of the **Library** tab:

1. **RAW pairing** (also in Settings) is **off by default**. Turning it on asks iOS for Photos access. Either works: **Limit Access...** with **no photos** selected lets the app see only the photos it added itself; **Full Access** works too (and is what "Full library (offline)" uses). If access is refused, the switch turns itself off and the rest of the app keeps working with add-only access exactly as before. The status is re-checked when you come back to the app.
2. **Choose a source**: **Choose card or folder...** opens the Files folder picker (pick the SD card in a card reader, or its DCIM folder; subfolders are searched). The folder is remembered for **Scan again**. Or use a **connected** GR IV / OM-3 / DJI Osmo Action 6 (connect in its tab first; the DJI route is experimental); the app lists the RAWs on the camera and downloads only the ones it needs. The Sony sends files by FTP, so use a card reader for ARW files.
3. The app shows a **plan** before doing anything: how many RAWs will be paired, skipped because the JPEG was edited, added as new items, are already paired, or are ambiguous, each with an expandable list of file names.
4. **Run**. For each RAW matched to an untouched field JPEG, one new item is created with the JPEG (the sibling JPEG from the card/camera, or else the original exported from Photos) as the main photo and the RAW as its alternate. When all are created, iOS asks **once** to delete the replaced field JPEGs. Deleted items stay in Photos' **Recently Deleted** album for about 30 days. If you decline, nothing is lost: both versions stay in Photos, and **Remove replaced JPEGs** offers the deletion again later without creating duplicates.

How matching works: the file name without extension (e.g. `P1010001`) **and** the capture time (EXIF DateTimeOriginal, within 3 seconds) must agree, because camera file numbers wrap around after 9999. When a capture time is not known precisely (file date, camera listing), the same calendar day is required instead; when it is not known at all, the name alone decides. Several possible matches are left alone ("ambiguous").

Rules:

- **Deleting a field JPEG means you don't want that shot.** If you deleted a field JPEG from Photos, its RAW is left out completely (not added to Photos, not copied to RAW Originals), now and in later runs. The plan and the result show how many were skipped this way. This overrides "Also import RAWs that have no field JPEG", which only applies to RAWs that never had a field JPEG.
- **Edited photos are never replaced.** If you edited a field JPEG in Photos, its RAW is copied to **Files > Multi-Camera Transfer > RAW Originals/<Camera>/** instead.
- Only photos the app added itself (recorded in a small file in the app's Application Support folder) are ever replaced or deleted, and a field JPEG is deleted only after its replacement was created successfully.
- With RAW pairing **off** (or Photos access removed), matched RAWs are copied to **RAW Originals** and Photos is not changed. (Without Limited access the app cannot tell whether you deleted a field JPEG, so only shots already recorded as deleted are skipped in that mode.) RAWs with no field JPEG are added as new items (add-only is enough for that) unless **Also import RAWs that have no field JPEG** is off.
- Photos added before RAW pairing was turned on were added with add-only access and may not be visible to the app. The app records how each photo was added, so it does not mistake these for deleted photos: their RAWs are stored in RAW Originals.
- The OM-3 can write both ORF and ORI for one shot; Photos keeps one RAW per item, so the ORF is paired and the ORI is stored in RAW Originals.

**Captions, keywords and ratings (iOS 27 and later).** The app reads them from the field JPEG (`PHAsset.extendedMetadata`, `PHAsset.rating`), sets them on the new item, then reads the new item back to check they arrived. Anything that did not is listed in the result ("caption not copied for 2 photos"). With **Don't replace a photo if its caption, keywords or rating can't be carried over** (Settings, on by default) such a photo is treated like an edited one: the field JPEG stays, its RAW goes to RAW Originals, and the new copy is removed in the same single iOS delete confirmation. New RAW+JPEG items get the JPEG as their original explicitly; **Use RAW as the original** (off by default) makes the RAW the original instead. The capture time zone is not copied yet: setting it needs iOS 27.3. On iOS 26 and earlier only favorite, hidden, location and date are carried over.

Limits: edits, album placement and shared-album state are **not** carried over. Photos in shared albums are not detected, and anything already shared keeps pointing at the old JPEG. **None of this has been tried on a real device yet**; see "Status and known unknowns".

### Photos library access

Settings > **Photos library access** has two modes:

| | Add only (default) | Limited Access | Full library (offline) |
| --- | --- | --- | --- |
| Add photos and videos | yes | yes | yes |
| See the items this app added (RAW pairing) | no | yes | yes |
| Albums for new items | no | no (iOS does not let apps with Limited Access create or list albums) | yes |
| "Already in Photos" detection across the library | no | no | yes |

With **Full library (offline)** the app reads album names and, for each item, its file name, dates, size, favorite and edit state; it reads image data only for photos you ask it to pair or analyse. Nothing leaves the device. New items go into an album (default **Multi-Camera Transfer Imports**, created the first time if missing; it is looked up by its stored identifier and then by exact name, so it is never duplicated), or any album you pick or create. Each item is added to the album in the same change request that creates it. The album applies to everything the app adds to Photos: imports, auto-transfer, downloads and RAW catch-up. If iOS grants only Limited Access, the app keeps working and says which features are unavailable.

The "already in Photos" index is built on the device from each item's original file names, creation date and pixel size, in the background (with progress and Stop), and kept up to date incrementally with PhotoKit's persistent change tokens. A RAW+JPEG item matches either file. The first build of a very large library can take several minutes.

**Allow Photos to download iCloud originals when needed** (off by default): the app never makes Photos fetch anything from iCloud on its own. When on, Apple's iCloud Photos (not this app) may download an original that a feature such as RAW pairing needs.

### Offline by design

All outgoing connections go through one gate (`NetworkPolicy`): only IP addresses in the loopback, link-local and private ranges (127/8, ::1, 169.254/16, fe80::/10, 10/8, 172.16/12, 192.168/16) are allowed; host names are refused without any DNS lookup, as are all public addresses. A refusal throws before anything is sent and is logged (Settings > Privacy shows the count). URL sessions come only from one factory (`LocalSession`): ephemeral, no cookies, caches or credentials, never cellular, never waiting for connectivity. The Sony FTP server listens only on non-cellular interfaces and rejects peers that are not local. The DJI's UDP datalink and TCP poke validate the camera address with the same gate and use non-cellular parameters, and its resumable HTTP downloads use a `LocalSession` configuration and check every request. App Transport Security allows only local networking. A unit test scans the app's source on every build and fails on any non-local URL literal, `URLSession.shared`, web views, CloudKit/iCloud, analytics or crash SDKs, or URL sessions and sockets created outside the gate. Camera addresses must be local IP addresses ("localhost" is turned into 127.0.0.1).

To verify independently: Settings > Privacy & Security > App Privacy Report should list no domains for this app, and you can turn off Cellular Data for it.

### Settings

- Camera addresses (the DJI's defaults to `http://192.168.2.1`), FTP port, user name and password.
- "After download, also add to Photos" (add-only unless you chose Full library access).
- Auto-transfer mode, "Allow when camera battery is unknown" and "Keep a copy in the app folder".
- "Forget download history", so that every file shows as *new* again.
- Photos library access (Add only / Full library), the album, the "already in Photos" index and iCloud downloads.
- RAW pairing and "Also import RAWs that have no field JPEG".
- One Privacy section ("Offline by design"): the offline guarantee, refused connection attempts, and what the local network, Bluetooth (Ricoh and DJI), Wi-Fi joining, the camera, Photos and files are used for.

---

## Testing without cameras (Simulator)

`tools/mock_cameras.py` imitates both HTTP cameras. It uses only the Python standard library.

```sh
python3 tools/mock_cameras.py                 # Ricoh on :8001, OM System on :8002
python3 tools/mock_cameras.py --big-mb 20     # big files, served slowly, to watch progress bars
```

In the Simulator, open the app's Settings and set the Ricoh address to `http://127.0.0.1:8001` and the OM-3 address to `http://127.0.0.1:8002`. Then use **Connect without Bluetooth** on the GR IV tab (the Simulator has no Bluetooth) or **Connect** on the OM-3 tab. The Ricoh mock reports firmware 1.11, a battery level (`--battery 60` to test the policy) and two storages (`in` and `sd1`, with the same filename in both). Use `--add-every 10` to make a new JPEG appear every 10 seconds, to watch auto-transfer. To test from a real iPhone on the same Wi-Fi as your Mac, start the script with `--host 0.0.0.0` and use `http://<your-mac-ip>:8001`.

`tools/ftp_push_test.py` imitates the Sony camera pushing files. Start the FTP server in the app first, then run:

```sh
python3 tools/ftp_push_test.py --host <address shown in app> --port 2121 --password <password>
python3 tools/ftp_push_test.py --host ... --password ... --active   # active (PORT) mode
```

In the Simulator, use `--host 127.0.0.1`. The script uploads a test file and checks SIZE, LIST, rename, delete and that `..` path traversal is refused. It exits non-zero if any check fails. Note that Python's ftplib connects to the control-connection host and ignores the address in the PASV reply. The camera does use that address, so a camera test is still needed.

---

## Status and known unknowns

Please read this before relying on the app.

- **The app compiles and its unit tests pass in CI** (GitHub Actions, Xcode 27, iOS Simulator), and it has been uploaded to TestFlight. The unit tests cover the pure logic (parsers, FTP command state machine, transfer policy, Bluetooth text decoding, RAW matching and planning). **Nothing has been verified with the real cameras yet.**
- **The GR IV Bluetooth flow comes from public reverse engineering.** The UUIDs, the pairing rules (Numeric Comparison only from the "Start pairing..." screen), the serial-number read that triggers pairing, the client-name write and the "write 0x01 to start the access point" behaviour are not yet confirmed with this app. A first device test (before this pairing flow existed) showed the camera refusing protected access and dropping the link, as expected when pairing is attempted outside the "Start pairing..." screen.
- **The OM-5 is assumed to behave like the OM-3**, and the OM System QR code format (OIS1/OIS3) is verified only by a third-party project for other bodies.
- **DJI Osmo Action 6:** USB Mode appearing as a drive (found by the Import tab) is DJI's documented behaviour, not yet tried with this app. The Bluetooth remote follows DJI's published protocol but has not been tried on a device. The Wi-Fi transfer is built from community documentation (osmo-sync, verified on an Osmo Action 5 Pro; Osmosis, which lists the Action 6 as verified) and is untested with this app on a real Action 6; the debug log is written to make the first device test diagnosable.
- **The GR IV Wi-Fi passphrase may not be readable as plain text** over Bluetooth (it may come back encrypted). The app detects this and falls back to manual joining. You then need the password from the camera.
- **The GR IV HTTP API (/v1) is reported to exist on firmware 1.11.** Some details are assumptions and are marked as such in the code: `storages[]` in `/v1/props`, `?storageId=` on file URLs (the app falls back to no parameter on 404), the battery and firmware key names, and `/v1/device/wlan/finish`.
- **The OM-3 endpoints are assumed** from older Olympus bodies and the OM-1 and are unconfirmed on the OM-3. The OM-3 may need its Wi-Fi started from its smartphone-connection menu.
- **Camera battery readings:** not available for the OM-3/OM-5 or for the Sony over FTP (shown as "—"). The Ricoh reading (Bluetooth Battery Level 875FC41D, preferred, or the `battery` field of `/v1/props`) is unconfirmed. The DJI Osmo Action 6 value comes only from what the camera pushes by itself: the 0x0D/0x02 battery push (over Bluetooth or the Wi-Fi datalink) or the battery byte of the R SDK status push; whether the Action 6 sends either on every link is unconfirmed, so it shows "—" until a value really arrives. Charging state is not reported for the DJI. Every reading is shown with its source and age in the pinned status bar of each camera screen (tap it for raw values) and on the Cameras list; it goes stale after 2 minutes or when the camera disconnects, and auto-transfer uses only current values.
- **Sony FTP is the documented route**, but the app's FTP server has not been tested with the real camera.
- **Hands-off background operation is limited by iOS:** see "Background limits" above. The Bluetooth background mode only helps notice the Ricoh being switched on, not keep transfers running.
- **Automatic Wi-Fi joining** needs the Hotspot Configuration entitlement, which may not be available with a free Apple ID (see above).
- **The Import tab is untested on a device.** Assumptions only a device can confirm, most uncertain first: that ImageCaptureCore on iOS 26/27 grants contents access and lists files for these cameras over USB (developers have reported the authorization staying undetermined and PTP cameras listing no files); that card readers appear as mass-storage camera devices; that the EXIF date ImageCaptureCore reports is local time; that downloads can be cancelled mid-file; that deleting works on cards and PTP cameras; that the continued background task starts reliably for a copy job; and that large thumbnails are available for RAW files.
- **Full library mode is untested on a device**: the speed of the first index build on a 100,000-item library, and that persistent change tokens stay valid between launches.
- **RAW catch-up is untested on a device.** Assumptions that only a device can confirm: that "Limit Access" with no photos selected is accepted and leaves the app's own additions visible to it; that photos the app adds while it has Limited access stay in its selection (so a photo it added with Limited access that it cannot find is treated as deleted by you, and its RAW is skipped); that photos added earlier with add-only access are invisible to it; that `hasAdjustments` reliably flags edited photos; that the delete confirmation appears once for the whole batch and that declining it is reported as an error; and that the GR IV / OM-3 serve RAW files over Wi-Fi like JPEGs.
- RAW support in Photos depends on iOS. A very new body's ARW/ORF may not preview in Photos until Apple adds support. The files are still saved in Files.

## Troubleshooting

| Symptom | Things to try |
| --- | --- |
| "Could not reach the camera" | Check the iPhone is still on the camera's Wi-Fi. iOS sometimes switches back to a known network with internet, so turn off Auto-Join for your home network while transferring. Check **Settings > Privacy & Security > Local Network > Camera Transfer** is on. Check the camera address in the app's Settings. |
| Connect works but the list is empty | The Ricoh/OM API may be different on this body (see above). Make sure the camera is in playback / transfer mode and a card is inserted. |
| Thumbnails missing for videos or RAW | Some cameras only make thumbnails for JPEGs. Downloads still work. |
| Sony: camera says it cannot connect to the server | Check the host IP the app shows (on Personal Hotspot, use the `172.20.10.x` address). Check the port, user and password. Passive Mode must be **On** and Secure Protocol **Off**. Keep the app open with the server on. Tap "Refresh addresses" after changing networks. |
| Sony: connects but transfer fails | Make sure the iPhone has free storage. Stop and restart the server. Try the `ftp_push_test.py` script from a Mac to check the server. |
| No "Allow local network" prompt appeared | Delete and reinstall the app, or check Settings > Privacy & Security > Local Network. |
| App stopped launching after a week | It was signed with a free Apple ID. Rebuild from Xcode. |
| Xcode will not open the project | Use the XcodeGen fallback above. |
| Signing error about HotspotConfiguration | Remove the entitlement (see "Hotspot Configuration entitlement" above); join the camera Wi-Fi manually. |
| GR IV: "No Ricoh camera was found" | Make sure Action Mode is On, Bluetooth is on and allowed for the app (Settings > Privacy & Security > Bluetooth). Tap Find camera and pick it from the list. |
| GR IV: "The camera ended the connection without pairing" | The camera was not on the "Start pairing. Connect to the camera from GR WORLD." screen. Open it (Pairing > Execute Pairing, OK past the GR WORLD screens), wait for the countdown, tap Pair camera. If it was paired before, delete the phone under the camera's Paired Devices and forget it in iOS Settings > Bluetooth first. Share the debug log if it keeps failing. |
| GR IV: "Pair camera first" | Connect needs a camera this app has paired with; follow the pairing steps above. |
| GR IV: Wi-Fi name/password unreadable | Firmware may encrypt them. Join manually using the camera's Wi-Fi information. Send the debug log to the developer. |
| Auto-transfer never starts | Check the reason shown under the mode picker (battery thresholds). Keep the app in the foreground. Ricoh: the camera must be paired. OM-3/OM-5: join its Wi-Fi first; for the OM-5 connect once by hand so the app knows which camera is answering. DJI: connect once by hand so it is paired. |
| DJI: "did not answer the pairing request" | The camera must be on and awake (an iPhone cannot wake it), its wireless connection on, DJI Mimo not connected to it. Try again; then try **Pair with the shared identifier**. Share the debug log. |
| DJI: "did not answer on its Wi-Fi datalink" | Check that the iPhone is on the camera's network (Settings > Wi-Fi) and that Local Network access is on for the app. Disconnect, wait a few seconds, connect again. Share the debug log. |
| DJI: file list empty or cut short | Wait a few seconds after connecting and tap **Refresh**: a store can take a moment to mount after playback mode starts. Share the debug log; it shows each list page and how the camera answered. |
| DJI remote: "refused the remote connection" | Confirm the prompt on the camera's screen. If the camera forgot this iPhone, **Forget** it under Wi-Fi transfer and connect again. |

## Project layout

```
CameraTransfer.xcodeproj/     Hand-written Xcode 16 project (synchronized folders)
project.yml                   XcodeGen fallback
CameraTransfer/
  CameraTransferApp.swift
  Info.plist
  CameraTransfer.entitlements Hotspot Configuration (automatic Wi-Fi joining)
  Core/                       Models, camera clients, parsers, Ricoh Bluetooth, Wi-Fi joining,
                              transfer policy + auto-transfer, camera battery store, FTP server, storage, Photos export,
                              Photos access (PhotoAccess), offline gate (NetworkPolicy, LocalSession)
  Core/Import/                Import tab engine: ImageCaptureCore + folder sources, planner, journal, library index
  Core/DJI/                   DJI Osmo Action 6: frame codecs and CRCs, R SDK remote, BLE link,
                              DUML pairing/wake, UDP datalink, media-list decoder, CameraClient, battery reporter
  UI/                         SwiftUI views and view models (UI/Import: the Import tab)
CameraTransferTests/          XCTest: parsers, FTP session, transfer policy, BLE decoding, file kinds, storage,
                              RAW matching/planning/scanning, photo link store, camera battery, DJI frames/manifests/battery,
                              importer and import engine, offline guarantee (source scan)
THIRD-PARTY-NOTICES.md        Sources and licences of the DJI protocol material
tools/mock_cameras.py         Fake Ricoh + OM System HTTP cameras
tools/ftp_push_test.py        Fake Sony FTP client
```
