# Third-party notices

Camera Transfer is licensed under the GPL-3.0 (see `LICENSE`). It contains no third-party code libraries; it bundles third-party machine-learning models: NIMA (Apache-2.0) and an RF-DETR Nano detector fine-tuned on Open Images boxes (Apache-2.0 weights, CC BY 4.0 annotations); see their sections.
The DJI Osmo Action 6 support (`CameraTransfer/Core/DJI/`) is the app's own Swift code, written
from the protocol descriptions below. Where logic or data was taken from an MIT-licensed project it
is listed here, and that project's licence is reproduced in full. The MIT License is compatible with
the GPL-3.0.

## DJI R SDK protocol (Osmo-GPS-Controller-Demo)

<https://github.com/dji-sdk/Osmo-GPS-Controller-Demo>, commit `92fe23e5a749f189593f980a26a105c3bb66aa1c`.

- Used for: the Bluetooth **Remote** (`DJIRemoteProtocol.swift`, `DJIRemote.swift`): the R SDK frame
  layout, its CRC16/CRC32 parameters, the connection request and on-camera confirmation flow, version
  query, key report, record control, mode switch, power mode (sleep), status subscription and the
  status push fields, and the FFF0/FFF4/FFF5 GATT layout and manufacturer-data check.
- Licence: DJI states that the protocol documents (`docs/protocol*.md`) are offered under DJI's end
  user licence agreement (<http://developer.dji.com/policies/eula/>), and that the demo code is
  offered under DJI's EULA and under the MIT License. **Nothing from the documents or the demo code is
  copied into this app**: the documents were read and the protocol was implemented in the app's own
  code, as such documentation is meant to be used. No DJI example frames are included in the tests.

## osmo-sync

<https://github.com/Padomart/osmo-sync>, commit `26b58f3f0fcd68e07ca53b3c64773228f489c46c`, MIT License.

- Logic ported (re-implemented in Swift) from its documentation (`docs/PROTOCOL.md`) and sources:
  the DUML frame format and CRC8/CRC16 parameters; the BLE wake sequence and its timings
  (session open, SetPairingPIN, wake, Wi-Fi SSID/password queries, answering camera requests,
  keepalive); the per-install pairing identifier and the random, locally administered remote MAC and
  device id; the UDP datalink (TCP poke, handshake payload, sequencing, window ACK, registration,
  playback mode and its hold beat); the media list query, release and proceed frames, chunk
  reassembly, per-store paging and the end marker; the manifest record layout; HTTP download with
  Range resume and its retry rules; the R SDK behaviour notes (verify modes, re-subscribing).
- Test data copied: the DUML frames in `CameraTransferTests/DJIProtocolTests.swift` (from
  `internal/duml/testdata/frames.txt`, which osmo-sync copied from Osmosis' `MEDIA_PROTOCOL.md`), the
  R SDK example frame from `docs/PROTOCOL.md` section 10.1, the control payloads of its
  `TestControlEncoding`, and the Osmo Action 5 Pro capture `a5pInternal37` in
  `CameraTransferTests/DJIFixtures.swift` (from `internal/manifest/testdata/a5p_internal_37.bin`).

```
MIT License

Copyright (c) 2026 Artur Dzhankulanov

Permission is hereby granted, free of charge, to any person obtaining a copy
of this software and associated documentation files (the "Software"), to deal
in the Software without restriction, including without limitation the rights
to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
copies of the Software, and to permit persons to whom the Software is
furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all
copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
SOFTWARE.
```

## Osmosis

<https://github.com/KonradIT/osmosis>, commit `0de3bfc763360c8d03ad202e32fc66f85f108ec5`, MIT License.

- Logic ported from `MEDIA_PROTOCOL.md` and its Kotlin sources: the Osmo Action 6 constants (model
  id 0x18, UDP 9004 with the TCP poke, handle geometry, store-to-`storage=` mapping); the manifest
  field offsets and the Action 6 field order; the thumbnail rule (`MISC/THM/...` `.scr`, then `.thm`);
  the unlisted `.DNG` next to a JPEG; the BLE GATT setup (both CCCDs, the `01 00` arm write); the
  Action 6 behaviour of answering the R SDK status subscription with a single `0x1D/0x06` and the
  re-subscribe watchdog; answering the camera's `0x00/0x81` request with the app device info.
- Test data copied: the Osmo Action 6 media lists `oa6SD3` and `oa6Internal2` in
  `CameraTransferTests/DJIFixtures.swift` (from `app/src/test/resources/manifests/`), the R SDK
  frames of its `RsdkProtocolTest`, and the Action 6 advertisement bytes of its `BleAdvertTest`.

```
MIT License

Copyright (c) 2026 Konrad Iturbe

Permission is hereby granted, free of charge, to any person obtaining a copy
of this software and associated documentation files (the "Software"), to deal
in the Software without restriction, including without limitation the rights
to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
copies of the Software, and to permit persons to whom the Software is
furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all
copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
SOFTWARE.
```

## dji-remote

<https://github.com/dimadesu/dji-remote>, MIT License (Copyright (c) 2026 Dmytro Antonov). Not read
directly; credited because the shared pairing identifier (`DJIMediaBLE.sharedIdentifier`) and the
DUML CRC parameters reached Osmosis and osmo-sync from it.

## open-mimo-control

<https://github.com/shiye515/open-mimo-control> has no licence. It was read only to understand how a
native iOS client behaves (for example that the camera's SSID and password arrive in plain text over
Bluetooth). No code, data or text from it is included.

## NIMA image assessment models (idealo/image-quality-assessment)

<https://github.com/idealo/image-quality-assessment>, commit `dceaf7c2d218bc6e80b21d6e147e3b56a21b7f31`
(2019-11-08), Apache License 2.0. Copyright 2018 idealo internet GmbH.

- Bundled: `CameraTransfer/Resources/Models/NIMAAesthetic.mlpackage` and `NIMATechnical.mlpackage`,
  Core ML conversions (float16) of `models/MobileNet/weights_mobilenet_aesthetic_0.07.hdf5`
  (SHA-256 `e563ad91b3d47410e45f7238f07ab8f6abd1bd0c4b18a4b0af9c681a21a91cb2`) and
  `models/MobileNet/weights_mobilenet_technical_0.11.hdf5`
  (SHA-256 `78c8bb95098fd27695de4147465f4fd504d0ca5e11699a487534854b5aeb3036`).
- Modifications: converted with `tools/models/convert_nima.py` (coremltools 8.3.0): the MobileNet
  preprocessing is built into the model's image input, and the mean of the 1–10 rating distribution is
  added as a second output named `score`. The model architecture follows the repository's
  `src/handlers/model_builder.py`.
- Licence text: `CameraTransfer/Resources/Models/LICENSE-NIMA-Apache-2.0.txt` (copied unchanged from
  the repository; it has no NOTICE file). The Apache License 2.0 is compatible with the GPL-3.0.
- Method: H. Talebi and P. Milanfar, "NIMA: Neural Image Assessment", IEEE TIP 2018 (the paper; no
  code or weights from its authors are used).
- Training data, stated honestly: the aesthetic model was trained by idealo on **AVA** (about 250,000
  photos and ratings collected from the DPChallenge photo-contest site and published for research; the
  photos remain their owners' and AVA itself grants no licence to them). The technical model was trained
  on **TID2013** (reference images with synthetic distortions and quality ratings, distributed by its
  authors for research). idealo published the weights under Apache-2.0; whether training on such data
  affects the use of the resulting weights is not settled law. No images from either dataset are in this
  repository or the app; the test images in `CameraTransferTests/ModelParity/` are synthetic, generated
  by the conversion script.

## BioCLIP 2 species model and labels (Imageomics Institute)

Model: BioCLIP 2 (ViT-L/14), Gu et al., NeurIPS 2025, `imageomics/bioclip-2` on the Hugging Face hub, pinned at commit
`2957b322090f9cb17ae72c71981c7218a28d81e0` (weights SHA-256 `b7b2bf6fbc95799e42630e394cf95803892ab447c1a8ab629dbc82fbeaf7dfef`).
MIT licence (model card; the text of the code repository's licence, Copyright (c) 2023-2026 Imageomics Institute and others,
is in `CameraTransfer/Resources/Models/LICENSE-BioCLIP2-MIT.txt` and is shown in the app). MIT is compatible with the GPL-3.0.

- Bundled (when built with the model, not committed): the image encoder converted to Core ML with int8 weights
  (`tools/species-id/build_model.py`, coremltools 8.3.0), packed in `species_model.pack`.
- Labels: text embeddings published with TreeOfLife-200M (`imageomics/TreeOfLife-200M`, commit
  `5f2dc493b3dc0e544438a04038ab15faa646b749`), sliced and quantised to int8; plant rows are per-genus averages. The dataset
  card marks the compilation CC0 1.0; its images (not used here) carry their own licences. Taxonomy names and English common
  names come from the GBIF Backbone Taxonomy (GBIF Secretariat, DOI 10.15468/39omei), licensed CC BY 4.0 according to GBIF's
  dataset record: credit is given here and in the app. Vernacular names inside it have their own upstream sources; no
  separate licence for them was found, so only the ASCII English name of each species is used, as listed by GBIF.
- Training data (stated honestly): BioCLIP 2 was trained on TreeOfLife-200M images, many under CC licences with
  restrictions on the images; whether that affects the weights is not settled law. No training image is in this repository or
  the app.

## RF-DETR Nano animal detector (roboflow/rf-detr), fine-tuned

<https://github.com/roboflow/rf-detr>, rfdetr 1.14.0, Apache License 2.0. Copyright 2025 Roboflow, Inc.

- Bundled: `CameraTransfer/Resources/Models/AnimalDetectorRFDETR.mlpackage` (weights file SHA-256
  `d7427466b26f48ba84d09efd8b72f636875741fa32d2f6e760f4ed177cfec43b`).
- Start weights: the published RF-DETR Nano COCO checkpoint (released by Roboflow under Apache-2.0; its
  README licence table lists "RF-DETR Nano, Small, Medium and Large detection" as Apache 2.0).
- Modifications: the class head was replaced with six groups (bird, mammal, reptile/amphibian, fish,
  insect/arachnid, person) and the model fine-tuned on Open Images V7 boxes (below); exported with
  rfdetr's Core ML exporter (float16), weights quantised to 8 bits with coremltools, and the input and
  outputs renamed. Scripts: the `ml/animal-model` branch. How the app reads it: `docs/DETECTOR-SWITCH.md`.
- Licence text: `CameraTransfer/Resources/Models/LICENSE-RF-DETR-Apache-2.0.txt` (copied unchanged from
  the rfdetr 1.14.0 package; the project has no NOTICE file). The Apache License 2.0 is compatible with
  the GPL-3.0.
- Training data, stated honestly: the fine-tuning used Open Images V7 bounding boxes, **annotations
  licensed by Google LLC under CC BY 4.0**, on images whose Open Images licence field is CC BY 2.0
  (per-image authors and titles are kept with the training data, outside this repository). The COCO
  checkpoint Roboflow started from was trained on COCO (annotations CC BY 4.0, images under their own
  Flickr licences) with a detection head pre-trained on Objects365; whether training on such data
  affects the use of the resulting weights is not settled law. No training image is in this repository
  or the app.
