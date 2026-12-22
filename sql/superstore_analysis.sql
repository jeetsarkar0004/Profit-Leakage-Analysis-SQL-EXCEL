/* ============================================================================
   PROJECT   : Superstore Profit Leakage Analysis
   FILE      : sql/superstore_analysis.sql
   AUTHOR    : Jeet Sarkar
   DATASET   : Sample - Superstore (9,994 order lines, Jan 2014 - Dec 2017)
   DATABASE  : MySQL 8.0+ syntax (tested end to end on MariaDB 10.11)

   BUSINESS PROBLEM
   Superstore generates healthy revenue, but a large share of its transactions
   lose money. Where is profit leaking, and what should leadership change to
   grow profit, not just sales?

   TABLE OF CONTENTS
   1. Setup and load            (raw table: store)
   2. Sanity checks
   3. Data quality audit
   4. Cleaning                  (clean table: clean_store)
   5. Exploratory data analysis
   6. Profit leakage deep-dive  (subqueries, CTEs)
   7. Trends and rankings       (window functions)
   8. Customer analysis         (views, joins, RFM, temporary table)
   9. Performance: indexes

   HOW TO RUN (from the repository root)
   mysql --local-infile=1 -u <user> -p < sql/superstore_analysis.sql

   WARNING: re-running drops and rebuilds the views and tables created here.
   ========================================================================== */


/* ============================================================================
   1. SETUP AND LOAD
   Goal: get the raw CSV into MySQL without changing it. The raw table (store)
   is never modified; all cleaning happens in a separate table (clean_store).
   ========================================================================== */

CREATE DATABASE IF NOT EXISTS superstore;
USE superstore;

-- Drop in dependency order (views first) so the script can be re-run safely
DROP VIEW  IF EXISTS vw_customer_rfm;
DROP VIEW  IF EXISTS vw_sales;
DROP VIEW  IF EXISTS dim_product;
DROP VIEW  IF EXISTS dim_customer;
DROP TABLE IF EXISTS clean_store;
DROP TABLE IF EXISTS store;

-- Dates are loaded as text on purpose: the file uses M/D/YYYY, which MySQL
-- cannot load straight into a DATE column. They are converted in Section 4.
-- postal_code is text because it is an identifier, not a number.
-- DECIMAL (not FLOAT) is used for money to avoid rounding drift.
CREATE TABLE store (
    row_id INT,
    order_id VARCHAR(20),
    order_date VARCHAR(12),
    ship_date VARCHAR(12),
    ship_mode VARCHAR(20),
    customer_id VARCHAR(15),
    customer_name VARCHAR(50),
    segment VARCHAR(20),
    country VARCHAR(30),
    city VARCHAR(50),
    state VARCHAR(30),
    postal_code VARCHAR(10),
    region VARCHAR(15),
    product_id VARCHAR(20),
    category VARCHAR(20),
    sub_category VARCHAR(20),
    product_name VARCHAR(200),
    sales DECIMAL(12,4),
    quantity INT,
    discount DECIMAL(4,2),
    profit DECIMAL(12,4)
);

-- The source file is latin-1 (Windows-1252), not UTF-8, with CRLF line endings.
-- The path is relative to the folder the mysql client is started from (the
-- repository root). In MySQL Workbench, replace it with the absolute path and
-- use forward slashes, even on Windows.
-- SET GLOBAL needs admin rights; skip it if local_infile is already enabled.
SET GLOBAL local_infile = 1;
LOAD DATA LOCAL INFILE "data/raw/Sample_-_Superstore.csv"
INTO TABLE store
CHARACTER SET latin1
FIELDS TERMINATED BY ',' OPTIONALLY ENCLOSED BY '"'
LINES TERMINATED BY '\r\n'
IGNORE 1 ROWS;


/* ============================================================================
   2. SANITY CHECKS
   Goal: confirm the load worked and understand the grain of the table.
   Grain: one row = one product line on one order (a line item), not one order.
   ========================================================================== */

-- 2.1 Row count must match the CSV (expected: 9,994)
SELECT COUNT(*) AS total_rows FROM store;

-- 2.2 Inspect the first rows to catch shifted columns or garbled characters
SELECT * FROM store LIMIT 5;

-- 2.3 Lines vs orders vs customers vs products
-- (9,994 lines belong to far fewer orders, so COUNT(*) is NOT the order count)
SELECT COUNT(*) AS line_items,
       COUNT(DISTINCT order_id) AS orders,
       COUNT(DISTINCT customer_id) AS customers,
       COUNT(DISTINCT product_id) AS products
