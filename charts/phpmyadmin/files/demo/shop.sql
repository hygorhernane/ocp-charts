-- A small web shop, to have something to look at.
USE shop;
CREATE TABLE customers (id int AUTO_INCREMENT PRIMARY KEY, name varchar(80) NOT NULL, city varchar(60) NOT NULL, since date NOT NULL);
CREATE TABLE products  (id int AUTO_INCREMENT PRIMARY KEY, name varchar(80) NOT NULL UNIQUE, price decimal(8,2) NOT NULL CHECK (price > 0));
CREATE TABLE orders    (id int AUTO_INCREMENT PRIMARY KEY, customer int NOT NULL, product int NOT NULL, amount int NOT NULL CHECK (amount > 0), day date NOT NULL,
                        KEY (day), FOREIGN KEY (customer) REFERENCES customers (id), FOREIGN KEY (product) REFERENCES products (id));
INSERT INTO products (name, price) VALUES ('Coffee', 12.50), ('Tea', 8.90), ('Cup', 6.00), ('Kettle', 39.00), ('Filter paper', 3.20);
INSERT INTO customers (name, city, since)
  SELECT CONCAT('Customer ', seq), ELT(1 + seq % 5, 'Lisbon', 'Athens', 'Recife', 'Utrecht', 'Nairobi'), '2026-01-01' + INTERVAL seq % 300 DAY FROM seq_1_to_200;
INSERT INTO orders (customer, product, amount, day)
  SELECT 1 + seq * 7 % 200, 1 + seq * 3 % 5, 1 + seq % 4, '2026-01-01' + INTERVAL seq % 360 DAY FROM seq_1_to_5000;
CREATE VIEW revenue_per_month AS
  SELECT DATE_FORMAT(day, '%Y-%m') AS month, SUM(amount * price) AS revenue, COUNT(*) AS orders FROM orders JOIN products p ON p.id = product GROUP BY 1 ORDER BY 1;
