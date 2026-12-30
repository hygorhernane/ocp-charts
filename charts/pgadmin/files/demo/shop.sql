-- A small web shop, to have something to look at.
CREATE TABLE customers (id integer GENERATED ALWAYS AS IDENTITY PRIMARY KEY, name text NOT NULL, city text NOT NULL, since date NOT NULL);
CREATE TABLE products  (id integer GENERATED ALWAYS AS IDENTITY PRIMARY KEY, name text NOT NULL UNIQUE, price numeric(8,2) NOT NULL CHECK (price > 0));
CREATE TABLE orders    (id integer GENERATED ALWAYS AS IDENTITY PRIMARY KEY, customer integer NOT NULL REFERENCES customers, product integer NOT NULL REFERENCES products,
                        amount integer NOT NULL CHECK (amount > 0), day date NOT NULL);
CREATE INDEX ON orders (day);
INSERT INTO products (name, price) VALUES ('Coffee', 12.50), ('Tea', 8.90), ('Cup', 6.00), ('Kettle', 39.00), ('Filter paper', 3.20);
INSERT INTO customers (name, city, since)
  SELECT 'Customer ' || n, (ARRAY['Lisbon','Athens','Recife','Utrecht','Nairobi'])[1 + n % 5], date '2026-01-01' + n % 300 FROM generate_series(1, 200) n;
INSERT INTO orders (customer, product, amount, day)
  SELECT 1 + n * 7 % 200, 1 + n * 3 % 5, 1 + n % 4, date '2026-01-01' + n % 360 FROM generate_series(1, 5000) n;
CREATE VIEW revenue_per_month AS
  SELECT date_trunc('month', day)::date AS month, sum(amount * price) AS revenue, count(*) AS orders FROM orders JOIN products p ON p.id = product GROUP BY 1 ORDER BY 1;
COMMENT ON VIEW revenue_per_month IS 'Try: SELECT * FROM revenue_per_month, then the chart button';
ANALYZE;