FROM store;


/* ============================================================================
   3. DATA QUALITY AUDIT (read-only checks on the raw table)
   Goal: prove the data is trustworthy before analysing it, and list every
   issue that Section 4 has to fix.
   ========================================================================== */

-- 3.1 NULL check on every column (SUM of a boolean counts the TRUE rows)
SELECT COUNT(*) AS total_rows,
       SUM(row_id IS NULL) AS row_id_nulls,
       SUM(order_id IS NULL) AS order_id_nulls,
       SUM(order_date IS NULL) AS order_date_nulls,
       SUM(ship_date IS NULL) AS ship_date_nulls,
       SUM(ship_mode IS NULL) AS ship_mode_nulls,
       SUM(customer_id IS NULL) AS customer_id_nulls,
       SUM(customer_name IS NULL) AS customer_name_nulls,
       SUM(segment IS NULL) AS segment_nulls,
       SUM(country IS NULL) AS country_nulls,
       SUM(city IS NULL) AS city_nulls,
       SUM(state IS NULL) AS state_nulls,
       SUM(postal_code IS NULL) AS postal_code_nulls,
       SUM(region IS NULL) AS region_nulls,
       SUM(product_id IS NULL) AS product_id_nulls,
       SUM(category IS NULL) AS category_nulls,
       SUM(sub_category IS NULL) AS sub_category_nulls,
       SUM(product_name IS NULL) AS product_name_nulls,
       SUM(sales IS NULL) AS sales_nulls,
       SUM(quantity IS NULL) AS quantity_nulls,
       SUM(discount IS NULL) AS discount_nulls,
       SUM(profit IS NULL) AS profit_nulls
FROM store;

-- 3.2 Blank strings: empty text that is not NULL. Only text columns can be
--     blank, so the numeric columns are not checked here.
SELECT COUNT(*) AS rows_with_blank_text
FROM store
WHERE TRIM(order_id) = '' OR TRIM(order_date)  = '' OR TRIM(ship_date) = ''
   OR TRIM(ship_mode) = '' OR TRIM(customer_id) = '' OR TRIM(customer_name) = ''
   OR TRIM(segment) = '' OR TRIM(country) = '' OR TRIM(city) = ''
   OR TRIM(state) = '' OR TRIM(postal_code) = '' OR TRIM(region) = ''
   OR TRIM(product_id) = '' OR TRIM(category) = '' OR TRIM(sub_category) = ''
   OR TRIM(product_name) = '';

-- 3.3 Leading/trailing spaces (a hidden cause of "duplicate" categories).
--     Lengths are compared because some collations ignore trailing spaces in
--     a plain <> comparison. Result: 16 product names have a trailing space;
--     Section 4 trims them.
SELECT COUNT(*) AS rows_with_extra_spaces
FROM store
WHERE CHAR_LENGTH(order_id) <> CHAR_LENGTH(TRIM(order_id))
   OR CHAR_LENGTH(customer_id) <> CHAR_LENGTH(TRIM(customer_id))
   OR CHAR_LENGTH(customer_name) <> CHAR_LENGTH(TRIM(customer_name))
   OR CHAR_LENGTH(ship_mode) <> CHAR_LENGTH(TRIM(ship_mode))
   OR CHAR_LENGTH(segment) <> CHAR_LENGTH(TRIM(segment))
   OR CHAR_LENGTH(country) <> CHAR_LENGTH(TRIM(country))
   OR CHAR_LENGTH(city) <> CHAR_LENGTH(TRIM(city))
   OR CHAR_LENGTH(state) <> CHAR_LENGTH(TRIM(state))
   OR CHAR_LENGTH(region) <> CHAR_LENGTH(TRIM(region))
   OR CHAR_LENGTH(product_id) <> CHAR_LENGTH(TRIM(product_id))
   OR CHAR_LENGTH(category) <> CHAR_LENGTH(TRIM(category))
   OR CHAR_LENGTH(sub_category) <> CHAR_LENGTH(TRIM(sub_category))
   OR CHAR_LENGTH(product_name) <> CHAR_LENGTH(TRIM(product_name));

-- 3.4 Inconsistent labels: each list should show only the expected values
SELECT 'ship_mode' AS column_name, ship_mode AS value, COUNT(*) AS line_items
FROM store GROUP BY ship_mode
UNION ALL
SELECT 'segment', segment, COUNT(*) FROM store GROUP BY segment
UNION ALL
SELECT 'region', region, COUNT(*) FROM store GROUP BY region
UNION ALL
SELECT 'category', category, COUNT(*) FROM store GROUP BY category
UNION ALL
SELECT 'country', country, COUNT(*) FROM store GROUP BY country;

