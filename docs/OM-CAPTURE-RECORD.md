# OM SYSTEM / Olympus capture record (focus stacks, High Res Shot, Live ND)

Cull reads two values from the MakerNote's CameraSettings directory (tag 0x2020, the directory that also holds
SubjectDetectInfo, see CAMERA-SUBJECT-BOX.md). Code: `Core/Culling/CameraSubjectBox/OMCaptureRecord.swift`
(reader and meanings) and `Core/Culling/OMCameraStack.swift` (grouping).

## Tags, as checked against ExifTool's Olympus tag table (Olympus.pm version 2.94, CameraSettings table)

| Tag | Name | Type | Used values |
| --- | --- | --- | --- |
| 0x0600 | DriveMode | int16u, 2 to 6 values | 1. mode, 2. shot number, 3. mode bits, 5. shutter mode, 6. shooting mode. Mode 5 = bracketing; bit 6 of the mode bits = Focus (bit 0 = AE). Shooting mode 0x30 = HighRes Shot. |
| 0x0804 | StackedImage | int32u[2] | '9 n' focus-stacked (n images), '8 8' tripod high resolution, '11 12' and '11 16' hand-held high resolution, '3 n' ND n for n = 2, 4, 8, 16, 32, 64 (Live ND), '13 n' GND n for n = 2, 4, 8, '1 n' Live Composite, '4 n' Live Time/Bulb, '0 0' no. |

Not used: '5 4' / '6 4' (HDR1 / HDR2, meaning not documented further), any value not in the table, any other type
or count. The reader is strict about types (DriveMode must be SHORT, StackedImage LONG with count 2).

## What Cull does with them

- Source frames of a focus bracket (DriveMode mode 5 with the Focus bit) whose shot numbers count up by one form a
  set; the file with StackedImage '9 n' right after them (or right before, when the clocks tie) is its stacked
  picture. The set is a focus stack "from the camera": labelled "Focus stack · 15 frames, from the camera", never
  ranked as a burst, the stacked picture first.
- A recorded set is one group in Cull however long the pauses between its frames (an interval between shots, long
  exposures, the stacked picture written after the merge): it is carved out of the time-based bursts before
  anything else (`OMCameraStack.groups`, `CullRegrouper`). Per camera only, and a pause of more than a minute
  ends a set.
- Without a readable MakerNote, the EXIF SubjectDistance rule labels a set only when the framing and the subject
  also stay put (a subject coming towards the camera steps the distance in an ordinary burst too).
- High Res Shot, Live ND / GND, Live Composite and Live Time files get one line ("Live ND8 (3 EV), from the camera").
- Fallback: an OM SYSTEM / Olympus file with no such tag that does not fit in 5184 × 3888 (either way round) is
  "Looks like a High Res Shot (its size)". 5184 × 3888 is the largest single exposure of these bodies (other aspect
  ratios are crops of it). High Res Shot sizes from the makers' OM-3 and OM-5 specifications: tripod JPEG
  10368 × 7776, 8160 × 6120 or 5760 × 4320 (RAW 10368 × 7776); handheld JPEG 8160 × 6120 or 5760 × 4320
  (RAW 8160 × 6120). Every one of them, in every aspect ratio, has a side longer than the 20 MP rectangle allows,
  so the 25 MP size is recognised too, and a 16:9 or 1:1 High Res picture as well.

## Not known

- Whether every body writes DriveMode on in-camera focus-stacking source frames the same way as on focus
  bracketing frames (ExifTool documents the bits, not which bodies write them). Without them, the existing focus
  distance and image rules still apply, and the stacked picture is still recognised by its StackedImage value.
- Photos library items: the MakerNote is not read (same limit as the subject box).
- When the camera dates the stacked picture (DateTimeOriginal of the first source, of the last, or of the merge)
  and how long the pauses in a real set are: no real file was checked. The grouping accepts any of these.
