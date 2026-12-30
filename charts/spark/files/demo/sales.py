"""One million sales of a coffee shop, made up on the spot, added up by the whole cluster."""
from pyspark.sql import SparkSession, functions as f

spark = SparkSession.builder.appName("Coffee shop sales").getOrCreate()
spark.sparkContext.setLogLevel("WARN")
products = spark.createDataFrame([(0, "Espresso", 2.2), (1, "Cappuccino", 3.4), (2, "Tea", 2.0), (3, "Croissant", 2.6), (4, "Cake", 4.1)], ["product", "name", "price"])
sales = spark.range(0, 1_000_000, numPartitions=8).select(
    (f.rand(7) * 5).cast("int").alias("product"), (f.rand(8) * 12 + 1).cast("int").alias("month"), (f.rand(9) * 3 + 1).cast("int").alias("pieces"))
result = (sales.join(products, "product").groupBy("name").agg(
    f.sum("pieces").alias("pieces"), f.round(f.sum(f.col("pieces") * f.col("price")), 2).alias("revenue"),
    f.round(f.sum(f.when(f.col("month") == 12, f.col("pieces") * f.col("price"))), 2).alias("december")).orderBy(f.desc("revenue")))
result.show(truncate=False)
print(f"chart: {sales.count():,} sales added up")
spark.stop()
