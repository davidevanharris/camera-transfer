# Subject detector: the animal model and the switch

Status: the model is bundled and is the default. App side unit-tested with synthetic tensors, synthetic images and fake models; one test loads the bundled model to check its input and outputs. **Not yet tried on a phone**: speed, memory and heat on a device are unmeasured (the Mac numbers below are from an M4).

## What it is
Cull Settings (opened from Settings or from Cull) has a "Subject detector" choice: **Animal model** (the default) and **Built-in** (Apple Vision, as before). The choice applies the next time a card, folder or Photos is opened (Cull and Best Photos).

With the animal model, the analyser asks it for animals and people; its surest detection (score, then size; at least `SubjectFocusConfig.minCandidateArea` of the frame) becomes the subject (`SubjectMethod.detector`), with its kind passed on as the subject's creature ("bird" for birds, "animal" for other animals, "person"). If the model finds nothing, the subject is chosen exactly as Built-in does. With Built-in chosen no model is touched.

Code: `CameraTransfer/Core/Culling/SubjectDetector/` (`SubjectDetecting`, `SubjectDetectorChoice`, `DetectorDecoding.swift` with `AnimalModelAdapter`, `CoreMLSubjectDetector`, `SubjectDetectorCenter`), the hook in `VisionFrameAnalyzer.analyzeImage` and `warmUp`, `UI/Culling/SubjectDetectorSection.swift`, sample screen `-SampleScreen detector-switch`. Tests: `CameraTransferTests/SubjectDetectorTests.swift`.

## The model
- File: `CameraTransfer/Resources/Models/AnimalDetectorRFDETR.mlpackage` (26 MB; Xcode compiles it to `AnimalDetectorRFDETR.mlmodelc`; the Swift class Xcode generates for it is unused). Licence and credits: THIRD-PARTY-NOTICES.md.
- What: RF-DETR Nano (Roboflow, Apache-2.0, COCO-pretrained), fine-tuned on Open Images V7 boxes (annotations CC BY 4.0, images CC BY 2.0) to six groups: bird, mammal, reptile/amphibian, fish, insect/arachnid, person. Training and evaluation scripts are on the `ml/animal-model` branch (run `det_ft_v1`); no training photo is in this repository.
- Export: rfdetr 1.14's Core ML exporter (float16, iOS 15 program), then 8-bit weights (coremltools `linear_quantize_weights`, int8 per channel), features renamed to `image`, `boxes`, `logits`.
- Input `image`: float 1 × 3 × 512 × 512, RGB, the photo stretched to 512 × 512 (aspect ratio not kept, as rfdetr's own predictor does), each channel `(value / 255 − mean) / std` with ImageNet's mean and std. The app draws the photo into a 512 × 512 BGRA buffer and converts it (`DetectorInputRenderer.normalisedTensor`).
- Outputs: `boxes` 1 × 300 × 4 (centre x, centre y, width, height, 0…1 of the input, so 0…1 of the photo) and `logits` 1 × 300 × 7 (a sigmoid per class; the seventh column is an unused "no object" slot and is ignored). One answer per object (DETR), so no NMS.

## Operating point (measured, 1,000 held-out Open Images photos, 1,180 animal boxes, IoU 0.5)
Full frame only, score ≥ 0.25 (`AnimalModelAdapter.minimumScore`).

| setting | all | < 1 % of frame | 1–5 % | false detections / photo | photos of people only: any animal found |
|---|---|---|---|---|---|
| full frame ≥ 0.30 | 0.869 | 13/39 | 0.73 | 0.29 | 5.1 % |
| **full frame ≥ 0.25 (chosen)** | **0.898** | **17/39** | **0.76** | **0.45** | **5.8 %** |
| full frame ≥ 0.20 | 0.925 | 23/39 | 0.80 | 0.73 | 6.4 % |
| full frame + 4 tiles, always, ≥ 0.30 | 0.861 | 25/39 | 0.74 | 3.33 | 19.9 % |
| tiles only when the full frame finds no animal (≥ 0.25, tiles ≥ 0.6) | 0.898 | 17/39 | 0.76 | 0.46 | 8.3 % |

Tiles only when the full frame finds nothing added no animal on these photos; tiles always find more tiny subjects but cut larger ones into pieces (on three private test bursts, 156 frames, tiles made the box loose or wrong in 45 frames; the full frame alone had a tight box on 155). The surest detection was on a real animal in 98.3 % of photos with an animal at every setting above.

Core ML (8-bit package, through the same decoding on the same 1,000 photos, Neural Engine): all 0.895, < 1 % 17/39, 0.46 false detections a photo (float16 package, 52 MB: 0.891, 16/39, 0.44). Parity with PyTorch on 24 real held-out photos (every PyTorch detection ≥ 0.3 matched by a Core ML detection of the same class at IoU ≥ 0.9): 52 of 53 on every compute setting (lowest IoU 0.87), top detection the same class in 24 of 24. Mac M4 median prediction: 18 ms Neural Engine, 27 ms CPU.

## Loading, fallback, memory
- Never loaded at launch. Loaded off the main thread before a Cull run's first frame (`VisionFrameAnalyzer.warmUp` → `SubjectDetectorCenter.warmUp`) or on first use, `.cpuAndNeuralEngine`; one prediction at a time (the detector's lock); photos already wait for `AnalysisGate` permits.
- Let go when a Cull analysis run ends (before the species pass, so this screen never holds both), on memory warnings, on the memory-pressure event, and in the background when no run is going.
- Not loaded (Built-in used instead) when less than 1,024 MB is left, or less than 2,048 MB while the species model is in memory (`SubjectDetectorCenter.shouldHoldLoad`).
- Falls back to Built-in for the rest of the run when the model is not in the build, will not load, memory is short, or 3 predictions fail; Cull says so once in its status line ("The animal model couldn't be loaded, so Built-in was used for this run.") and the setting shows the last run's line. The next run tries the model again.
- Tests: `SubjectDetectorSetting.defaultChoice` is Built-in while unit tests run, so the suite never loads the model by itself; tests inject fake detectors, runners or `SubjectDetectionProviding` stubs (`VisionFrameAnalyzer.subjectDetection`).

