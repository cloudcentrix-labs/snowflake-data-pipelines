-- 01_orders_chain.sql
-- A silver and gold chain on dynamic tables with REFRESH_MODE = ADAPTIVE.
-- ADAPTIVE refreshes incrementally, and when an incremental refresh would
-- cost significantly more than a rebuild (an INSERT OVERWRITE upstream, a
-- bulk delete) it reinitialises once on the larger INITIALIZATION_WAREHOUSE,
-- then goes back to incremental refreshes on the everyday warehouse.
--
-- Run as: SYSADMIN (or your transformation role), after the ingestion scripts.
-- Needs: wh_transform for routine refreshes and wh_transform_xl for the
--        occasional reinitialisation. Both are created below if missing.
-- Note: ALTER DYNAMIC TABLE cannot change the refresh mode. To switch an
--       existing table, use CREATE OR REPLACE or CREATE OR ALTER.

USE ROLE sysadmin;

CREATE WAREHOUSE IF NOT EXISTS wh_transform
    WAREHOUSE_SIZE = SMALL
    AUTO_SUSPEND = 60
    AUTO_RESUME = TRUE
    INITIALLY_SUSPENDED = TRUE;

CREATE WAREHOUSE IF NOT EXISTS wh_transform_xl
    WAREHOUSE_SIZE = XLARGE
    AUTO_SUSPEND = 60
    AUTO_RESUME = TRUE
    INITIALLY_SUSPENDED = TRUE
    COMMENT = 'Only for dynamic table reinitialisations';

-- Silver: one row per order. Snowpipe and COPY are at-least-once, so keep
-- the most recently loaded copy of each order.
CREATE OR REPLACE DYNAMIC TABLE pipelines_db.silver.orders
    TARGET_LAG = DOWNSTREAM
    WAREHOUSE = wh_transform
    INITIALIZATION_WAREHOUSE = wh_transform_xl
    REFRESH_MODE = ADAPTIVE
AS
SELECT
    order_id,
    customer_id,
    UPPER(order_status) AS order_status,
    order_total,
    currency,
    ordered_at,
    loaded_at
FROM pipelines_db.raw.orders
WHERE order_id IS NOT NULL
QUALIFY ROW_NUMBER() OVER (PARTITION BY order_id ORDER BY loaded_at DESC) = 1;

-- Gold: daily revenue per currency, completed orders only. The lag target
-- here drives the whole chain, because silver is set to DOWNSTREAM.
CREATE OR REPLACE DYNAMIC TABLE pipelines_db.gold.daily_revenue
    TARGET_LAG = '1 hour'
    WAREHOUSE = wh_transform
    INITIALIZATION_WAREHOUSE = wh_transform_xl
    REFRESH_MODE = ADAPTIVE
AS
SELECT
    currency,
    TO_DATE(ordered_at) AS order_date,
    COUNT(*) AS completed_orders,
    SUM(order_total) AS revenue
FROM pipelines_db.silver.orders
WHERE order_status = 'COMPLETED'
GROUP BY currency, TO_DATE(ordered_at);

-- Confirm what each table resolved to, and why: see
-- monitoring/dynamic_table_refreshes.sql.