-- 3.5 Duplicates
-- a) Duplicate keys: row_id must be unique (expected: no rows)
SELECT row_id, COUNT(*) AS cnt
FROM store
GROUP BY row_id
HAVING COUNT(*) > 1;

-- b) Exact duplicates: every column identical EXCEPT row_id.
--    row_id is just a counter, so two lines that match on everything else are
--    the same sale entered twice. Result: 1 group (row_id 3406 and 3407).
SELECT order_id, product_id, COUNT(*) AS copies
FROM store
GROUP BY order_id, order_date, ship_date, ship_mode, customer_id, customer_name,
         segment, country, city, state, postal_code, region, product_id, category,
         sub_category, product_name, sales, quantity, discount, profit
HAVING COUNT(*) > 1;

-- c) Same order + same product but NOT an exact match. Eight pairs exist; seven
--    differ in quantity, sales and profit (a product re-added to an order at a
--    different quantity), so they are legitimate separate lines and are kept.
--    The eighth pair (US-2014-150119 / FUR-CH-10002965) is the exact duplicate
--    from (b). The window function lists the pairs without hard-coding them.
SELECT order_id, product_id, row_id, quantity, sales, profit,
       COUNT(*) OVER (PARTITION BY order_id, product_id) AS lines_for_this_product
FROM store
WHERE (order_id, product_id) IN (
        SELECT order_id, product_id
        FROM store
        GROUP BY order_id, product_id
        HAVING COUNT(*) > 1)
ORDER BY order_id, row_id;

-- 3.6 Date logic: a shipment cannot leave before the order (expected: 0)
SELECT SUM(STR_TO_DATE(ship_date, '%m/%d/%Y') < STR_TO_DATE(order_date, '%m/%d/%Y'))
           AS ship_before_order,
       MIN(STR_TO_DATE(order_date, '%m/%d/%Y')) AS first_order,
       MAX(STR_TO_DATE(order_date, '%m/%d/%Y')) AS last_order
FROM store;

-- 3.7 Numeric ranges: look for impossible values (negative or zero sales,
--     quantity below 1, discount outside 0-100%)
SELECT MIN(sales) AS min_sales, MAX(sales) AS max_sales,
       MIN(quantity) AS min_quantity, MAX(quantity) AS max_quantity,
       MIN(discount) AS min_discount, MAX(discount) AS max_discount,
       MIN(profit) AS min_profit, MAX(profit) AS max_profit
FROM store;

-- 3.8 Postal codes: the CSV lost the leading zero on New England / New Jersey
--     codes (e.g. 08701 became 8701). 438 rows are affected.
SELECT COUNT(*) AS short_postal_codes
FROM store
WHERE CHAR_LENGTH(postal_code) < 5;

SELECT state, COUNT(*) AS short_postal_codes
FROM store
WHERE CHAR_LENGTH(postal_code) < 5
GROUP BY state
ORDER BY short_postal_codes DESC;

-- 3.9 ID / name conflicts: the same product_id sold under more than one name.
--     Joining on product_id later would duplicate rows if this is not handled
--     (see dim_product in Section 8).
SELECT product_id, COUNT(DISTINCT product_name) AS names_for_id
FROM store
GROUP BY product_id
HAVING COUNT(DISTINCT product_name) > 1
ORDER BY names_for_id DESC, product_id;

-- 3.10 Outliers: lines more than 3 standard deviations from the mean.
--      They are FLAGGED, not deleted: the large values are real big-ticket
--      orders (e.g. machines, copiers), and removing them would hide exactly
--      the profit and loss we are trying to explain.
WITH scored AS (
    SELECT row_id, order_id, product_name, sales, profit,
           (sales  - AVG(sales)  OVER ()) / STDDEV_POP(sales)  OVER () AS sales_z,
           (profit - AVG(profit) OVER ()) / STDDEV_POP(profit) OVER () AS profit_z
    FROM store
)
SELECT SUM(ABS(sales_z)  > 3) AS sales_outliers,
       SUM(ABS(profit_z) > 3) AS profit_outliers
FROM scored;

-- The 10 largest sales lines and the 10 biggest losses, for manual review
(SELECT 'top sales' AS flag, row_id, order_id, product_name, sales, profit
 FROM store ORDER BY sales DESC LIMIT 10)
