-- 02_batch_copy.sql
-- Pattern 1, predictable batch drops: a scheduled COPY INTO on a task.
-- The cheapest and simplest option when hourly or daily freshness is enough.
-- Snowflake remembers which files it has loaded (for 64 days), so re-running
-- the COPY does not load the same file twice.
--
-- Run as: SYSADMIN (or your deployment role), after 01_landing_setup.sql.
-- Replace: the warehouse name and the schedule.

USE ROLE sysadmin;

-- Before scheduling anything, look at what is waiting and peek inside it.
-- (VALIDATION_MODE cannot be combined with MATCH_BY_COLUMN_NAME, so query
-- the staged files directly instead.)
LIST @pipelines_db.raw.landing/orders/;

-- A sample of rows, so order does not matter.
SELECT $1
FROM @pipelines_db.raw.landing/orders/ (FILE_FORMAT => 'pipelines_db.raw.ff_parquet')
LIMIT 10; -- noqa: AM09

CREATE OR REPLACE TASK pipelines_db.raw.load_orders_hourly
    WAREHOUSE = wh_load
    SCHEDULE = 'USING CRON 5 * * * * Africa/Johannesburg'
    COMMENT = 'Load new order files from S3 five minutes past every hour'
AS
    COPY INTO pipelines_db.raw.orders
    FROM @pipelines_db.raw.landing/orders/
    FILE_FORMAT = (FORMAT_NAME = 'pipelines_db.raw.ff_parquet')
    MATCH_BY_COLUMN_NAME = CASE_INSENSITIVE
    ON_ERROR = ABORT_STATEMENT;

ALTER TASK pipelines_db.raw.load_orders_hourly RESUME;

-- What loaded, and what failed, in the last day.
SELECT
    file_name,
    status,
    row_count,
    first_error_message,
    last_load_time
FROM TABLE(
    pipelines_db.information_schema.copy_history(
        table_name => 'PIPELINES_DB.RAW.ORDERS',
        start_time => DATEADD(HOUR, -24, CURRENT_TIMESTAMP())
    )
)
ORDER BY last_load_time DESC;
