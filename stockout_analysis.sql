-- ============================================================
-- Inventory Stock-Out Risk & Reorder Analysis
-- ============================================================
-- Author: Peter Tadiwanashe Kawudzu
-- Dataset: Retail Store Inventory dataset — 5 stores, 20 products,
--          daily observations, 2022-01-01 to 2024-01-01 (731 days
--          per store/product combination, no gaps).
--
-- Goal: Use real daily sales history to compute each product's
-- demand rate and demand variability per store, identify current
-- stock-out risk from the most recent inventory snapshot, and
-- produce the statistical inputs (mean demand, demand std. dev.)
-- needed to build a proper reorder-point + safety-stock model in
-- Excel.
-- ============================================================


-- ------------------------------------------------------------
-- 1. Demand statistics per Store x Product
-- ------------------------------------------------------------
-- Mean and standard deviation of daily Units Sold, computed
-- directly from the full 731-day history for each combination.
-- This is real demand variability, not an assumed buffer.
--
-- NOTE: Category is NOT a fixed attribute of Product_ID in this
-- dataset (it varies row-by-row for the same product, a known
-- quirk of the source data), so it must not be used as a GROUP BY
-- key or it would fragment a single product's demand history into
-- several fake sub-series. Instead, each product is labeled with
-- its single most frequently logged category.

DROP VIEW IF EXISTS product_category;
CREATE VIEW product_category AS
SELECT Store_ID, Product_ID, Category
FROM (
    SELECT
        Store_ID, Product_ID, Category,
        ROW_NUMBER() OVER (
            PARTITION BY Store_ID, Product_ID
            ORDER BY COUNT(*) DESC
        ) AS rn
    FROM inventory
    GROUP BY Store_ID, Product_ID, Category
)
WHERE rn = 1;

DROP VIEW IF EXISTS demand_stats;
CREATE VIEW demand_stats AS
SELECT
    inventory.Store_ID                          AS Store_ID,
    inventory.Product_ID                        AS Product_ID,
    pc.Category                                 AS Category,
    COUNT(*)                                    AS days_observed,
    AVG(inventory.Units_Sold)                   AS avg_daily_demand,
    -- sample standard deviation of Units_Sold
    SQRT(
        SUM((inventory.Units_Sold - sub.avg_sold) * (inventory.Units_Sold - sub.avg_sold))
        / (COUNT(*) - 1)
    )                                            AS sd_daily_demand,
    AVG(inventory.Price)                        AS avg_price,
    AVG(inventory.Demand_Forecast)              AS avg_demand_forecast
FROM inventory
JOIN (
    SELECT Store_ID, Product_ID, AVG(Units_Sold) AS avg_sold
    FROM inventory
    GROUP BY Store_ID, Product_ID
) sub
ON inventory.Store_ID = sub.Store_ID AND inventory.Product_ID = sub.Product_ID
JOIN product_category pc
ON inventory.Store_ID = pc.Store_ID AND inventory.Product_ID = pc.Product_ID
GROUP BY inventory.Store_ID, inventory.Product_ID, pc.Category;


-- ------------------------------------------------------------
-- 2. Latest snapshot: most recent inventory level per item
-- ------------------------------------------------------------
-- Window function to pull each Store x Product's most recent
-- recorded Inventory_Level, as of the last date in the dataset.

DROP VIEW IF EXISTS latest_snapshot;
CREATE VIEW latest_snapshot AS
SELECT Store_ID, Product_ID, Date, Inventory_Level, Units_Sold
FROM (
    SELECT
        Store_ID, Product_ID, Date, Inventory_Level, Units_Sold,
        ROW_NUMBER() OVER (
            PARTITION BY Store_ID, Product_ID
            ORDER BY Date DESC
        ) AS rn
    FROM inventory
)
WHERE rn = 1;


