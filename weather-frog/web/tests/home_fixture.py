"""Fixture answers for 'Weather near the animals' home' (js/animal-home-weather.js): one Open-Meteo forecast request
for a single point with current=temperature_2m,weather_code,is_day,precipitation and no hourly or daily block.
harness.Api.handle sends such requests here. Set api.fail to include "home" (or "all") to make the request fail,
and "home-empty" to answer without the numbers."""
import json
from pathlib import Path

FIXTURE = Path(__file__).resolve().parent / "fixtures" / "home-weather.json"
HEADERS = {"Content-Type": "application/json", "Access-Control-Allow-Origin": "*"}


def is_home_request(host, q):
    return (host == "api.open-meteo.com" and "hourly" not in q and "daily" not in q and "," not in q.get("latitude", "")
            and q.get("current", "") == "temperature_2m,weather_code,is_day,precipitation")


def values(lat, lon, imperial=False):
    """The 'current' numbers for a point, as the fixture file gives them (converted for °F and inches)."""
    data = json.loads(FIXTURE.read_text(encoding="utf-8"))
    c = dict(data["points"].get(f"{lat},{lon}", data["default"]))
    if imperial:
        c["temperature_2m"] = round(c["temperature_2m"] * 9 / 5 + 32, 1)
        c["precipitation"] = round(c["precipitation"] / 25.4, 2)
    return c


def answer(api, route, q):
    if "all" in api.fail or "home" in api.fail:
        return route.fulfill(status=500, body="{\"error\":true}", headers={"Access-Control-Allow-Origin": "*"})
    imperial = q.get("temperature_unit") == "fahrenheit"
    current = {} if "home-empty" in api.fail else dict(values(q["latitude"], q["longitude"], imperial), time="2026-12-16T21:00", interval=900)
    body = {"latitude": float(q["latitude"]), "longitude": float(q["longitude"]), "utc_offset_seconds": 0, "timezone": "GMT",
            "current_units": {"temperature_2m": "°F" if imperial else "°C", "precipitation": "inch" if imperial else "mm"}, "current": current}
    return route.fulfill(status=200, body=json.dumps(body), headers=HEADERS)
