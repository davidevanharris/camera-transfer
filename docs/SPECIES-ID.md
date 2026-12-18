# Offline species identification (feasibility prototype, branch `species-id`)

Status: design plus UNCOMPILED Swift and unit tests. Nothing is wired into a screen, nothing is bundled, no model has been
measured on a phone. The numbers marked "first guess" are not calibrated.

## Rules this design keeps
- No network request for this feature. Model, labels and matrix are bundled files. No URL text in app sources (the offline scanners).
- Heavy work only on `CullBlockingWork.run(.analysis)`; nothing blocks the main actor.
- Result wording is an estimate ("Probably a ...", "Possibly a member of the family ..."), never "is"; the person confirms.

## Files
- `tools/species-id/build_labels.py`: slices the model authors' published BioCLIP 2 text embeddings for a chosen list (no text encoder in the app).
- `tools/species-id/convert.py`: image encoder to Core ML (fp16, int8, 6-bit and 4-bit palettes) plus sanity checks printed in the log.
- `.github/workflows/species-id-convert.yml`: manual, `ubuntu-latest` only.
- `CameraTransfer/Core/Species/`: `SpeciesScoring.swift` (scoring, rank fallback, wording), `SpeciesBurst.swift` (burst helpers, setting OFF by default), `SpeciesIdentifier.swift` (Core ML).
- `CameraTransferTests/SpeciesScoringTests.swift`.

## Attribution to show once the model ships (draft)
- BioCLIP 2 (Gu et al., NeurIPS 2025), MIT licence, Imageomics Institute: model card says to cite the paper.
- Keep the MIT licence text with the model (as `LICENSE-NIMA-Apache-2.0.txt` is kept for NIMA) and add a section to THIRD-PARTY-NOTICES.md.
- Taxonomy and common names come via TreeOfLife-200M (dataset card: CC0-1.0) which took common names from the GBIF Backbone Taxonomy;
  the GBIF Backbone licence was NOT verified in this session: check it before shipping common names, and credit GBIF either way.
- Show it where the NIMA models are credited today: Tuning > Best of the day > Assessment models (`AssessmentLabView`).
