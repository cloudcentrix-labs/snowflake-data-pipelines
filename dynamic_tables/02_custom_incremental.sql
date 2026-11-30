-- 02_custom_incremental.sql
-- Custom incremental dynamic tables: you write the single MERGE or INSERT
-- that runs on each refresh, Snowflake keeps scheduling, retries and
-- transactions. Use it for logic a SELECT cannot express: stream-static
-- joins, running totals, audit trails.
--
-- Reference: https://docs.snowflake.com/en/user-guide/dynamic-tables/custom-incrementalization
--
-- Rules worth knowing before you copy this:
--   * An explicit column list is required, and REFRESH USING holds exactly
--     one DML statement.
--   * Read sources through CHANGES(). Refer to the table itself as SELF, never
--     by its own name, and never use CHANGES() on SELF.
--   * Base tables need change tracking (01_landing_setup.sql enables it).
--   * No dbt integration, no structured column types, no table UDFs.
--
-- Run as: SYSADMIN (or your transformation role).

USE ROLE sysadmin;

-- The linter parses REFRESH USING but does not recognise an alias on a
-- CHANGES clause, so it reports false unknown-reference and unused-join
-- warnings for these two statements. Those two rules are off until the end
-- of the file; every other rule still applies.
-- noqa: disable=RF01,ST11

-- 1. Stream-static join, append only: enrich each new click with the page it
--    hit. Only clicks that arrived since the last refresh are processed.
CREATE OR REPLACE DYNAMIC TABLE pipelines_db.silver.clicks_enriched (
    event_id VARCHAR,
    session_id VARCHAR,
    customer_id NUMBER(38, 0),
    page_title VARCHAR,
    site_section VARCHAR,
    event_type VARCHAR,
    event_ts TIMESTAMP_NTZ
)
    TARGET_LAG = '5 minutes'
    WAREHOUSE = wh_transform
    REFRESH USING (
        INSERT INTO SELF  -- noqa: CP02
        SELECT
            c.event_id,
            c.session_id,
            c.customer_id,
            p.page_title,
            p.site_section,
            c.event_type,
            c.event_ts
        FROM pipelines_db.raw.clickstream_events CHANGES (INFORMATION => APPEND_ONLY) AS c
        LEFT OUTER JOIN pipelines_db.raw.pages AS p
            ON c.page_id = p.page_id
    );

-- 2. Running totals: add each refresh's new clicks to a per-customer count
--    without re-scanning history.
CREATE OR REPLACE DYNAMIC TABLE pipelines_db.gold.customer_click_totals (
    customer_id NUMBER(38, 0),
    total_clicks NUMBER(38, 0),
    last_click_ts TIMESTAMP_NTZ
)
    TARGET_LAG = '15 minutes'
    WAREHOUSE = wh_transform
    REFRESH USING (
        MERGE INTO SELF AS tgt  -- noqa: CP02
        USING (
            SELECT
                customer_id,
                COUNT(*) AS new_clicks,
                MAX(event_ts) AS last_click_ts
            FROM pipelines_db.raw.clickstream_events CHANGES (INFORMATION => APPEND_ONLY)
            WHERE customer_id IS NOT NULL
            GROUP BY customer_id
        ) AS src
        ON tgt.customer_id = src.customer_id
        WHEN MATCHED THEN UPDATE SET
            tgt.total_clicks = tgt.total_clicks + src.new_clicks,
            tgt.last_click_ts = GREATEST(tgt.last_click_ts, src.last_click_ts)
        WHEN NOT MATCHED THEN INSERT (customer_id, total_clicks, last_click_ts)
            VALUES (src.customer_id, src.new_clicks, src.last_click_ts)
    );

-- Refresh by hand while testing instead of waiting for the lag target.
ALTER DYNAMIC TABLE pipelines_db.silver.clicks_enriched REFRESH;
ALTER DYNAMIC TABLE pipelines_db.gold.customer_click_totals REFRESH;
