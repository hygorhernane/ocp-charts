"""A million page views of an imaginary web site, over 30 days."""
import time

import ch

cluster, shards = ch.WANTED["cluster"], ch.WANTED["shards"]
engine = "ReplicatedMergeTree" if cluster else "MergeTree"
for n in range(150):      # until every server has the database, and the Service leads to them
    try:
        if all(ch.rows("SELECT count() FROM system.databases WHERE name = 'demo'", server=s)[0][0] for s in [*ch.SERVERS, ch.URL]):
            break
    except (OSError, ch.Refused):
        pass
    time.sleep(2)
ch.ask(f"""CREATE TABLE IF NOT EXISTS demo.page_views (time DateTime, page LowCardinality(String), country LowCardinality(String), visitor UInt64, milliseconds UInt32)
           ENGINE = {engine} PARTITION BY toYYYYMM(time) ORDER BY (page, time)""")
target = "page_views"
if shards > 1:
    ch.ask("CREATE TABLE IF NOT EXISTS demo.page_views_all AS demo.page_views ENGINE = Distributed(default, demo, page_views, visitor)")
    target = "page_views_all"
ch.ask(f"""CREATE VIEW IF NOT EXISTS demo.top_pages AS SELECT page, count() AS views, uniq(visitor) AS visitors, round(quantile(0.95)(milliseconds)) AS slowest_5_percent_ms
           FROM demo.{target} GROUP BY page ORDER BY views DESC""")
if ch.rows(f"SELECT count() FROM demo.{target}")[0][0] == 0:
    ch.ask(f"""INSERT INTO demo.{target} SELECT toStartOfDay(now()) - toIntervalSecond(cityHash64(number, 1) % 2592000),
               ['/', '/', '/', '/', '/', '/products', '/products', '/products', '/prices', '/prices', '/blog', '/contact'][1 + cityHash64(number, 2) % 12],
               ['BR', 'BR', 'BR', 'PT', 'PT', 'DE', 'NL', 'US', 'AO'][1 + cityHash64(number, 3) % 9], cityHash64(number, 4) % 60000,
               toUInt32(20 + 30 * exp(cityHash64(number, 5) % 300 / 100)) FROM numbers(1000000)""",
           distributed_foreground_insert=1, max_partitions_per_insert_block=200)
print(ch.rows(f"SELECT count() FROM demo.{target}")[0][0], "page views. The most visited pages:")
print(ch.ask("SELECT * FROM demo.top_pages LIMIT 3 FORMAT PrettyCompactMonoBlock"))
