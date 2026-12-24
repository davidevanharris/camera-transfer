# Subject detector switch

Status: app side built and unit-tested with synthetic tensors and fake models. **No real model has been loaded and nothing has been tried on a device.** Both model files are still being trained; none is in the repo.

## What it is
Settings › Cull Settings and Cull Options (in Cull) have a "Subject detector" choice: **Built-in** (Apple Vision, the default), **In-house** (our detector trained from scratch) and **Pretrained start** (an openly licensed detector fine-tuned on the same data). A choice whose model is not in the build is dimmed with "Not in this build" and cannot be picked. The choice applies the next time a card, folder or Photos is opened (Cull and Best Photos).

With a model chosen, the analyser asks it for animals and people; its surest detection (score, then size; at least `SubjectFocusConfig.minCandidateArea` of the frame) becomes the subject (`SubjectMethod.detector`), with its kind passed on as the subject's creature. If the model finds nothing, the subject is chosen exactly as Built-in does. Built-in itself is unchanged: with Built-in chosen no model is touched.

Code: `CameraTransfer/Core/Culling/SubjectDetector/` (`SubjectDetecting`, `SubjectDetectorChoice`, `DetectorDecoding.swift`, `CoreMLSubjectDetector`, `SubjectDetectorCenter`), the hook in `VisionFrameAnalyzer.analyzeImage`, `UI/Culling/SubjectDetectorSection.swift`, sample screen `-SampleScreen detector-switch`. Tests: `CameraTransferTests/SubjectDetectorTests.swift`.

## Dropping in a model
Either form works; the first found wins. Nothing is downloaded; the files are looked up in the app bundle at run time.

| Slot | Xcode-compiled (simplest) | Packed (species pattern) |
|---|---|---|
| In-house | `SubjectDetectorInHouse.mlpackage` → bundle `SubjectDetectorInHouse.mlmodelc` | `subject_detector_inhouse.pack` |
| Pretrained start | `SubjectDetectorPretrainedStart.mlpackage` → bundle `SubjectDetectorPretrainedStart.mlmodelc` | `subject_detector_pretrained_start.pack` |

- Put the file in `CameraTransfer/Resources/Models/Detector/` (git-ignored; the folder is picked up by the target automatically). An `.mlpackage` is compiled by Xcode to `.mlmodelc` under the name above (Xcode also generates a Swift class of that name; it is unused).
- A `.pack` is the species container (`python tools/species-id/pack.py pack SubjectDetector.mlpackage subject_detector_inhouse.pack`). On first use it is unpacked (every file checked against its SHA-256), compiled once and kept in Application Support/SubjectDetector/<slot>/<pack id>-<OS version>/ (excluded from backup; older copies of the slot are removed). Use it when byte-identical builds matter (see docs/SPECIES-ID.md, "Bundle format and why").
- The TestFlight workflow does not install detector models yet. To ship one, add a restore step like "Install species model" that copies a hash-checked file into the folder above.
- Pretrained start also needs its adapter finished (below); until then its slot stays unavailable even with the file present.

## What the in-house adapter expects (`InHouseDetectorAdapter`)
From ml/animal-model (`scripts/export_coreml.py detector`, `animalmodel/detector.py DetectorExport`, MODEL_CARD.md):
- Input `image`: 640 × 640 RGB image type, values 0...255 (the model divides by 255). The app letterboxes: scale = 640 / long side, image at the **top left**, the rest grey 114 (as `letterbox` in `det_data.py`).
- Output `boxes`: N × 4 (a leading 1 is fine), x0 y0 x1 y1 in input pixels. Output `scores`: N × 6, already probabilities (objectness × class), class order `bird, mammal, reptile_amphibian, fish, insect_arachnid, person`. N = 8400 at 640, but any N works.
- Decoding: best class per row, score ≥ 0.25, NMS per kind at IoU 0.6, at most 100; the first five classes are "animal", the last "person". Boxes are mapped back through the letterbox and clipped to the image.
- Small subjects: the full frame plus four overlapping 60 % corner tiles (as `detect_tiled` in `eval_detector.py`), merged with NMS 0.6. That is five predictions per photo; switch off with `usesTiles` if it is too slow on a device.
- Float16 or float32 outputs both read. A missing output, a failed prediction or a model that will not load never crashes (see Fallback).

## Pretrained start (`PretrainedStartAdapter`)
Its export format is not known yet, so `isFinished` is false and `decode` returns nothing. When the format is known: set `inputSide`, `resize` (`.letterboxTopLeft` or `.stretch`), `requiredOutputs`, and decode, usually with `BoxesScoresDecoder` (corners or centre-size, pixels or 0...1 of the input, probabilities or logits with a sigmoid, a class list mapped to animal / person / ignored, NMS or none for DETR-style models). Add a synthetic-tensor test in its layout, then set `isFinished` to true.

## Fallback, memory and stability
- Loaded lazily on first use in a run, `.cpuAndNeuralEngine` only; one prediction at a time per slot (the detector's lock); photos already wait for `AnalysisGate` permits.
- Let go when a Cull analysis run ends (before the species pass, so this screen never holds both), on memory warnings, on the memory-pressure event, and in the background when no run is going.
- Not loaded (Built-in used instead) when less than 1,024 MB is left, or less than 2,048 MB while the species model is in memory (`SubjectDetectorCenter.shouldHoldLoad`).
- Falls back to Built-in for the rest of the run when the chosen model is not in the build, will not load, memory is short, or 3 predictions fail; Cull says so once in its status line ("The In-house detector couldn't be loaded, so Built-in was used for this run.") and the setting shows the last run's line. The next run tries the model again.

## Cache
Built-in keeps the analysis cache key as it was (no saved result is lost). A model adds `|D=inHouse` or `|D=pretrainedStart` to the key (`CullAnalysisKey.scoped`, applied in `CullItem.init`), so switching analyses again once and switching back reuses the earlier results. A frame analysed after a fallback is shown but not saved under the model's key (`CullAnalysisKey.keeps`, `FrameAnalysis.subjectDetector`), so it is tried with the model next time. Learn's scanner still reads Built-in results only. Best Photos' saved day picks are not re-run by the switch (they are results, not analysis); run the day again to see the difference.

## Not proven
No real model has been loaded through this code; the letterbox orientation, float16 reading and tiling are tested only with synthetic buffers and a fake model. Speed, memory and heat on a phone, and whether the model's boxes improve Cull, are unmeasured.
