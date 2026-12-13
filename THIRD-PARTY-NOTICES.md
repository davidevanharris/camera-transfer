# Third-party notices

Camera Transfer is licensed under the GPL-3.0 (see `LICENSE`). It contains no third-party libraries.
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