UNION ALL
(SELECT 'biggest loss', row_id, order_id, product_name, sales, profit
 FROM store ORDER BY profit ASC LIMIT 10);


/* ============================================================================
   4. CLEANING: build clean_store
   Goal: a typed, de-duplicated, standardised table that every later query uses.
   Fixes applied:
     - text dates -> DATE
     - exact duplicate removed (ROW_NUMBER keeps the lowest row_id)
     - postal codes left-padded to 5 digits
     - text trimmed
     - country dropped (always 'United States')
     - derived columns added: ship_days, profit_margin, is_loss
   ========================================================================== */

CREATE TABLE clean_store (
    row_id        INT NOT NULL,
    order_id      VARCHAR(20) NOT NULL,
    order_date    DATE NOT NULL,
    ship_date     DATE NOT NULL,
    ship_mode     VARCHAR(20) NOT NULL,
    customer_id   VARCHAR(15) NOT NULL,
    customer_name VARCHAR(50) NOT NULL,
    segment       VARCHAR(20) NOT NULL,
    postal_code   CHAR(5) NOT NULL,
    city          VARCHAR(50) NOT NULL,
    state         VARCHAR(30) NOT NULL,
    region        VARCHAR(15) NOT NULL,
    product_id    VARCHAR(20) NOT NULL,
    category      VARCHAR(20) NOT NULL,
    sub_category  VARCHAR(20) NOT NULL,
    product_name  VARCHAR(200) NOT NULL,
    sales         DECIMAL(12,4) NOT NULL,
    quantity      INT NOT NULL,
    discount      DECIMAL(4,2) NOT NULL,
    profit        DECIMAL(12,4) NOT NULL,
    ship_days     INT NOT NULL,   -- days between order and shipment
    profit_margin DECIMAL(8,4),   -- profit / sales (NULL if sales = 0)
    is_loss       TINYINT NOT NULL,   -- 1 when the line lost money
    PRIMARY KEY (row_id)
);

INSERT INTO clean_store
SELECT row_id,
       order_id,
       STR_TO_DATE(order_date, '%m/%d/%Y'),
       STR_TO_DATE(ship_date,  '%m/%d/%Y'),
       TRIM(ship_mode),
       customer_id,
       TRIM(customer_name),
       segment,
       LPAD(postal_code, 5, '0'),
       city, state, region,
       product_id, category, sub_category,
       TRIM(product_name),
       sales, quantity, discount, profit,
       DATEDIFF(STR_TO_DATE(ship_date, '%m/%d/%Y'), STR_TO_DATE(order_date, '%m/%d/%Y')),
       ROUND(profit / NULLIF(sales, 0), 4),
       (profit < 0)
FROM (
    -- rn = 1 keeps the first copy of each exact duplicate and drops the rest
    SELECT s.*,
           ROW_NUMBER() OVER (
               PARTITION BY order_id, order_date, ship_date, ship_mode, customer_id,
                            customer_name, segment, country, city, state, postal_code,
                            region, product_id, category, sub_category, product_name,
                            sales, quantity, discount, profit
               ORDER BY row_id) AS rn
    FROM store s
) AS d
WHERE d.rn = 1;

-- 4.1 Reconciliation checks. Expected: clean = raw - 1 duplicate; no short
--     postal codes; no NULL dates; no negative shipping days.
SELECT (SELECT COUNT(*) FROM store) AS raw_rows,
       (SELECT COUNT(*) FROM clean_store) AS clean_rows,
       (SELECT COUNT(*) FROM store) - (SELECT COUNT(*) FROM clean_store) AS rows_removed,
       (SELECT COUNT(*) FROM clean_store WHERE CHAR_LENGTH(postal_code) < 5) AS short_postal_codes_left,
       (SELECT COUNT(*) FROM clean_store WHERE ship_days < 0) AS negative_ship_days;

-- 4.2 Headline totals before and after cleaning (the only difference should
--     be the removed duplicate line)
SELECT 'raw'   AS tbl, COUNT(*) AS line_items, ROUND(SUM(sales), 2) AS sales, ROUND(SUM(profit), 2) AS profit FROM store
UNION ALL
SELECT 'clean', COUNT(*), ROUND(SUM(sales), 2), ROUND(SUM(profit), 2) FROM clean_store;


/* ============================================================================
   5. EXPLORATORY DATA ANALYSIS (EDA)
   Goal: learn the shape of the business before hunting for causes.
   ========================================================================== */

