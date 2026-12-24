# Weather Frog: handoff for a session that can run Xcode

Read this first if you are picking the app up on a Mac with Xcode. Until now every change was compiled on GitHub's
Mac runner and never seen in a simulator, so layout and animation problems were only found from the owner's
screenshots. Your advantage is that you can build, run and look.

## What the app is
A kids' weather app about threatened animals. Each day shows one real landscape and one to three animals that live
there. iPhone and iPad (SwiftUI, iOS 17+), plus a web/Android version in `web/`.

## Layout of the code
- `WeatherFrog/` SwiftUI app. `project.yml` is an XcodeGen project (`xcodegen generate`, then build scheme `WeatherFrog`).
- `WeatherFrog/Animals/` data and pictures, copied flat into the app bundle:
  - `animals.json`, `landscapes.json`: the 32 animals and 20 landscapes.
  - `<id>.webp`: each animal's 5 x 2 sheet of illustrated poses. `land-<id>.webp`: landscape pictures.
  - `<id>-parts.webp`: the animal as separate puppet parts. The rig table is `web/js/data/rigs.js`.
  - `scene.html` + `scene.bundle.js`: the animated scene (generated, see below).
- `web/` plain HTML/JS web app. `web/js/critters.js` is the animation engine; `web/js/scene.js` is the page around it.
- `web/tests/` Playwright tests: `python3 tests/run_all.py` from `web/` (needs `sprites/`: copy `WeatherFrog/Animals/*.webp` into `web/sprites/` first).

## "Lifelike" art style
One of the art styles shows every animal as one lifelike cut-out picture (`WeatherFrog/Animals/photo-<id>.webp`) in a
lifelike picture of its home (`photo-land-<id>.webp`). The pictures were made for this app in ChatGPT (image model, GPT-6.3),
one request each; none is a photograph, and none comes from Wikimedia Commons.
- `web/tools/build_lifelike.py <pictures dir> <WeatherFrog/Animals>` turns the originals (`wf-ani-<id>.png` on a transparent
  background, `wf-land-<id>.png` 1536 x 1024) into the app's pictures and writes `web/js/data/photos.js`. It makes the sky of
  each landscape see-through, so the app's weather sky shows behind the trees. Copy the results into `web/sprites/` for tests.
- Each landscape was asked for with its four secret spots in order from left to right, so the spot names in
  `landscapes.json` fit the picture. A new landscape picture must keep that order and leave the bottom third open ground.
- An animal picture cannot move its legs: the engine moves it as one piece (`Character.photo` in `web/js/critters.js`), with no hats.
- These pictures show what each species looks like as well as the image model could manage; they have not been checked by
  a zoologist. The real photographs in each animal's Learn more are separate and still come from Wikimedia Commons.

## Apple Watch app
`WatchApp/` is a single-target SwiftUI watch app (watchOS 10+, target `WeatherFrogWatch`, bundle ID
`com.davidharris.WeatherFrog.watchkitapp`), embedded in the iPhone app (`WeatherFrog.app/Watch`). Pages: Frog face
(an in-app clock with the day's weather and one of the day's animals, a different one each hour; the app opens here),
Now (place, temperature, one-line summary, high/low, all of today's animals), What to wear, Next 8 hours (ending with
the short notes that used to be the About page); tapping an animal on the face or on Now opens its status and its
short kid sentence (the home sentence when there is none). It compiles the phone's `Core/` files listed in `project.yml` rather than copies.
- Place: the phone sends its selected place (name, coordinates rounded to 2 decimals) and units with
  WatchConnectivity (`Core/WatchLink.swift` on the phone, `PhoneLink` in `WatchApp/WatchModel.swift`). Without that,
  the watch asks for its own location; failing both it asks the child to open the phone app.
- Animal pictures: small PNGs of cell 0 in `WatchApp/Animals/`, made by `python3 tools/make_watch_pictures.py`
  (rerun after adding an animal; a unit test checks every animal has one). WebP atlases are not shipped to the watch.
- Never seen on a watch or simulator screen yet: CI only compiles it.

## How the animals are animated
One engine for every platform: `web/js/critters.js`. Each animal is a skeleton puppet (plans: quad, frog, bat, bird,
snake) run by a fixed 1/60 s simulation with a small brain per animal. On iPhone the landscape scene is that same web
code in a see-through `WKWebView` (`UI/SceneWebView.swift`, used by `LandscapeView` in `UI/AnimalViews.swift`). The
native SwiftUI scene is only a fallback if the page fails.

After changing anything under `web/js/` that the scene uses, rebuild the page the app ships:

    cd weather-frog/web && sh tools/build_ios_scene.sh

The app tells the page what to show with `WFScene.set({ day, mood, night, speed, calm })`; the page reports
`ready`, `animal` (tapped) and `spots` (hidden spots found). See the top of `web/js/ios-scene.js`.

To look at rigs outside the app, open `web/tests/rigtest.html` through a local web server
(`?ids=panda-red,bluesided&base=../sprites/` plus `idle=0.5` or `seq=0.1` for a strip of frames).

## What most needs eyes on a simulator or device
1. The scene inside the scrolling Forecast screen: does the screen still scroll when a drag starts on the animals;
   does the scene fit above the tab bar on small phones; are name tags under the animals.
2. Animation quality. The owner wants lifelike movement. Known weak spots: frog proportions and jump, the snakes'
   side-view wave, wings (one flat part squashed to flap), the join between parts on some animals, and idle fidgets.
   Tune by looking, per animal if needed (`rigs.js` entries accept overrides such as `limb`, `wingScale`, `sit`).
3. Eating and each animal's special behaviour are acted out by the puppet with simple moves (`perform()` in
   `critters.js`); they could be much richer.
4. Reduce Motion: the animals deliberately keep moving; only the app's "Keep the scene still" switch stops them.

## Rules the owner has set
- The repository is public: nothing identifying a person, device, location or email in code, tests, commits or logs.
- Characters are our own; do not imitate any other weather app's mascot.
- Free, non-commercial data only: Open-Meteo, RainViewer, US National Weather Service. No accounts, ads or tracking.
- Every link out of the app sits behind an "Ask a grown-up" check.
- Each animal shows its common and Latin name. Facts about animals are quoted briefly with the source named.
- Do not delete files or download anything to the owner's computer without asking.
- New drawings are made in ChatGPT only with the owner's say-so (part sheets: `web/tools/slice_parts.py` explains the format).

## Shipping
GitHub Actions: "Weather Frog build and test" runs on every push (it compiles the watch app too); "Weather Frog TestFlight" (lane `beta`) uploads a
build: `gh workflow run weather-frog-testflight.yml --ref main -f lane=beta`. The shared Mac runner is often busy;
a run that fails with no steps just needs dispatching again.
