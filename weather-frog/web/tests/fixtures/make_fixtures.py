"""Writes the JSON fixtures used by the Playwright tests. They follow the real response shapes of
Open-Meteo (forecast, air quality, geocoding), api.weather.gov alerts and RainViewer, including nulls.
All fixtures are pinned to one moment, NOW, and the tests freeze the browser clock there.
Run: python3 tests/fixtures/make_fixtures.py"""
import json, math, struct, zlib
from pathlib import Path

HERE = Path(__file__).parent
NOW = 1797373200  # 2026-12-15 22:20 UTC (2:20 PM in Portland)

PLACES = {
    # key: (lat, lon, tz, offset seconds, scenario)
    "pdx": (45.5152, -122.6784, "America/Los_Angeles", -28800, "rain-soon"),
    "denver": (39.7392, -104.9903, "America/Denver", -25200, "snow"),
    "lisbon": (38.7167, -9.1333, "Europe/Lisbon", 0, "clear-night"),
}


def f2c(f):
    return None if f is None else round((f - 32) * 5 / 9, 1)


def forecast(key, metric=False):
    lat, lon, tz, off, sc = PLACES[key]
    local_now = NOW + off
    today0 = local_now - local_now % 86400 - off  # local midnight today, as unix time
    start = today0 - 86400
    H = {k: [] for k in ["time", "temperature_2m", "apparent_temperature", "precipitation_probability", "precipitation", "weather_code",
                         "wind_speed_10m", "wind_gusts_10m", "uv_index", "visibility", "dew_point_2m", "is_day", "snowfall", "cloud_cover"]}
    base = {"rain-soon": (50, 61), "snow": (18, 31), "clear-night": (50, 61)}[sc]
    for i in range(15 * 24):
        t = start + i * 3600
        hr = ((t + off) // 3600) % 24
        rel = i - (NOW - start) // 3600  # hours from now (0 = this hour)
        day = 1 if 7 <= hr < 17 else 0
        d = i // 24
        lo, hi = base
        shift = [0, 0, 3, -2, 4, 1, -3, 2, 5, 0, -1, 3, 2, -2, 1][d]
        if d == 0:
            shift = -4  # yesterday cooler, for the "today vs yesterday" sentence
        temp = lo + shift + (hi - lo) * max(0, math.sin((hr - 6) / 13 * math.pi))
        code, pop, precip, snow, cloud = 1 if day else 0, 5, 0.0, 0.0, 15
        if sc == "rain-soon":
            if 2 <= rel <= 8:
                code, pop, precip, cloud = 61 if rel < 6 else 63, 70 + rel * 2, 0.03 + rel * 0.01, 95
            elif 0 <= rel < 2:
                code, pop, cloud = 3, 35, 90
            elif 30 <= rel < 36:
                code, pop, precip = 80, 55, 0.02
        elif sc == "snow":
            if -6 <= rel <= 14:
                code, pop, precip, snow, cloud = 73 if rel < 8 else 71, 95 - max(0, rel) * 3, 0.03, 0.4 if rel < 8 else 0.15, 100
            elif 15 <= rel < 30:
                code, pop, cloud = 3, 20, 85
        temp_f = round(temp, 1)
        H["time"].append(t)
        H["temperature_2m"].append(temp_f)
        H["apparent_temperature"].append(round(temp_f - (6 if sc == "snow" else 2), 1))
        H["precipitation_probability"].append(pop)
        H["precipitation"].append(round(precip, 2))
        H["weather_code"].append(code)
        H["wind_speed_10m"].append(round(6 + 4 * math.sin(i / 5) + (8 if sc == "snow" and rel < 10 else 0), 1))
        H["wind_gusts_10m"].append(round((6 + 4 * math.sin(i / 5)) * 1.7 + (12 if sc == "snow" and rel < 10 else 0), 1))
        uv = round(max(0, math.sin((hr - 7) / 10 * math.pi)) * (2.5 if sc == "snow" else 4.2), 2) if day else 0
        H["uv_index"].append(uv)
        H["visibility"].append(24140 if sc != "snow" else (1800 if rel < 8 else 9000))
        H["dew_point_2m"].append(round(temp_f - 8, 1))
        H["is_day"].append(day)
        H["snowfall"].append(round(snow, 2))
        H["cloud_cover"].append(cloud)
    # Real feeds have gaps: put some nulls in.
    if sc == "rain-soon":
        for i in range(300, 360):
            H["visibility"][i] = None
            H["uv_index"][i] = None
        H["apparent_temperature"][200] = None
        H["precipitation_probability"][250] = None
    # Daily rows from the hourly ones (as Open-Meteo would report them).
    D = {k: [] for k in ["time", "weather_code", "temperature_2m_max", "temperature_2m_min", "sunrise", "sunset", "uv_index_max",
                         "precipitation_sum", "precipitation_probability_max", "wind_speed_10m_max", "snowfall_sum"]}
    for d in range(15):
        s = slice(d * 24, d * 24 + 24)
        temps = H["temperature_2m"][s]
        codes = H["weather_code"][s]
        pops = [p for p in H["precipitation_probability"][s] if p is not None]
        D["time"].append(start + d * 86400)
        D["weather_code"].append(max(codes))
        D["temperature_2m_max"].append(max(temps))
        D["temperature_2m_min"].append(min(temps))
        D["sunrise"].append(start + d * 86400 + int(7.3 * 3600))
        D["sunset"].append(start + d * 86400 + int(16.95 * 3600))
        D["uv_index_max"].append(max(u for u in H["uv_index"][s] if u is not None) if any(u is not None for u in H["uv_index"][s]) else None)
        D["precipitation_sum"].append(round(sum(H["precipitation"][s]), 2))
        D["precipitation_probability_max"].append(max(pops) if pops else None)
        D["wind_speed_10m_max"].append(max(H["wind_speed_10m"][s]))
        D["snowfall_sum"].append(round(sum(H["snowfall"][s]), 2))
    if sc == "rain-soon":
        D["temperature_2m_max"][14] = None  # the far end of the feed can be missing
    cur_i = (NOW - start) // 3600
    q = NOW - NOW % 900
    M = {"time": [q + (k - 4) * 900 for k in range(12)], "precipitation": []}
    for k in range(12):
        step = k - 4
        if sc == "rain-soon":
            M["precipitation"].append(0.0 if step < 3 else round(0.01 * (step - 2), 2))
        elif sc == "snow":
            M["precipitation"].append(0.02 if step < 6 else 0.0)
        else:
            M["precipitation"].append(0.0)
    M["precipitation"][-1] = None  # last step not yet available
    current = {
        "time": q, "interval": 900,
        "temperature_2m": H["temperature_2m"][cur_i], "relative_humidity_2m": 88 if sc == "snow" else 71,
        "apparent_temperature": H["apparent_temperature"][cur_i], "is_day": H["is_day"][cur_i], "precipitation": H["precipitation"][cur_i],
        "weather_code": H["weather_code"][cur_i], "cloud_cover": H["cloud_cover"][cur_i],
        "pressure_msl": None if sc == "rain-soon" else 1011.4, "wind_speed_10m": H["wind_speed_10m"][cur_i],
        "wind_direction_10m": 240 if sc != "clear-night" else None, "wind_gusts_10m": H["wind_gusts_10m"][cur_i],
    }
    if metric:
        for blk, keys in ((H, ["temperature_2m", "apparent_temperature", "dew_point_2m"]), (D, ["temperature_2m_max", "temperature_2m_min"]),
                          (current, ["temperature_2m", "apparent_temperature"])):
            for k in keys:
                blk[k] = [f2c(v) for v in blk[k]] if isinstance(blk[k], list) else f2c(blk[k])
        for blk, keys in ((H, ["wind_speed_10m", "wind_gusts_10m"]), (D, ["wind_speed_10m_max"]), (current, ["wind_speed_10m", "wind_gusts_10m"])):
            for k in keys:
                conv = lambda v: None if v is None else round(v * 1.609, 1)
                blk[k] = [conv(v) for v in blk[k]] if isinstance(blk[k], list) else conv(blk[k])
        for blk, keys in ((H, ["precipitation"]), (D, ["precipitation_sum"]), (M, ["precipitation"]), (current, ["precipitation"])):
            for k in keys:
                conv = lambda v: None if v is None else round(v * 25.4, 1)
                blk[k] = [conv(v) for v in blk[k]] if isinstance(blk[k], list) else conv(blk[k])
        H["snowfall"] = [round(v * 2.54, 2) for v in H["snowfall"]]
        D["snowfall_sum"] = [round(v * 2.54, 2) for v in D["snowfall_sum"]]
    tu, wu, pu = ("°C", "km/h", "mm") if metric else ("°F", "mp/h", "inch")
    return {
        "latitude": round(lat, 4), "longitude": round(lon, 4), "generationtime_ms": 0.5, "utc_offset_seconds": off, "timezone": tz,
        "timezone_abbreviation": {"America/Los_Angeles": "GMT-8", "America/Denver": "GMT-7", "Europe/Lisbon": "GMT"}[tz], "elevation": 20.0,
        "current_units": {"time": "unixtime", "interval": "seconds", "temperature_2m": tu}, "current": current,
        "minutely_15_units": {"time": "unixtime", "precipitation": pu}, "minutely_15": M,
        "hourly_units": {"time": "unixtime", "temperature_2m": tu, "wind_speed_10m": wu, "precipitation": pu}, "hourly": H,
        "daily_units": {"time": "unixtime", "temperature_2m_max": tu}, "daily": D,
    }


def air(pollen):
    cur = {"time": NOW - NOW % 3600, "interval": 3600, "us_aqi": 38 if not pollen else 21, "pm2_5": 7.9, "pm10": 13.2, "ozone": 58.0,
           "grass_pollen": None, "birch_pollen": None, "ragweed_pollen": None}
    if pollen:
        cur.update({"grass_pollen": 3.1, "birch_pollen": 0.0, "ragweed_pollen": None})
    return {"latitude": 0, "longitude": 0, "generationtime_ms": 0.3, "utc_offset_seconds": 0, "timezone": "GMT", "current_units": {}, "current": cur}


ALERT = {"type": "FeatureCollection", "features": [{
    "id": "https://api.weather.gov/alerts/urn:oid:2.49.0.1.840.0.fixture.1", "type": "Feature", "geometry": None,
    "properties": {"id": "urn:oid:2.49.0.1.840.0.fixture.1", "event": "Winter Storm Warning", "severity": "Severe", "certainty": "Likely",
                   "headline": "Winter Storm Warning issued December 15 at 1:00PM MST until December 16 at 11:00AM MST by NWS Boulder CO",
                   "description": "* WHAT...Heavy snow expected. Total snow accumulations of 6 to 10 inches.\n\n* WHERE...Denver metro area.\n\n* IMPACTS...Travel could be very difficult.",
                   "instruction": "If you must travel, keep an extra flashlight, food, and water in your vehicle in case of an emergency.",
                   "senderName": "NWS Boulder CO", "expires": "2026-12-16T11:00:00-07:00"}}], "title": "Current watches, warnings, and advisories"}

GEO = {
    "denver": {"results": [{"id": 5419384, "name": "Denver", "latitude": 39.73915, "longitude": -104.9847, "elevation": 1609.0, "feature_code": "PPLA",
                            "country_code": "US", "timezone": "America/Denver", "population": 715522, "country": "United States", "admin1": "Colorado"},
                           {"id": 4853779, "name": "Denver", "latitude": 41.72, "longitude": -92.33, "country_code": "US", "timezone": "America/Chicago",
                            "country": "United States", "admin1": "Iowa"}], "generationtime_ms": 0.8},
    "lisbon": {"results": [{"id": 2267057, "name": "Lisbon", "latitude": 38.71667, "longitude": -9.13333, "country_code": "PT", "timezone": "Europe/Lisbon",
                            "country": "Portugal", "admin1": "Lisbon"}], "generationtime_ms": 0.6},
    "portland": {"results": [{"id": 5391959, "name": "Portland", "latitude": 45.51520, "longitude": -122.67840, "country_code": "US",
                                   "timezone": "America/Los_Angeles", "country": "United States", "admin1": "Oregon"}], "generationtime_ms": 0.6},
    "empty": {"generationtime_ms": 0.4},
}

RADAR = {"version": "2.0", "generated": NOW, "host": "https://tilecache.rainviewer.com",
         "radar": {"past": [{"time": NOW - NOW % 600 - k * 600, "path": f"/v2/radar/{NOW - NOW % 600 - k * 600}"} for k in range(12, -1, -1)], "nowcast": []},
         "satellite": {"infrared": []}}


def png(w, h, rgba, grid=None):
    def px(x, y):
        return bytes(grid) if grid and (x % 64 == 0 or y % 64 == 0) else bytes(rgba)
    raw = b"".join(b"\x00" + b"".join(px(x, y) for x in range(w)) for y in range(h))
    chunk = lambda t, d: struct.pack(">I", len(d)) + t + d + struct.pack(">I", zlib.crc32(t + d) & 0xFFFFFFFF)
    return b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", w, h, 8, 6, 0, 0, 0)) + chunk(b"IDAT", zlib.compress(raw)) + chunk(b"IEND", b"")


if __name__ == "__main__":
    out = {}
    for k in PLACES:
        out[f"forecast-{k}-imperial.json"] = forecast(k)
        out[f"forecast-{k}-metric.json"] = forecast(k, True)
    out["air-us.json"] = air(False)
    out["air-eu.json"] = air(True)
    out["alerts-denver.json"] = ALERT
    out["alerts-none.json"] = {"type": "FeatureCollection", "features": [], "title": "Current watches, warnings, and advisories"}
    for k, v in GEO.items():
        out[f"geocode-{k.replace(' ', '-')}.json"] = v
    out["rainviewer.json"] = RADAR
    for name, data in out.items():
        (HERE / name).write_text(json.dumps(data, separators=(",", ":")))
    (HERE / "tile-map.png").write_bytes(png(256, 256, (214, 232, 201, 255), grid=(170, 190, 160, 255)))
    (HERE / "tile-radar.png").write_bytes(png(256, 256, (40, 110, 255, 0), grid=(40, 110, 255, 220)))
    print(f"wrote {len(out) + 2} fixtures")
