# Weather Frog

An iPhone and iPad weather app with Pip, an original frog mascot who dresses for the weather.

## What is in version 1
- Illustrated sky with Pip reacting to ten kinds of weather, day and night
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
- Radar: RainViewer (personal use; past frames only, tiles up to zoom 7)
- Alerts: US National Weather Service

Selling the app or adding ads would need paid data plans (or Apple WeatherKit).

## Build
`brew install xcodegen && xcodegen`, then open `WeatherFrog.xcodeproj`. The GitHub workflows do the same:
"Build and test" compiles and runs the unit tests; "TestFlight" signs and uploads (lanes: register, beta).
Needs repository secrets ASC_KEY_ID, ASC_ISSUER_ID, ASC_KEY_P8, MATCH_PASSWORD.

## Status
Written 2026-12-13. Not yet compiled or run on a device.
