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
- High Res Shot, Live ND / GND, Live Composite and Live Time files get one line ("Live ND8 (3 EV), from the camera").
- Fallback: an OM SYSTEM / Olympus file of 30 MP or more with no such tag is "Looks like a High Res Shot (its size)".
  Their sensors record about 20 MP in one exposure; the 25 MP High Res size is below the threshold and is not
  recognised by size.

## Not known

- Whether every body writes DriveMode on in-camera focus-stacking source frames the same way as on focus
  bracketing frames (ExifTool documents the bits, not which bodies write them). Without them, the existing focus
  distance and image rules still apply, and the stacked picture is still recognised by its StackedImage value.
- Photos library items: the MakerNote is not read (same limit as the subject box).
