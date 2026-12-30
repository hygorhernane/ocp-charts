"""A week of weather from three stations, a page with graphs, and a task that adds new values every ten minutes. The numbers are made up."""
import math
import time

import ifx

STATIONS = {"airport": 21.0, "city": 24.0, "hill": 18.5}
TASK = '''import "array"
import "date"
import "math"

option task = {name: "Demo: new weather", every: 10m}

now10 = date.truncate(t: now(), unit: 10m)
day = float(v: int(v: now10)) / 86400000000000.0 * 2.0 * math.pi
row = (station, base) => ({_time: now10, _measurement: "weather", station: station, _field: "temperature", _value: base + 5.0 * math.sin(x: day + 4.0)})

array.from(rows: [%s])
    |> to(bucket: "demo")
''' % ", ".join(f'row(station: "{s}", base: {b:.1f})' for s, b in STATIONS.items())


def graph(name, field, y, unit):
    return {"kind": "Xy", "name": name, "geom": "line", "position": "overlaid", "height": 4, "width": 9, "yPos": y, "legendOpacity": 1, "legendOrientationThreshold": 100000000,
            "xCol": "_time", "yCol": "_value", "axes": [{"name": "x", "base": "10", "scale": "linear"}, {"name": "y", "base": "10", "scale": "linear", "suffix": unit}],
            "colors": [{"id": "c1", "name": "Nineteen Eighty Four", "type": "scale", "hex": h} for h in ("#31C0F6", "#A500A5", "#FF7E27")],
            "queries": [{"query": f'from(bucket: "demo") |> range(start: v.timeRangeStart, stop: v.timeRangeStop) |> filter(fn: (r) => r._measurement == "weather" and r._field == "{field}")'
                                  ' |> aggregateWindow(every: v.windowPeriod, fn: mean, createEmpty: false)'}]}


def single(name, y, station):
    return {"kind": "Single_Stat", "name": name, "height": 2, "width": 3, "xPos": 9, "yPos": y, "suffix": " °C", "decimalPlaces": 1, "colors": [{"id": "base", "name": "laser", "type": "text", "hex": "#00C9FF"}],
            "queries": [{"query": f'from(bucket: "demo") |> range(start: -30d) |> filter(fn: (r) => r._measurement == "weather" and r._field == "temperature" and r.station == "{station}") |> last()'}]}


org = ifx.wait()
if "demo" not in ifx.buckets(org):
    ifx.must("/api/v2/buckets", {"orgID": org, "name": "demo", "description": "Example data", "retentionRules": [{"type": "expire", "everySeconds": 30 * 86400}]})
end = int(time.time()) // 600 * 600
lines = []
for t in range(end - 7 * 86400, end + 1, 600):
    day = t / 86400 * 2 * math.pi
    for s, base in STATIONS.items():
        lines.append(f"weather,station={s} temperature={base + 5 * math.sin(day + 4):.2f},humidity={65 - 15 * math.sin(day + 4) + 4 * math.sin(day * 3.7):.1f} {t}000000000")
s, d, _ = ifx.write("demo", lines)
if s != 204:
    raise SystemExit(f"chart: writing the example data answered {s}: {d}")
if not any(x["name"] == "Demo: weather" for x in ifx.must("/api/v2/dashboards" + ifx.q(orgID=org, limit=100))["dashboards"]):
    ifx.must("/api/v2/templates/apply", {"dryRun": False, "orgID": org, "template": {"contents": [{
        "apiVersion": "influxdata.com/v2alpha1", "kind": "Dashboard", "metadata": {"name": "demo-weather"},
        "spec": {"name": "Demo: weather", "description": "Made-up weather of three stations. Set the time range to 7 days.", "charts": [
            graph("Temperature", "temperature", 0, " °C"), graph("Humidity", "humidity", 4, " %"),
            single("Airport now", 0, "airport"), single("City now", 2, "city"), single("Hill now", 4, "hill")]}}]}})
if not ifx.must("/api/v2/tasks" + ifx.q(orgID=org, name="Demo: new weather"))["tasks"]:
    ifx.must("/api/v2/tasks", {"orgID": org, "flux": TASK, "status": "active"})
print(f"demo: {2 * len(lines)} values in the bucket demo, the page \"Demo: weather\", and a task that adds new ones")