-- 5.1 Headline KPIs
-- Order count uses COUNT(DISTINCT order_id) because one order has many lines.
SELECT ROUND(SUM(sales), 0) AS revenue,
       ROUND(SUM(profit), 0) AS profit,
       ROUND(100 * SUM(profit) / SUM(sales), 1) AS margin_pct,
       COUNT(DISTINCT order_id) AS orders,
       ROUND(SUM(sales) / COUNT(DISTINCT order_id), 0) AS avg_order_value,
       SUM(is_loss) AS loss_making_lines,
       ROUND(100 * SUM(is_loss) / COUNT(*), 1) AS loss_line_pct
FROM clean_store;

-- 5.2 Category and sub-category performance, worst profit first
SELECT category, sub_category,
       ROUND(SUM(sales), 0) AS sales,
       ROUND(SUM(profit), 0) AS profit,
       ROUND(100 * SUM(profit) / SUM(sales), 1) AS margin_pct
FROM clean_store
GROUP BY category, sub_category
ORDER BY profit;

-- 5.3 Region, segment and state performance (one query per dimension so each
--     answer is easy to read)
SELECT region,
       ROUND(SUM(sales), 0) AS sales,
       ROUND(SUM(profit), 0) AS profit,
       ROUND(100 * SUM(profit) / SUM(sales), 1) AS margin_pct
FROM clean_store
GROUP BY region
ORDER BY profit DESC;

SELECT segment,
       ROUND(SUM(sales), 0) AS sales,
       ROUND(SUM(profit), 0) AS profit,
       ROUND(100 * SUM(profit) / SUM(sales), 1) AS margin_pct
FROM clean_store
GROUP BY segment
ORDER BY profit DESC;

SELECT region, state,
       ROUND(SUM(sales), 0) AS sales,
       ROUND(SUM(profit), 0) AS profit,
       ROUND(100 * SUM(profit) / SUM(sales), 1) AS margin_pct
FROM clean_store
GROUP BY region, state
ORDER BY profit;

-- 5.4 Five worst states by profit
SELECT state,
       ROUND(SUM(sales), 0) AS sales,
       ROUND(SUM(profit), 0) AS profit
FROM clean_store
GROUP BY state
ORDER BY SUM(profit)
LIMIT 5;

-- 5.5 Discount bands. CASE turns a continuous discount into readable groups;
--     the leading digit keeps the bands in order when sorted.
SELECT CASE WHEN discount = 0   THEN '0 None'
            WHEN discount <= 0.2 THEN '1 Low (up to 20%)'
            WHEN discount <= 0.4 THEN '2 Medium (21-40%)'
            ELSE                      '3 High (over 40%)' END AS discount_band,
       COUNT(*) AS line_items,
       ROUND(SUM(sales), 0) AS sales,
       ROUND(SUM(profit), 0) AS profit,
       ROUND(100 * SUM(profit) / SUM(sales), 1) AS margin_pct
FROM clean_store
GROUP BY discount_band
ORDER BY discount_band;

-- 5.6 Yearly trend
SELECT EXTRACT(YEAR FROM order_date) AS order_year,
       ROUND(SUM(sales), 0) AS sales,
       ROUND(SUM(profit), 0) AS profit,
       ROUND(100 * SUM(profit) / SUM(sales), 1)  AS margin_pct
FROM clean_store
GROUP BY order_year
ORDER BY order_year;

-- 5.7 Seasonality: sales by calendar month, all years combined
SELECT EXTRACT(MONTH FROM order_date) AS order_month,
       ROUND(SUM(sales), 0) AS sales,
       ROUND(SUM(profit), 0) AS profit
FROM clean_store
GROUP BY order_month
ORDER BY order_month;

-- 5.8 Shipping performance by ship mode
SELECT ship_mode,
       COUNT(*) AS line_items,
       ROUND(AVG(ship_days), 1) AS avg_days,
       MIN(ship_days) AS min_days,
       MAX(ship_days) AS max_days
FROM clean_store
GROUP BY ship_mode
ORDER BY avg_days;


/* ============================================================================
   6. PROFIT LEAKAGE DEEP-DIVE (subqueries and CTEs)
   Goal: pinpoint exactly where money is lost.
   ========================================================================== */

-- 6.1 Subquery: sub-categories whose margin is below the company average.
--     The scalar subquery in HAVING computes the benchmark once.
SELECT sub_category,
       ROUND(100 * SUM(profit) / SUM(sales), 1) AS margin_pct
FROM clean_store
GROUP BY sub_category
HAVING SUM(profit) / SUM(sales) < (SELECT SUM(profit) / SUM(sales) FROM clean_store)
ORDER BY margin_pct;