## Cache, saved culls and overnight results
Built-in keeps the analysis cache key as it was. The model adds `|D=animalModel` to the key (`CullAnalysisKey.scoped`, applied in `CullItem.init`). Nothing saved is deleted when the detector changes: Built-in results stay under their own keys, and decisions (keep, reject, favourites) are saved by photo, not by analysis key.

- **Default changed, person never chose (`CullItem.reusesBuiltInResults`):** opening a saved cull uses each photo's saved Built-in result as it is when the model has none (`CullPipeline.partitionAll`), so the cull opens as it was and nothing is analysed again on open. Photos with no saved result at all are analysed with the model. The next overnight run gives the saved photos the model's result (`NightAnalysisWorker` partitions with `reuseBuiltIn: false`, showing the Built-in result meanwhile); after that the model's result is used.
- **The person chose the model in Cull Settings:** saved photos are analysed again on open, with the Built-in result shown meanwhile (as an older-version result is). Switching back to Built-in reuses the Built-in results at once.
- **Where results go (`CullAnalysisKey.storageKey`, applied in `CullAnalysisCache.store`):** a result is saved under the key of the detector that made it. A Built-in result reused for the model, or made after a fallback, keeps its later additions (faces, people, species) under Built-in's key, and the model's key stays empty until the model analyses the photo.

Learn's scanner still reads Built-in results only. Best Photos' saved day picks are not re-run by the switch.

## Not proven
Speed, memory and heat on a phone; whether the stretch (rather than letterbox) costs anything on very wide panoramas; whether the model's boxes improve Cull's picks overall.