-- ------------------------------------------------------------
-- 3. Stock-out risk view: combine demand stats + latest stock
-- ------------------------------------------------------------
-- Days of stock remaining = current stock / average daily demand.
--
-- This retail dataset turns over inventory very fast: across all
-- 500 store/product combinations, days-of-stock-remaining ranges
-- from 0.3 to 4.1 days (median 1.9 days) because average daily
-- demand (~136 units/day) is large relative to typical on-hand
-- stock (~274 units). Thresholds are therefore set from this
-- dataset's own percentile distribution rather than a generic
-- fixed cutoff like "7 days":
--   Critical : bottom 25th percentile (< 1.1 days), or zero stock
--   At Risk  : 25th-75th percentile   (1.1-2.8 days)
--   Healthy  : above the 75th percentile (2.8+ days)

DROP VIEW IF EXISTS stockout_risk;
CREATE VIEW stockout_risk AS
SELECT
    d.Store_ID,
    d.Product_ID,
    d.Category,
    s.Inventory_Level                                   AS current_stock,
    d.avg_daily_demand,
    d.sd_daily_demand,
    ROUND(s.Inventory_Level / NULLIF(d.avg_daily_demand, 0), 1) AS days_of_stock_remaining,
    d.avg_price,
    CASE
        WHEN d.avg_daily_demand = 0 THEN 'No recent demand'
        WHEN s.Inventory_Level = 0 THEN 'Critical'
        WHEN s.Inventory_Level / d.avg_daily_demand < 1.1 THEN 'Critical'
        WHEN s.Inventory_Level / d.avg_daily_demand < 2.8 THEN 'At Risk'
        ELSE 'Healthy'
    END AS risk_status
FROM demand_stats d
JOIN latest_snapshot s
  ON d.Store_ID = s.Store_ID AND d.Product_ID = s.Product_ID;


-- ------------------------------------------------------------
-- 4. Top reorder priorities: at-risk items ranked by revenue exposure
-- ------------------------------------------------------------

SELECT
    Store_ID,
    Product_ID,
    Category,
    current_stock,
    days_of_stock_remaining,
    risk_status,
    ROUND(avg_price * avg_daily_demand, 2) AS daily_revenue_at_risk
FROM stockout_risk
WHERE risk_status IN ('Critical', 'At Risk')
ORDER BY daily_revenue_at_risk DESC
LIMIT 20;


-- ------------------------------------------------------------
-- 5. Category-level rollup
-- ------------------------------------------------------------

SELECT
    Category,
    COUNT(*)                                                   AS items_tracked,
    SUM(CASE WHEN risk_status = 'Critical' THEN 1 ELSE 0 END)  AS critical_count,
    SUM(CASE WHEN risk_status = 'At Risk'  THEN 1 ELSE 0 END)  AS at_risk_count,
    ROUND(AVG(days_of_stock_remaining), 1)                     AS avg_days_of_stock
FROM stockout_risk
GROUP BY Category
ORDER BY critical_count DESC;


-- ------------------------------------------------------------
-- 6. Store-level rollup
-- ------------------------------------------------------------

SELECT
    Store_ID,
    COUNT(*)                                                   AS items_tracked,
    SUM(CASE WHEN risk_status = 'Critical' THEN 1 ELSE 0 END)  AS critical_count,
    SUM(CASE WHEN risk_status = 'At Risk'  THEN 1 ELSE 0 END)  AS at_risk_count,
    ROUND(AVG(days_of_stock_remaining), 1)                     AS avg_days_of_stock
FROM stockout_risk
GROUP BY Store_ID
ORDER BY critical_count DESC;


-- ------------------------------------------------------------
-- 7. Forecast accuracy check (data quality note)
-- ------------------------------------------------------------
-- Compares the dataset's own Demand_Forecast column against
-- actual Units_Sold, and flags the negative-forecast data quality
-- issue identified during EDA (673 rows with Demand_Forecast < 0,
-- which is not physically meaningful and is excluded from any
-- forecast-accuracy calculations).

SELECT
    COUNT(*)                                                      AS total_rows,
    SUM(CASE WHEN Demand_Forecast < 0 THEN 1 ELSE 0 END)          AS negative_forecast_rows,
    ROUND(AVG(ABS(Demand_Forecast - Units_Sold)), 2)              AS mean_absolute_error_all,
    ROUND(AVG(CASE WHEN Demand_Forecast >= 0
                    THEN ABS(Demand_Forecast - Units_Sold) END),2) AS mean_absolute_error_excl_negative
FROM inventory;