-- 6.2 CTE: order-level view. Profit is rolled up to the ORDER first, so the
--     answer is "what share of orders lose money", not "what share of lines".
WITH order_level AS (
    SELECT order_id,
           SUM(sales) AS order_sales,
           SUM(profit) AS order_profit,
           MAX(discount) AS max_discount
    FROM clean_store
    GROUP BY order_id
)
SELECT SUM(CASE WHEN order_profit < 0 THEN 1 ELSE 0 END) AS loss_orders,
       COUNT(*) AS total_orders,
       ROUND(100 * SUM(CASE WHEN order_profit < 0 THEN 1 ELSE 0 END) / COUNT(*), 1) AS pct_loss_orders
FROM order_level;

-- 6.3 Chained CTEs: state x sub-category loss hotspots (15 biggest losses)
WITH state_sub AS (
    SELECT state, sub_category,
           SUM(sales) AS sales,
           SUM(profit) AS profit
    FROM clean_store
    GROUP BY state, sub_category
),
losers AS (
    SELECT * FROM state_sub WHERE profit < 0
)
SELECT state, sub_category, ROUND(sales, 0) AS sales, ROUND(profit, 0) AS profit
FROM losers
ORDER BY profit
LIMIT 15;

-- 6.4 How much of all losses comes from discounts of 30% or more?
--     Only loss-making lines are used, so both totals are negative and the
--     share is "high-discount losses / all losses".
WITH loss_summary AS (
    SELECT SUM(CASE WHEN discount >= 0.30 THEN profit ELSE 0 END) AS high_discount_loss,
           SUM(profit)                                            AS total_loss
    FROM clean_store
    WHERE profit < 0
)
SELECT ROUND(high_discount_loss, 2) AS high_discount_loss,
       ROUND(total_loss, 2) AS total_loss,
       ROUND(100 * high_discount_loss / total_loss, 1) AS loss_share_pct
FROM loss_summary;


/* ============================================================================
   7. TRENDS AND RANKINGS (window functions)
   Goal: rank items, compare periods, and measure each item's share of total.
   ========================================================================== */

-- 7.1 Top 3 products by profit inside each category.
--     DENSE_RANK + PARTITION BY restarts the ranking for every category.
WITH product_profit AS (
    SELECT category, product_name, SUM(profit) AS profit
    FROM clean_store
    GROUP BY category, product_name
)
SELECT category, product_name, ROUND(profit, 0) AS profit, rnk
FROM (
    SELECT *, DENSE_RANK() OVER (PARTITION BY category ORDER BY profit DESC) AS rnk
    FROM product_profit
) ranked
WHERE rnk <= 3
ORDER BY category, rnk;

-- 7.2 Year-over-year growth with LAG (previous year) and LEAD (next year)
WITH yearly AS (
    SELECT EXTRACT(YEAR FROM order_date) AS yr, SUM(sales) AS sales
    FROM clean_store
    GROUP BY yr
)
SELECT yr,
       ROUND(sales, 0) AS current_sales,
       ROUND(LAG(sales)  OVER (ORDER BY yr), 0) AS previous_sales,
       ROUND(LEAD(sales) OVER (ORDER BY yr), 0) AS next_sales,
       ROUND(100 * (sales - LAG(sales) OVER (ORDER BY yr))
                 / LAG(sales) OVER (ORDER BY yr), 1) AS yoy_pct
FROM yearly;

-- 7.3 Running total and 3-month moving average of sales
--     The frame ROWS BETWEEN 2 PRECEDING AND CURRENT ROW = this month + 2 before.
WITH monthly AS (
    SELECT DATE_FORMAT(order_date, '%Y-%m-01') AS month_start,
           SUM(sales) AS sales
    FROM clean_store
    GROUP BY month_start
)
SELECT month_start,
       ROUND(sales, 0) AS sales,
       ROUND(SUM(sales) OVER (ORDER BY month_start), 0) AS running_total,
       ROUND(AVG(sales) OVER (ORDER BY month_start ROWS BETWEEN 2 PRECEDING AND CURRENT ROW), 0) AS avg_3m
FROM monthly;

-- 7.4 Share of total sales by region. SUM(SUM(sales)) OVER () divides each
--     region's total by the grand total without a second query.
SELECT region,
       ROUND(SUM(sales), 0) AS sales,
       ROUND(100 * SUM(sales) / SUM(SUM(sales)) OVER (), 2) AS pct_of_sales
FROM clean_store
GROUP BY region
ORDER BY sales DESC;

