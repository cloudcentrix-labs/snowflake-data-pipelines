-- 05_error_tables.sql
-- Error tables for COPY INTO and Snowpipe (generally available 19 November 2026).
-- With ERROR_LOGGING on, a load keeps going past bad rows and records each one in
-- ERROR_TABLE(<table>), with the error and the original record. COPY and Snowpipe
-- also enforce CHECK constraints, so data rules can live on the table itself.
--
-- This script is self-contained: an internal stage and a six-row sample file, so it
-- runs in a trial account without S3. The sample has two good rows, one row that
-- breaks the CHECK but can be corrected (lower-case status), one that cannot be
-- converted (order_id 'abc') and one that breaks the CHECK for good (status LOST).
--
-- Run as: SYSADMIN for the objects, ACCOUNTADMIN where marked.
-- Run the PUT from SnowSQL or the Snowflake CLI (worksheets cannot upload files),
-- from the root of this repository.
-- Reference: https://docs.snowflake.com/en/user-guide/data-load-error-tables

USE ROLE sysadmin;

CREATE DATABASE IF NOT EXISTS pipelines_db;
CREATE SCHEMA IF NOT EXISTS pipelines_db.raw;
USE SCHEMA pipelines_db.raw;

-- 1. A table that records rejected rows and enforces a rule on order_status.
--    A CHECK passes when its condition is NULL, so pair it with NOT NULL where needed.
-- lint: skip (ERROR_LOGGING table property is newer than sqlfluff's Snowflake dialect)
CREATE OR REPLACE TABLE orders_checked (
    order_id NUMBER,
    order_status STRING CONSTRAINT orders_checked_status_check
    CHECK (order_status IN ('NEW', 'SHIPPED', 'CANCELED'))
)
ERROR_LOGGING = TRUE;

-- 2. Stage the sample file.
CREATE STAGE IF NOT EXISTS orders_errors_demo
    FILE_FORMAT = (TYPE = CSV);

PUT 'file://sample_data/orders_with_errors.csv' @orders_errors_demo AUTO_COMPRESS = FALSE;

-- 3. Load. ON_ERROR = CONTINUE records every rejected row. SKIP_FILE (the Snowpipe
--    default) records one error per file, and ABORT_STATEMENT (the COPY default)
--    records nothing.
COPY INTO orders_checked
FROM @orders_errors_demo
FILE_FORMAT = (TYPE = CSV)
ON_ERROR = CONTINUE;

-- Expected: orders 1, 2 and 5 load; the other three rows land in the error table.
SELECT
    order_id,
    order_status
FROM orders_checked
ORDER BY order_id;

-- 4. What was rejected, and why.
SELECT
    error_metadata:details:file_name::STRING AS file_name,
    error_metadata:details:row_number::NUMBER AS record_number,
    error_metadata:error_message::STRING AS error_message,
    COALESCE(error_data:"$1"::STRING, TO_JSON(error_data)) AS source_record
FROM ERROR_TABLE(orders_checked)
WHERE error_metadata:service IN ('copy', 'snowpipe')
ORDER BY timestamp DESC;

-- Errors per file and error code: the first query to run when a load looks short.
SELECT
    error_metadata:service::STRING AS load_service,
    error_metadata:details:stage_location::STRING AS stage_location,
    error_metadata:details:file_name::STRING AS file_name,
    error_code,
    ANY_VALUE(error_metadata:error_message::STRING) AS example_error_message,
    COUNT(*) AS error_count
FROM ERROR_TABLE(orders_checked)
WHERE error_metadata:service IN ('copy', 'snowpipe')
GROUP BY ALL
ORDER BY error_count DESC;

-- Only the rows that broke a CHECK constraint.
SELECT
    timestamp,
    error_metadata:details:file_name::STRING AS file_name,
    error_metadata:error_message::STRING AS error_message,
    COALESCE(error_data:"$1"::STRING, TO_JSON(error_data)) AS source_record
FROM ERROR_TABLE(orders_checked)
WHERE
    error_metadata:service IN ('copy', 'snowpipe')
    AND error_code = 100320
    AND error_metadata:error_message::STRING ILIKE '%CHECK constraint%'
ORDER BY timestamp DESC;

-- 5. Let a monitoring role read the errors without owning the table.
CREATE ROLE IF NOT EXISTS load_monitor;
GRANT SELECT ON TABLE orders_checked TO ROLE load_monitor;
-- lint: skip (SELECT ERROR TABLE privilege is newer than sqlfluff's Snowflake dialect)
GRANT SELECT ERROR TABLE ON TABLE orders_checked TO ROLE load_monitor;

-- 6. Alert when a load rejects rows. Needs an email notification integration
--    (here my_email_int) and a warehouse for the alert; replace the address.
CREATE OR REPLACE ALERT orders_checked_load_errors_alert
    WAREHOUSE = wh_load
    SCHEDULE = '60 MINUTE'
    IF (EXISTS (
        SELECT 1
        FROM ERROR_TABLE(orders_checked)
        WHERE error_metadata:service IN ('copy', 'snowpipe')
    ))
    THEN
        CALL SYSTEM$SEND_EMAIL(
            'my_email_int',
            'data-team@example.com',
            'The orders_checked table has rejected rows',
            'Query ERROR_TABLE(orders_checked) to see the rows that loads rejected.'
        );

ALTER ALERT orders_checked_load_errors_alert RESUME;

-- 7. Correct and reload what can be fixed. Here, a lower-case status is upper-cased;
--    rows that still fail the rule or have no usable order_id are left alone.
INSERT INTO orders_checked (order_id, order_status)
SELECT
    TRY_TO_NUMBER(SPLIT_PART(rejected.record, ',', 1)) AS order_id,
    UPPER(SPLIT_PART(rejected.record, ',', 2)) AS order_status
FROM (
    SELECT error_data:"$1"::STRING AS record
    FROM ERROR_TABLE(orders_checked)
    WHERE
        error_metadata:details:file_format_type = 'CSV'
        AND error_metadata:details:on_error = 'CONTINUE'
) AS rejected
WHERE
    ARRAY_SIZE(SPLIT(rejected.record, ',')) = 2
    AND SPLIT_PART(rejected.record, ',', 2) NOT IN ('NEW', 'SHIPPED', 'CANCELED')
    AND UPPER(SPLIT_PART(rejected.record, ',', 2)) IN ('NEW', 'SHIPPED', 'CANCELED')
    AND TRY_TO_NUMBER(SPLIT_PART(rejected.record, ',', 1)) IS NOT NULL;

-- Expected: order 3 is now loaded as SHIPPED.
SELECT
    order_id,
    order_status
FROM orders_checked
ORDER BY order_id;

-- 8. Error tables are never purged automatically, and storage is billed. Keep a copy
--    of what you need for the audit trail, then clear the error table.
CREATE TABLE IF NOT EXISTS orders_checked_errors_archive AS
SELECT
    CURRENT_TIMESTAMP() AS archived_at,
    timestamp,
    query_id,
    error_code,
    error_metadata,
    error_data
FROM ERROR_TABLE(orders_checked);

-- lint: skip (TRUNCATE ERROR_TABLE is newer than sqlfluff's Snowflake dialect)
TRUNCATE ERROR_TABLE(orders_checked);

-- 9. Existing Snowpipe pipes: find the ones that do not set ON_ERROR, because the
--    SKIP_FILE default records only one error per file.
SHOW PIPES IN ACCOUNT;

SELECT
    "database_name",
    "schema_name",
    "name"
FROM TABLE(RESULT_SCAN(LAST_QUERY_ID()))
WHERE
    "kind" = 'STAGE'
    AND "definition" <> ''
    AND "definition" NOT ILIKE '%ON_ERROR%';

-- Governance notes (from the Snowflake documentation):
-- * Error tables hold the original records, personal data included. Masking
--   policies set through tags do not apply to readers of the error table, so grant
--   SELECT ERROR TABLE as carefully as SELECT on the raw data.
-- * Replicating the database copies the source records in the error table to every
--   replica account.
-- * CREATE OR REPLACE TABLE drops the error table unless the statement sets
--   ERROR_LOGGING = TRUE again, and a clone starts with an empty error table.
-- * A CHECK constraint cannot be added to a table that a pipe loads; drop the pipe,
--   add the constraint with ENABLE NOVALIDATE, and recreate the pipe.
