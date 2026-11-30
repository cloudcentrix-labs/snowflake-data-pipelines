# Snowflake data pipelines

Three ways to load data into Snowflake, and a dynamic table chain that turns it into something useful, on a synthetic orders and clickstream schema.

## What this shows

- Choosing an ingestion pattern by freshness and arrival: a scheduled COPY for batch drops, Snowpipe with S3 events for continuous files, and where Snowpipe Streaming fits.
- A silver and gold chain of dynamic tables on `REFRESH_MODE = ADAPTIVE`, with a separate, larger `INITIALIZATION_WAREHOUSE` for the occasional rebuild.
- Deduplication downstream of at-least-once loading, using `QUALIFY ROW_NUMBER()`, which still refreshes incrementally.
- Custom incremental dynamic tables: an append-only stream-static join with `INSERT INTO SELF`, and running totals with `MERGE INTO SELF`.
- The monitoring queries that show what each refresh did, and when and why ADAPTIVE chose to reinitialise.

## Read the article

- [Loading data into Snowflake, choosing between Snowpipe, COPY and Snowpark](https://cloudcentrix.co.za/blog/snowpipe-loading-patterns)
- [Dynamic tables grew up, adaptive refresh and custom incremental logic](https://cloudcentrix.co.za/blog/snowflake-dynamic-tables-adaptive-refresh)

## Quick start

Run the scripts in this order. Each one switches to the role it needs with `USE ROLE`.

| Order | Script | Roles used |
| --- | --- | --- |
| 1 | `ingestion/01_landing_setup.sql` | ACCOUNTADMIN (storage integration), SYSADMIN |
| 2 | `ingestion/02_batch_copy.sql` | SYSADMIN |
| 3 | `ingestion/03_snowpipe_auto_ingest.sql` | SYSADMIN |
| 4 | `dynamic_tables/01_orders_chain.sql` | SYSADMIN |
| 5 | `dynamic_tables/02_custom_incremental.sql` | SYSADMIN |
| any time | `monitoring/dynamic_table_refreshes.sql` | a role with MONITOR on the dynamic tables |

Snowpipe Streaming has no SQL to run; see `ingestion/04_snowpipe_streaming.md`.

Placeholders to replace before running:

- `<aws_role_arn>` and `<bucket>` in `01_landing_setup.sql`. After creating the integration, `DESC INTEGRATION s3_landing_int` gives you the IAM user ARN and external ID to put in the AWS role's trust policy.
- `wh_load`, `wh_transform` and `wh_transform_xl`: your own warehouse names. `01_orders_chain.sql` creates the two transformation warehouses if they do not exist.
- The cron schedule and time zone on the COPY task.
- After creating the pipe, point an S3 event notification for the `clickstream/` prefix at the SQS queue shown in the `notification_channel` column of `SHOW PIPES`.

The schema expects Parquet files under `landing/orders/` and `landing/clickstream/` with column names matching the raw tables, because both loads use `MATCH_BY_COLUMN_NAME`.

## Repository layout

```
ingestion/        landing zone, batch COPY task, Snowpipe, Snowpipe Streaming notes
dynamic_tables/   ADAPTIVE silver and gold chain, custom incremental examples
monitoring/       refresh history, reinitialisations and failures
```

## What is tested

- CI runs `sqlfluff lint` (Snowflake dialect, sqlfluff 4.5.0) on every SQL file. That proves the SQL parses and follows a consistent style. It does not prove it runs.
- Where the linter's dialect lags behind Snowflake, the exceptions are marked in the file with a `noqa` comment and a reason: the `->>` pipe operator, and an alias on the `CHANGES` clause that the linter misreads.
- Syntax for the newer features (ADAPTIVE refresh, `INITIALIZATION_WAREHOUSE`, `REFRESH USING`, `CHANGES`) follows the Snowflake documentation linked in each file.
- None of these scripts have been run against a Snowflake account as part of this repository. Run them in a trial or sandbox account first, and adapt names, lags and warehouse sizes to yours.

## Further reading

- [COPY INTO table](https://docs.snowflake.com/en/sql-reference/sql/copy-into-table)
- [Snowpipe introduction](https://docs.snowflake.com/en/user-guide/data-load-snowpipe-intro)
- [Dynamic table refresh modes](https://docs.snowflake.com/en/user-guide/dynamic-tables/refresh-modes)
- [Custom incrementalization](https://docs.snowflake.com/en/user-guide/dynamic-tables/custom-incrementalization)
- [Supported queries for incremental refresh](https://docs.snowflake.com/en/user-guide/dynamic-tables/supported-queries)

Built by Cloudcentrix, cloud and data engineering in South Africa. https://cloudcentrix.co.za