-- 7.5 Profit quartiles of states. Quartile 1 = most profitable 25%.
WITH state_profit AS (
    SELECT state, SUM(sales) AS sales, SUM(profit) AS profit
    FROM clean_store
    GROUP BY state
)
SELECT state,
       ROUND(sales, 0) AS sales,
       ROUND(profit, 0) AS profit,
       NTILE(4) OVER (ORDER BY profit DESC) AS profit_quartile
FROM state_profit
ORDER BY profit DESC;

-- 7.6 Five biggest month-over-month sales drops
WITH monthly AS (
    SELECT DATE_FORMAT(order_date, '%Y-%m-01') AS month_start, SUM(sales) AS sales
    FROM clean_store
    GROUP BY month_start
),
changes AS (
    SELECT month_start, sales,
           LAG(sales) OVER (ORDER BY month_start) AS prev_sales
    FROM monthly
)
SELECT month_start,
       ROUND(prev_sales, 0) AS previous_month_sales,
       ROUND(sales, 0) AS sales,
       ROUND(sales - prev_sales, 0) AS change_amount,
       ROUND(100 * (sales - prev_sales) / prev_sales, 1) AS change_pct
FROM changes
WHERE prev_sales IS NOT NULL
ORDER BY sales - prev_sales
LIMIT 5;


/* ============================================================================
   8. CUSTOMER ANALYSIS (views, joins, RFM, temporary table)
   Goal: find the most and least valuable customers, using joins on a
   small star schema (one fact view + two dimension views).
   ========================================================================== */

-- 8.1 Dimension and fact views
CREATE VIEW dim_customer AS
SELECT DISTINCT customer_id, customer_name, segment
FROM clean_store;

-- 32 product IDs appear under two names. dim_product returns exactly ONE row
-- per product_id (the most frequent name; ties: alphabetical), so that joins
-- never duplicate sales lines.
CREATE VIEW dim_product AS
SELECT product_id, product_name, category, sub_category
FROM (
    SELECT product_id, product_name, category, sub_category,
           ROW_NUMBER() OVER (PARTITION BY product_id
                              ORDER BY COUNT(*) DESC, product_name) AS rn
    FROM clean_store
    GROUP BY product_id, product_name, category, sub_category
) t
WHERE rn = 1;

CREATE VIEW vw_sales AS
SELECT row_id, order_id, order_date, state, region, customer_id,
       product_id, sales, profit, discount, quantity
FROM clean_store;

-- 8.2 Join check. A dimension key must be unique, otherwise a join multiplies
--     fact rows. Both queries must return 0 / equal numbers.
SELECT (SELECT COUNT(*) FROM dim_product) - (SELECT COUNT(DISTINCT product_id) FROM dim_product) AS duplicate_product_keys,
       (SELECT COUNT(*) FROM dim_customer) - (SELECT COUNT(DISTINCT customer_id) FROM dim_customer) AS duplicate_customer_keys;

SELECT COUNT(*) AS joined_rows,
       ROUND(SUM(s.sales), 2) AS joined_sales,
       ROUND(SUM(s.profit), 2) AS joined_profit
FROM vw_sales s
JOIN dim_customer c ON c.customer_id = s.customer_id
JOIN dim_product  p ON p.product_id  = s.product_id;
-- Must equal the clean_store totals from check 4.2 (9,993 rows).

-- 8.3 Profit by segment and category through the joins
SELECT c.segment, p.category,
       ROUND(SUM(s.sales), 0) AS sales,
       ROUND(SUM(s.profit), 0) AS profit
FROM vw_sales s
JOIN dim_customer c ON c.customer_id = s.customer_id
JOIN dim_product  p ON p.product_id  = s.product_id
GROUP BY c.segment, p.category
ORDER BY profit DESC;

