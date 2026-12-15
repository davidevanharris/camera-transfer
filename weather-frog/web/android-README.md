# Weather Frog on Android

There are two ways to get Weather Frog on an Android phone. Both use the same web app in this folder.

## 1. Install it from the website (simplest)

Once the web app is hosted (for example on GitHub Pages, see below):

1. Open the site in Chrome on the phone.
2. Tap the three-dot menu, then **Add to Home screen** (or **Install app**).
3. Weather Frog appears with its frog icon and opens full screen, like any other app.

It keeps working offline: the app and the animal drawings are saved on the phone, and the last forecast for each place is shown, marked with its age.

## 2. Install the APK built by GitHub Actions

The workflow `ci/weather-frog-android.yml` wraps the web app with [Capacitor](https://capacitorjs.com/) and builds a **debug** APK.

Set up once:

1. Put this folder in the repository at `weather-frog/web`.
2. Copy `ci/weather-frog-android.yml` and `ci/weather-frog-web.yml` to `.github/workflows/` in the repository.
3. Push. The Android workflow runs on changes to `weather-frog/web`, or by hand from the **Actions** tab ("Run workflow").

Get the APK:

1. Open the finished run in the **Actions** tab.
2. Download the artifact **weather-frog-debug-apk** (a zip holding `weather-frog-debug.apk`).
3. Copy the APK to the phone and open it. Android asks to allow installing apps from that source (Files, Drive or Chrome): allow it for this install.

What the workflow does, step by step: copies the web app (without tests and CI files) into a fresh Capacitor 6 project, sets the app id `com.davidharris.weatherfrog` and the name "Weather Frog", adds location permission to the Android manifest, tries to make launcher icons from `icons/icon-512.png` (if that step fails the app keeps Capacitor's default icon), then runs `./gradlew assembleDebug`.

Notes:

- A debug APK is fine for your own phones. Publishing on Google Play needs a signed release build and a Play developer account; that is not set up.
- Inside the APK the app still fetches weather from Open-Meteo, the US National Weather Service and RainViewer, so it needs the internet for fresh forecasts.
- The radar map loads the Leaflet library from cdnjs the first time Radar is opened.

**The workflows are untested.** They were written without being able to run GitHub Actions. If the first run fails, the log shows which step; the usual suspects are Capacitor or Java version changes (Capacitor 6 needs JDK 17, Capacitor 7 needs JDK 21).

## Hosting the web app on GitHub Pages

1. In the repository on GitHub: **Settings > Pages**.
2. Source: **GitHub Actions**, with a small Pages workflow that uploads `weather-frog/web` as the site (or, for a public repo, serve the branch and open `/weather-frog/web/`).
3. Pages serves over HTTPS, which the service worker, location and "Add to Home screen" all need.

All paths in the app are relative, so it works from any sub-folder.

## Running the tests locally

```
pip install playwright pillow
python3 -m playwright install chromium
python3 tests/run_all.py            # all tests
python3 tests/run_all.py layout     # only tests whose name contains "layout"
```

Screenshots are written to `tests/shots/`. Fixtures in `tests/fixtures/` are regenerated with `python3 tests/fixtures/make_fixtures.py`.
