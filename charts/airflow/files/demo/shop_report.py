"""
### The daily report of a small shop

An example made by the chart (`demo.enabled`). It shows how a workflow is built:

1. `orders` makes some orders, as a shop system would.
2. `total_of` runs once per country, at the same time: Airflow makes as many tasks as there are countries.
3. `report` waits for all of them and writes the result to its log.
"""
import random
from datetime import datetime, timedelta

from airflow.sdk import dag, task


@dag(schedule="*/10 * * * *", start_date=datetime(2026, 1, 1), catchup=False, max_active_runs=1, tags=["demo"], doc_md=__doc__,
     is_paused_upon_creation=False, default_args={"retries": 2, "retry_delay": timedelta(seconds=20)})
def shop_report():
    @task
    def orders() -> list[dict]:
        return [{"country": c, "amounts": [round(random.uniform(5, 200), 2) for _ in range(random.randint(3, 12))]}
                for c in ("Brazil", "Germany", "Portugal")]

    @task(map_index_template="{{ order['country'] }}")
    def total_of(order: dict) -> dict:
        return {"country": order["country"], "orders": len(order["amounts"]), "total": round(sum(order["amounts"]), 2)}

    @task
    def report(totals: list[dict]) -> None:
        for t in sorted(totals, key=lambda t: -t["total"]):
            print(f"{t['country']:<10} {t['orders']:>3} orders {t['total']:>10.2f}")
        print(f"{'All':<10} {sum(t['orders'] for t in totals):>3} orders {sum(t['total'] for t in totals):>10.2f}")

    report(total_of.expand(order=orders()))


shop_report()
