# Weather Frog

An iPhone and iPad weather app with a rotating cast of illustrated animals dressed for the weather. Two to four turn up each hour, each with its common and Latin name: glass frogs, sloths, koalas, pandas, capybaras, bats and snakes, plus a wildcard guest each day.

## What is in version 1
- Illustrated sky and animals for ten kinds of weather, day and night (art in WeatherFrog/Animals: one WebP atlas per animal, 5 x 2 cells; animals.json lists the cast)
- Current conditions, feels-like, high and low, and a one-line summary of what matters now
- Rain timing for the next 2 hours in 15-minute steps
- 24-hour strip with chance-of-rain chart; 14-day forecast with temperature range bars
- Tiles: air quality, UV, wind and gusts, humidity and dew point, visibility, pressure, sunrise and sunset, rain today, moon phase, pollen (where the data exists)
- Animated radar for the past 2 hours
- Official severe weather alerts (United States)
- Current location plus any number of saved places, with search
- °F/°C units, VoiceOver labels, Dynamic Type, Reduce Motion support
- No accounts, ads or tracking

## Data
- Forecast, air quality, pollen, place search: Open-Meteo (CC BY 4.0, free for non-commercial use)
- Air quality: CAMS (Copernicus Atmosphere Monitoring Service), which Open-Meteo asks to be credited alongside it
- Radar: RainViewer (personal use; past frames only, tiles up to zoom 7)
- Alerts: US National Weather Service

Selling the app or adding ads would need paid data plans (or Apple WeatherKit).

## Build
`brew install xcodegen && xcodegen`, then open `WeatherFrog.xcodeproj`. The GitHub workflows do the same:
"Build and test" compiles and runs the unit tests; "TestFlight" signs and uploads (lanes: register, beta).
Needs repository secrets ASC_KEY_ID, ASC_ISSUER_ID, ASC_KEY_P8, MATCH_PASSWORD.

## Status
Compiles and passes its unit tests on the build machine. Not yet run on a device.
