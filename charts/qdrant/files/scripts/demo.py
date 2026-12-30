"""Demo: twelve coffees, each with its taste as four numbers. A real program gets such numbers from an AI model, hundreds for each text."""
from q import call, must, wait

NAME = "demo_coffees"
#         name                 country      roast     euro  sweet bitter fruity strong   note
COFFEES = """
Morning Star         | Ethiopia  | light  | 14.5 | 0.6 0.1 0.9 0.2 | Flowers and berries, like tea
Lake Side            | Kenya     | light  | 15.9 | 0.5 0.2 0.9 0.4 | Blackcurrant, fresh and clear
Highland Honey       | Costa Rica| medium | 13.2 | 0.9 0.2 0.6 0.3 | Honey and orange
Old Town             | Italy     | dark   | 11.0 | 0.3 0.8 0.1 0.9 | The classic espresso, thick and strong
Night Shift          | Vietnam   | dark   |  8.9 | 0.2 0.9 0.0 1.0 | Very strong, for long nights
Grandma's Kitchen    | Brazil    | medium |  9.8 | 0.8 0.4 0.2 0.5 | Nuts and chocolate
Santos Harbour       | Brazil    | medium | 10.4 | 0.7 0.5 0.1 0.6 | Round and mild, for every day
Cloud Forest         | Peru      | medium | 12.7 | 0.7 0.3 0.5 0.3 | Caramel and red apple
Volcano              | Guatemala | dark   | 12.1 | 0.4 0.7 0.3 0.8 | Smoke and dark chocolate
Island Rain          | Indonesia | dark   | 13.8 | 0.3 0.7 0.2 0.8 | Earth, wood and spices
Sunday               | Colombia  | medium | 11.6 | 0.8 0.3 0.4 0.4 | Caramel, everybody likes it
Quiet Evening        | Colombia  | light  | 12.9 | 0.7 0.1 0.5 0.1 | Mild and without caffeine
"""

wait()
s, d = call(f"/collections/{NAME}")
if s == 200 and call(f"/collections/{NAME}/points/count", {"exact": True})[1]["result"]["count"] == 12:
    raise SystemExit(print("chart: the demo is already there"))
if s != 200:
    must(f"/collections/{NAME}?timeout=120", {"vectors": {"size": 4, "distance": "Cosine"}, "shard_number": 1}, "PUT", timeout=130)
for field, kind in (("country", "keyword"), ("roast", "keyword"), ("price", "float")):
    must(f"/collections/{NAME}/index?wait=true", {"field_name": field, "field_schema": kind}, "PUT")
points = []
for i, line in enumerate(COFFEES.strip().splitlines(), 1):
    name, country, roast, price, taste, note = (x.strip() for x in line.split("|"))
    points.append({"id": i, "vector": [float(x) for x in taste.split()], "payload": {"name": name, "country": country, "roast": roast, "price": float(price), "note": note}})
must(f"/collections/{NAME}/points?wait=true", {"points": points}, "PUT")
found = must(f"/collections/{NAME}/points/query", {"query": 4, "limit": 3, "with_payload": True})["points"]
print("chart: demo complete. Most like Old Town:", ", ".join(f"{p['payload']['name']} {p['score']:.2f}" for p in found))
