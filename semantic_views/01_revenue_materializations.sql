-- 01_revenue_materializations.sql
-- Semantic view materializations (generally available 11 November 2026).
-- A materialization pre-aggregates chosen dimensions and metrics of a semantic view.
-- Queries against the semantic view are routed to the cheapest materialization that
-- covers them; Snowflake refreshes it in the background to stay within MAX_STALENESS.
--
-- Built on SNOWFLAKE_SAMPLE_DATA.TPCH_SF1, so it runs in any trial account.
-- Run as: SYSADMIN (OWNERSHIP of the semantic view, USAGE on the warehouse).
-- Reference: https://docs.snowflake.com/en/user-guide/views-semantic/materializations
--
-- Important: materializations help queries written against the semantic view
-- (SEMANTIC_VIEW(...) or plain SQL on the view). Cortex Analyst and Cortex Agents run
-- SQL against the underlying tables, so they do not use materializations.

USE ROLE sysadmin;

CREATE WAREHOUSE IF NOT EXISTS wh_transform
    WAREHOUSE_SIZE = SMALL
    AUTO_SUSPEND = 60
    AUTO_RESUME = TRUE
    INITIALLY_SUSPENDED = TRUE;

USE WAREHOUSE wh_transform;

CREATE DATABASE IF NOT EXISTS pipelines_db;
CREATE SCHEMA IF NOT EXISTS pipelines_db.semantic;
USE SCHEMA pipelines_db.semantic;

-- 1. The semantic view. MAX_STALENESS must be set before any materialization is
--    added (minimum 120 seconds). The materializations guide writes it as a string,
--    as here; the CREATE reference writes it as whole seconds (MAX_STALENESS = 3600).
--    Use CREATE OR ALTER to change the view later: CREATE OR REPLACE drops every
--    materialization.
-- lint: skip (CREATE SEMANTIC VIEW)
CREATE OR REPLACE SEMANTIC VIEW revenue_analysis
    TABLES (
        orders AS snowflake_sample_data.tpch_sf1.orders PRIMARY KEY (o_orderkey),
        customers AS snowflake_sample_data.tpch_sf1.customer PRIMARY KEY (c_custkey)
    )
    RELATIONSHIPS (
        orders_to_customers AS orders (o_custkey) REFERENCES customers
    )
    DIMENSIONS (
        customers.customer_name AS c_name,
        orders.order_date AS o_orderdate,
        orders.order_year AS YEAR(o_orderdate)
    )
    METRICS (
        orders.total_revenue AS SUM(o_totalprice),
        orders.avg_revenue AS AVG(o_totalprice),
        orders.order_count AS COUNT(o_orderkey)
    )
    MAX_STALENESS = '1 hour';

-- 2. Before adding anything, ask whether a proposed materialization would serve a
--    query. This runs nothing and creates nothing. Here it fails with
--    MISSING_DIMENSION, because the query also asks for order_year.
SELECT SYSTEM$CHECK_HYPOTHETICAL_SEMANTIC_VIEW_MATERIALIZATION_REWRITE(
    $$SELECT * FROM SEMANTIC_VIEW(
        revenue_analysis
        DIMENSIONS customers.customer_name, orders.order_year
        METRICS orders.total_revenue)$$,
    $$ALTER SEMANTIC VIEW revenue_analysis ADD MATERIALIZATION revenue_by_customer_only
        WAREHOUSE = wh_transform
        AS DIMENSIONS customers.customer_name
           METRICS orders.total_revenue$$
);

-- 3. A materialization by customer and year. total_revenue is a SUM, so this one can
--    also answer queries by customer alone (it is re-aggregated). avg_revenue is an
--    AVG and cannot be re-aggregated, so it is deliberately left out.
-- lint: skip (ADD MATERIALIZATION)
ALTER SEMANTIC VIEW revenue_analysis ADD MATERIALIZATION revenue_by_customer_year
    WAREHOUSE = wh_transform
    REFRESH_MODE = INCREMENTAL
    AS
        DIMENSIONS customers.customer_name, orders.order_year
        METRICS orders.total_revenue;

-- 4. History never changes, so mark it immutable: refreshes skip it, which cuts their
--    cost and time. Moving the boundary later (a larger immutable region) does not
--    force a full rebuild; shrinking or removing it does.
-- lint: skip (ADD MATERIALIZATION)
ALTER SEMANTIC VIEW revenue_analysis ADD MATERIALIZATION historical_revenue
    WAREHOUSE = wh_transform
    IMMUTABLE WHERE (order_date < '1998-01-01')
    AS
        DIMENSIONS orders.order_date
        METRICS orders.total_revenue;

-- 5. Would this query use the materialization? Expect canRewrite = true and
--    reason ELIGIBLE once the first refresh has run.
SELECT SYSTEM$CHECK_SEMANTIC_VIEW_MATERIALIZATION_REWRITE(
    $$SELECT * FROM SEMANTIC_VIEW(
        revenue_analysis
        DIMENSIONS customers.customer_name
        METRICS orders.total_revenue)$$,
    'revenue_analysis',
    'revenue_by_customer_year'
);

-- 6. Query the semantic view as usual; the planner picks the materialization.
SELECT * FROM SEMANTIC_VIEW( -- noqa: AM04
    revenue_analysis
    DIMENSIONS customers.customer_name
    METRICS orders.total_revenue
    WHERE orders.order_year = 1997
);

-- 7. Watch them: state, suspend_reason, stale_by and refresh_mode per materialization,
--    then what each refresh did (INITIALIZE, REINITIALIZE, REFRESH or NO_DATA).
--    A materialization is suspended automatically if refreshes cannot keep up with
--    MAX_STALENESS, a refresh fails, or a change to the view breaks it.
-- lint: skip (SHOW MATERIALIZATIONS)
SHOW MATERIALIZATIONS IN SEMANTIC VIEW revenue_analysis;

-- Every column the function returns, so SELECT * is intended here.
SELECT * -- noqa: AM04
FROM TABLE(
    information_schema.semantic_view_materialization_refresh_history(
        name => 'revenue_by_customer_year'
    )
);

-- 8. Operations, when needed:
-- ALTER SEMANTIC VIEW revenue_analysis REFRESH MATERIALIZATION revenue_by_customer_year;
-- ALTER SEMANTIC VIEW revenue_analysis SUSPEND MATERIALIZATION revenue_by_customer_year;
-- ALTER SEMANTIC VIEW revenue_analysis RESUME MATERIALIZATION revenue_by_customer_year;
-- ALTER SEMANTIC VIEW revenue_analysis DROP MATERIALIZATION historical_revenue;
--
-- Materializations are not used when a masking or row access policy is on a referenced
-- column, when they are older than MAX_STALENESS, or when a query's filter is less
-- restrictive than the materialization's own WHERE.
