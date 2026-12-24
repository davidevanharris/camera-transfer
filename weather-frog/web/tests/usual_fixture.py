"""Fixture answers for 'Today versus the usual' (js/today-vs-usual.js): Open-Meteo's past weather,
https://archive-api.open-meteo.com/v1/archive, asked ten times (one 15-day window for each of the last ten years)
with daily=temperature_2m_max,temperature_2m_min in °C. harness.Api.handle sends that host here.

The answer has the real response shape. Its numbers are worked out from the dates so that the average over the ten
years is exactly the usual high and low below: each day of a window is a little under or over (evenly, so a window
averages to its year's value), and each year is a little under or over (evenly, so the ten average to the usual).

Tests can set on the Api object:
  api.usual = {"hi": 9.0, "lo": 3.0}     the usual in °C (the default is DEFAULT)
  api.fail including "usual" (or "all")   every request fails
  api.fail including "usual-one"          only the oldest year's request fails
  api.fail including "usual-gaps"         the answers come back, but with too few days of numbers"""
import json
from datetime import date, timedelta

HOST = "archive-api.open-meteo.com"
DEFAULT = {"hi": 9.0, "lo": 3.0}
HEADERS = {"Content-Type": "application/json", "Access-Control-Allow-Origin": "*"}
NOW_YEAR = 2026  # the year of harness.NOW_MS


def is_usual_request(host):
    return host == HOST


def daily(start, end, usual):
    """The 'daily' block for one window: one row per day from start to end (ISO dates)."""
    d0, d1 = date.fromisoformat(start), date.fromisoformat(end)
    days = [d0 + timedelta(n) for n in range((d1 - d0).days + 1)]
    mid = (len(days) - 1) / 2
    year = (d0 + timedelta(int(mid))).year
    tilt = (NOW_YEAR - year - 5.5) * 0.2          # years 1 to 10 back: -0.9 ... +0.9, which average to nothing
    wig = [round((i - mid) * 0.1, 1) for i in range(len(days))]
    return {"time": [d.isoformat() for d in days],
            "temperature_2m_max": [round(usual["hi"] + tilt + w, 2) for w in wig],
            "temperature_2m_min": [round(usual["lo"] + tilt + w, 2) for w in wig]}


def answer(api, route, q):
    fail = api.fail
    start, end = q.get("start_date", ""), q.get("end_date", "")
    oldest = start[:4] == str(NOW_YEAR - 10) or end[:4] == str(NOW_YEAR - 10)
    if "all" in fail or "usual" in fail or ("usual-one" in fail and oldest):
        return route.fulfill(status=500, body="{\"error\":true}", headers={"Access-Control-Allow-Origin": "*"})
    block = daily(start, end, getattr(api, "usual", None) or DEFAULT)
    if "usual-gaps" in fail:
        for key in ("temperature_2m_max", "temperature_2m_min"):
            block[key] = [v if i < 3 else None for i, v in enumerate(block[key])]
    body = {"latitude": float(q["latitude"]), "longitude": float(q["longitude"]), "utc_offset_seconds": 0, "timezone": "GMT",
            "daily_units": {"time": "iso8601", "temperature_2m_max": "°C", "temperature_2m_min": "°C"}, "daily": block}
    return route.fulfill(status=200, body=json.dumps(body), headers=HEADERS)
