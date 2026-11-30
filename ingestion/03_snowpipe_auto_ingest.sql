-- 03_snowpipe_auto_ingest.sql
-- Pattern 2, files arriving continuously: Snowpipe with S3 event
-- notifications. Files load within a minute or two of landing, on
-- serverless compute, with no warehouse to keep warm.
--
-- Two things to plan for:
--   * Snowpipe has a small per-file overhead. Aim for files of 100 to 250 MB
--     where you can influence the producer.
--   * Delivery is at-least-once. Deduplicate downstream on a natural key
--     (dynamic_tables/01_orders_chain.sql does this with QUALIFY).
--
-- Run as: SYSADMIN (or your deployment role), after 01_landing_setup.sql.

USE ROLE sysadmin;

CREATE PIPE IF NOT EXISTS pipelines_db.raw.clickstream_pipe
    AUTO_INGEST = TRUE
    COMMENT = 'Load clickstream files as soon as they land in S3'
AS
    COPY INTO pipelines_db.raw.clickstream_events
    FROM @pipelines_db.raw.landing/clickstream/
    FILE_FORMAT = (FORMAT_NAME = 'pipelines_db.raw.ff_parquet')
    MATCH_BY_COLUMN_NAME = CASE_INSENSITIVE;

-- The notification_channel column holds the SQS queue ARN. Point an S3 event
-- notification for the clickstream/ prefix (object created) at that queue.
SHOW PIPES LIKE 'CLICKSTREAM_PIPE' IN SCHEMA pipelines_db.raw;

-- Files that landed before the notification was set up are not picked up
-- automatically. Queue files staged in the last 7 days, once. REFRESH is for
-- one-off catch-up like this, not for regular use.
ALTER PIPE pipelines_db.raw.clickstream_pipe REFRESH;

-- Is the pipe running, and how far behind is it?
SELECT SYSTEM$PIPE_STATUS('pipelines_db.raw.clickstream_pipe');