-- 8.4 RFM segmentation (CTE + window functions + CASE), saved as a view so it
--     is written once and reused.
--     Recency   = days since the customer's last order (lower is better)
--     Frequency = number of distinct orders
--     Monetary  = total sales
--     Each is scored 1 (worst) to 4 (best). PERCENT_RANK gives tied customers
--     the SAME score; NTILE would split ties between scores arbitrarily
--     (many customers share the same order count).
CREATE VIEW vw_customer_rfm AS
WITH rfm_base AS (
    SELECT customer_id,
           DATEDIFF((SELECT MAX(order_date) FROM clean_store), MAX(order_date)) AS recency,
           COUNT(DISTINCT order_id) AS frequency,
           ROUND(SUM(sales), 2) AS monetary,
           ROUND(SUM(profit), 2) AS profit
    FROM clean_store
    GROUP BY customer_id
),
scored AS (
    SELECT *,
           LEAST(4, 1 + FLOOR(4 * PERCENT_RANK() OVER (ORDER BY recency DESC))) AS r,  -- old = low
           LEAST(4, 1 + FLOOR(4 * PERCENT_RANK() OVER (ORDER BY frequency))) AS f,
           LEAST(4, 1 + FLOOR(4 * PERCENT_RANK() OVER (ORDER BY monetary))) AS m
    FROM rfm_base
)
SELECT *,
       CASE WHEN r >= 3 AND f >= 3 AND m >= 3 THEN 'Champions'
            WHEN r >= 3 AND f >= 2 THEN 'Loyal'
            WHEN r <= 2 AND m >= 3 THEN 'At Risk (Big Spenders)'
            WHEN r = 1 THEN 'Lost'
            ELSE 'Others' END AS rfm_segment
FROM scored;

-- 8.5 Temporary table: store the RFM result once for this session and reuse it
--     without recomputing. (A view is a saved query; a temp table holds data
--     until you disconnect. MySQL cannot reference the same temp table twice
--     in one query.)
DROP TEMPORARY TABLE IF EXISTS temp_customer_rfm;
CREATE TEMPORARY TABLE temp_customer_rfm AS
SELECT * FROM vw_customer_rfm;

-- 8.6 What is each RFM segment worth?
SELECT rfm_segment,
       COUNT(*) AS customers,
       ROUND(SUM(monetary), 0) AS sales,
       ROUND(SUM(profit), 0) AS profit,
       ROUND(100 * SUM(profit) / SUM(monetary), 1) AS margin_pct,
       ROUND(AVG(frequency), 1) AS avg_orders,
       ROUND(AVG(recency), 0) AS avg_days_since_last_order
FROM temp_customer_rfm
GROUP BY rfm_segment
ORDER BY profit DESC;

-- 8.7 High-sales customers (top quartile of spend, m = 4) who still lost money
--     in total. These are "big but unprofitable" accounts, usually caused by
--     heavy discounting.
SELECT r.customer_id,
       MAX(c.customer_name) AS customer_name,
       r.frequency AS total_orders,
       r.monetary AS total_sales,
       r.profit AS total_profit,
       ROUND(AVG(c.discount) * 100, 1) AS avg_discount_pct,
       r.rfm_segment
FROM temp_customer_rfm r
JOIN clean_store c ON c.customer_id = r.customer_id
WHERE r.m = 4 AND r.profit < 0
GROUP BY r.customer_id, r.frequency, r.monetary, r.profit, r.rfm_segment
ORDER BY r.monetary DESC;

-- 8.8 Repeat vs one-time customers. "Multi-year" = bought in at least
--     two different calendar years.
WITH customer_history AS (
    SELECT customer_id,
           COUNT(DISTINCT order_id) AS orders,
           COUNT(DISTINCT YEAR(order_date)) AS active_years,
           SUM(sales) AS sales,
           SUM(profit) AS profit
    FROM clean_store
    GROUP BY customer_id
)
SELECT CASE WHEN orders = 1 THEN '1 One-time'
            WHEN active_years >= 2 THEN '3 Multi-year repeat'
            ELSE                        '2 Same-year repeat' END AS customer_type,
       COUNT(*) AS customers,
       ROUND(SUM(sales), 0) AS sales,
       ROUND(SUM(profit), 0) AS profit,
       ROUND(100 * SUM(profit) / SUM(sales), 1) AS margin_pct,
       ROUND(AVG(sales), 0) AS avg_sales_per_customer
FROM customer_history
GROUP BY customer_type
ORDER BY customer_type;


/* ============================================================================
   9. PERFORMANCE: INDEXES
   Goal: speed up the columns used most often in joins, filters and GROUP BY.
   The dataset is small; the same indexes matter more as tables grow.
   ========================================================================== */

CREATE INDEX idx_clean_order_date ON clean_store (order_date);
CREATE INDEX idx_clean_customer ON clean_store (customer_id);
CREATE INDEX idx_clean_product ON clean_store (product_id);
CREATE INDEX idx_clean_order ON clean_store (order_id);
CREATE INDEX idx_clean_geo ON clean_store (region, state);

-- Confirm the optimiser uses an index for a join-style lookup
EXPLAIN SELECT SUM(sales) FROM clean_store WHERE customer_id = 'CG-12520';

/* ============================== END OF SCRIPT ============================== */
