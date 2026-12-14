# Photo assessment: subject kinds, models, and adding an assessor

Everything runs on the device. Models ship inside the app; nothing is downloaded at run time.

## How a photo is judged

1. **Subject kind first** (`Core/Culling/SubjectKind.swift`). From real detections only: Vision faces
   and bodies (person), Vision's cat/dog recogniser and animal pose (animal), then Vision's image
   classifier (`VNClassifyImageRequest`), whose labels are mapped to person, animal, plant / macro,
   landscape / nature, architecture / city, object or "not sure". Thresholds are in
   `SubjectKindConfig`. A group's kind is the confidence-weighted majority of its frames, or the
   "Treat as" choice in a frame's Details (stored per group in `BurstEdits.subjectKinds`).
2. **Head and eye logic only where it applies.** `FrameAnalysis.gated(for:)` removes the dark-blob eye,
   cat/dog pose eye and the head region unless the kind is animal (with confidence at least
   `headLogicMinConfidence`); face eyes only for people and animals. Other kinds are judged on the
   sharpest area of the subject (`areaRegions`).
3. **Kind-specific measures** (`CullRanker.kindMeasures`, weights in `SubjectKindConfig`):
   plants: background separation, where focus landed across the burst; landscapes: whole-frame and
   corner sharpness, level horizon (Vision's horizon request, else `SceneGeometry`), clipped sky,
   contrast; architecture: whole-frame sharpness, vertical lean and convergence.
4. **Reasons** (`CullExplainer`, `CullRunnerUps`, `BestOfDayExplainer`) use only those measured facts
   and the words in `SubjectWords`: never head, neck, eye, wing or face unless the kind is person or
   animal. `SubjectKindTests` checks this for every kind.

## Bundled models

| Model | What it predicts | Code licence | Weights licence | Training data | Size (fp16) | Status |
|---|---|---|---|---|---|---|
| Apple `VNCalculateImageAestheticsScoresRequest` | overall aesthetic score, utility flag | system API | system API | Apple's | 0 (in iOS 18+) | used (baseline) |
| NIMA MobileNet aesthetic (idealo) | aesthetic score 1–10 | Apache-2.0 | Apache-2.0 | AVA (research dataset of contest photos and ratings) | 6.5 MB | **shipped** |
| NIMA MobileNet technical (idealo) | technical quality 1–10 (blur, noise, compression) | Apache-2.0 | Apache-2.0 | TID2013 (research dataset of distorted images) | 6.5 MB | **shipped** |

Total added: about 13 MB. Licences and sources are in `THIRD-PARTY-NOTICES.md`.

## Candidates reviewed and not shipped (checked 2026-12-14)

| Candidate | Code | Weights | Why not |
|---|---|---|---|
| MUSIQ (Google) | Apache-2.0 (google-research) | checkpoints on Google Cloud Storage; no licence stated with them that could be verified | unclear weights terms; multi-scale ViT input is hard to convert; ~50 MB fp16 |
| LAION aesthetic predictor v1 + OpenAI CLIP ViT-B/32 | MIT + MIT | MIT (linear heads) + MIT (CLIP) | licence fine; the CLIP image encoder is ~88 M parameters (~176 MB fp16, ~45 MB at 4 bits): over the size budget. Head trained on SAC ratings of AI-generated images |
| Improved aesthetic predictor (C. Schuhmann) | Apache-2.0 | Apache-2.0 | needs CLIP ViT-L/14 (~300 M parameters): far too big; trained partly on AVA |
| Apple MobileCLIP / MobileCLIP2 | MIT | Apple ML Research Model licence: research purposes only, no commercial use or products | **not usable** (non-commercial); also no aesthetic head exists for it |
| TOPIQ and other PyIQA (IQA-PyTorch) weights | PolyForm Noncommercial 1.0.0 + NTU S-Lab | same | **not usable** (non-commercial) |
| CLIP-IQA | S-Lab License 1.0 (non-commercial) | same | **not usable** (non-commercial) |
| LIQE | MIT | not stated separately; CLIP ViT-B/32 based | unclear; too big |
| ARNIQA | Apache-2.0 | not verified | ResNet-50 encoder (~50 MB fp16); weights terms not verified |
| DINOv2 | Apache-2.0 | Apache-2.0 | no openly licensed aesthetic head exists; one would have to be trained on a licensed dataset |

## Adding another assessor

1. **Licence first.** Code, weights and training data. Do not ship anything non-commercial,
   research-only or unclear. Record the source URL, commit or tag, SHA-256 of the weights and the
   training data in `THIRD-PARTY-NOTICES.md`, and copy the licence text next to the model.
2. **Convert** with a script in `tools/models/` modelled on `convert_nima.py`: download the pinned
   weights, check SHA-256, convert with coremltools to an ML Program with an image input named `image`
   (preprocessing built in) and an output named `score` (one number; higher = better), float16 or
   palettised weights, under ~30 MB. Write synthetic parity images and the original framework's outputs
   to `CameraTransferTests/ModelParity/`. Core ML cannot run on Linux, so the comparison runs in the
   iOS tests. The workflow `.github/workflows/build-models.yml` (manual, Ubuntu) runs the conversion and
   pushes the result to the branch `model-build`; GitHub only offers manual runs for workflows that are
   on the default branch, so it becomes runnable once merged.
3. **Bundle** the `.mlpackage` in `CameraTransfer/Resources/Models/` (the folder is synchronised: Xcode
   compiles it to `.mlmodelc`). No Git LFS.
4. **Register** it: add an `AssessmentModelInfo` (resource name, a new `BestSignal`, title, plain
   summary, licence, source, size, input size, score range) to `AssessmentModelInfo.all`. The analyser
   then scores every frame with it during analysis (`AssessmentModels.assess`), caches the score in
   `FrameAnalysis.modelScores` and its time in `assessorMillis` (shown in the culling log and the
   Assessment lab). Missing or failing models leave the signal out; never zero.
5. **Use** it: give the signal a weight in `BestOfDaySettings` (and a slider in
   `AssessmentModelsSection`), a sentence in `BestOfDayExplainer.signalSentence` that states what the
   model said, not a fact about the photo, and decide which kinds it applies to. In burst culling a
   learned score may only break ties (`CullRanker.modelTieBreak`); critical sharpness always wins.
6. **Test** parity, range, determinism and basic sanity in `AssessmentModelTests`, then look at real
   photos in Tuning > Assessment lab. Only real photos on the device can show whether ranking improves.

## Your taste (learning from the owner's choices)

`Core/Culling/Taste.swift`, page Tuning > Your Taste. Single choices that disagree with a suggestion
(keeping a frame that was not the pick, rejecting the pick, hearting another frame, marking blur as
intentional, swapping or dismissing a Best of the day suggestion, correcting the subject kind) are
recorded with the measured numbers of the chosen and passed-over frames (`TasteFeature`) in
`Application Support/Preferences/taste.jsonl`; agreements count with weight 0.25. Per kind, a logistic
(Bradley-Terry) fit over chosen − passed differences, with the app's own score difference as an offset,
learns coefficients regularised toward zero (no change), bounded, and only after 30 pairwise examples.
Applied, it only reorders frames already suggested as keepers (and Best of the day by at most 0.05),
never rejects anything and never changes the owner's decisions. A new `TasteFeature` starts at zero.
