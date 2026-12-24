# Camera subject box (OM SYSTEM)

OM SYSTEM and newer Olympus bodies write their own subject detection into each photo: MakerNote ›
CameraSettings › tag `0x030B` (SubjectDetectInfo). Cull reads it as a prior for "where is the subject" and
"where is the eye". Code: `CameraTransfer/Core/Culling/CameraSubjectBox/`.

Status: read and tested; handed to the analyzer as `CullLoadedImage.cameraSubject` for files read from a
folder or card; **not used by the analyzer yet** (the hook below is for after the sharpness and detector
branches land).

## The data

11 or more int16u values, in a frame of its own (640 × 480 on every file seen):

| index | meaning |
|---|---|
| 0, 1 | frame width, height |
| 2–5 | subject area x y w h |
| 6–9 | detail area x y w h |
| 10 | status |

Coordinates are in the stored picture; the reader turns them by the EXIF orientation (all 8) and returns
`NormRect`s in the displayed picture, origin top left. ImageIO does not expose the tag, so the reader parses
the bytes itself: JPEG APP1 Exif or a TIFF-based RAW (ORF magic `RO`/`RS`), IFD0 › Exif IFD › MakerNote with
the `OM SYSTEM\0\0\0` (directory at 16) or `OLYMPUS\0` (directory at 12) header, either byte order, offsets
relative to the MakerNote start. Older `OLYMP\0` MakerNotes and other makes give nil. From a file it reads only
what it needs (a JPEG's Exif segment is about 40 KB on these files; never more than 2 MB in total), every offset
is bounds-checked, and malformed input gives nil (fuzz-tested).

## What the statuses mean (evidence)

| status | kind | evidence |
|---|---|---|
| 515 | `humanFace`: area = face, detail = one eye | public OM-1 sample photos |
| 771 | `humanEye`: detail only = an eye | public OM-1 sample photos |
| 257 | `animalEye`: area = head or whole body, detail = near the eye | two real bird bursts, subject tracking on birds |
| 260 | `animalNoEye`: area only (head or body) | same bird bursts |
| 0, 772 | `none` | both |
| other | `unknown`: kept raw, never used | — |

Bird bursts (143 JPEG frames, 4:3, orientation 1; the Swift reader and an independent Python reader agree on
every value of every frame): 92 frames status 257, 47 status 260, 4 status 772. Every frame's overlay was
checked by eye:

- The subject area is on the bird in every 257/260 frame looked at: on the head (with the beak) in close
  framing, on the whole body when the head is turned away or the bird is small, on the face when it faces the
  camera. In 7 of 57 frames of the faster burst it left the eye out (on the neck, or the body as the bird flew off).
- The detail box lags a moving bird: **on or touching the eye in 62 of 92** frames, **within about one box
  width in 80 of 92**, further away in 12 (first frames of the burst, and sudden head moves). A detail box
  outside its own subject area was as often right as wrong, so it is not used as a check.
- A frame with status 257 is not a sharp frame: soft and motion-blurred frames carry boxes too.

So the detail box says **where to measure**, never **that the eye is sharp**. `CameraSubjectBox.prior` grows it
by one box size on every side (three times the size, clipped), which covers the 80 of 92.

CameraSettings `0x030A` (AF target info) on these files holds the previous frame's boxes; it is not used.

## Not proven

- Only one body type for the bird bursts, and public OM-1 photos for people. Other bodies (OM-1 Mark II, OM-5,
  E-M1 series), other subject modes (cats and dogs, vehicles, aircraft) and their statuses are unseen; their
  statuses become `unknown` unless they are one of the above.
- Crop aspect modes (16:9, 3:2, 1:1, 3:4): how the 640 × 480 frame maps onto a cropped picture is unknown, so
  the reader returns nil unless both the frame and the stored picture are 4:3 landscape.
- ORF: the reader handles the layout (tested on synthetic files), but no real ORF with this tag has been read.
- Nothing here has run on a device.

## Which photos have it

| path | bytes the reader sees | camera box? |
|---|---|---|
| Card import (`ImportSource` copies in chunks, `DeviceImportSource` uses `ICCameraFile.requestDownload`) | the card file, byte for byte | yes |
| Wireless import (OM camera over Wi-Fi: `OlympusClient.download` fetches the original file path) | the original file | yes |
| Cull of a folder or card (`FileCullSource` → `CullImageDecoder.load`) | the file itself | **yes, filled now** |
| Photos library, as Cull reads it today (`PHImageManager.requestImage`) | a rendered image, no MakerNote | no |
| Photos library original (`PHAssetResourceManager.requestData(for:options:dataReceivedHandler:completionHandler:)` on the `.photo` / `.fullSizePhoto` resource) | the original file as added (`PHAssetCreationRequest.addResource(with: .photo, fileURL:)` stores the file itself) | possible, not wired |

Photos cost: `requestData` streams the whole original (about 13–14 MB per OM JPEG, more for a RAW), from iCloud
if it is not on the device. Only the first ~40 KB of a JPEG is needed, so a wired version should stop with
`cancelDataRequest(_:)` once the Exif segment has arrived; that the chunks arrive in file order is expected but
not checked on a device. `requestImageDataAndOrientation` also returns the whole file, and for an edited photo
the edited render (MakerNote not guaranteed). The app does not check that Photos keeps the original bytes
unchanged; Apple documents the resource as the original file.

## The hook in `VisionFrameAnalyzer` (to do after `fix/burst-pick-sharpness` and `feature/detector-switch`)

Two enum cases: `SubjectMethod.cameraBox` ("camera subject box") and `CullHeadSource.cameraEye` (not counted in
`isDetected`; allowed for animal kinds in `FrameAnalysis.gated(for:)`). Then, in `analyzeImage`:

```swift
// 1. After the `if let chosen { ... }` block, before `if mask == nil`: the camera's own animal detection wins
//    when Vision chose nothing or a different region.
let camera = loaded.cameraSubject?.prior
if let region = camera?.subjectRegion, camera?.kind.isAnimal == true,
   chosen.map({ VisionFrameAnalyzer.overlap($0.box, region) < 0.3 }) ?? true {
    analysis.subjectMethod = .cameraBox
    analysis.subjectBox = region
    analysis.subjectArea = region.area
    mask = SubjectMask.box(region)
}

// 2. In the eye chain, after the pose branch: look for the dark round eye only inside the camera's eye region.
} else if let region = camera?.eyeRegion, camera?.kind.isAnimal == true {
    analysis.eye = VisionFrameAnalyzer.blobEye(image: image, subjectBox: region, mask: SubjectMask.box(region))
} else if analysis.subjectMethod != .centre { ...

// 3. Head region: the camera's eye region when there is no face or pose head.
if analysis.eye?.headBox == nil, let region = camera?.eyeRegion, camera?.kind.isAnimal == true {
    analysis.regions = measureRegions((region, .cameraEye))
} else if let head = VisionFrameAnalyzer.headRegion(...) { analysis.regions = measureRegions(head) }
```

Everything else stays as it is: with no camera box (other makes, Photos items, unknown status, implausible
boxes) the analysis is exactly today's. People keep Vision's faces (the camera's 515/771 boxes are read but the
hook uses only animal kinds). After wiring, bump the analysis version so saved results are redone, and check on
the bird bursts that the keeper ranks as before or better.

## Debug view

`-SampleScreen camera-subject-box` reads a synthetic file built by `CameraSubjectBoxFixture` and draws the
subject box (cyan), the eye box (red) and the eye region (dashed) on a generated picture, upright and turned
(orientation 6). The eye box should sit on the dark dot in both.
