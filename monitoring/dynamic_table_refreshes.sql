-- dynamic_table_refreshes.sql
-- Is the chain keeping up, and when did ADAPTIVE decide to rebuild?
-- Run as: a role with MONITOR (or OPERATE) on the dynamic tables.

-- Refresh mode each table resolved to, and the reason.
-- (The ->> pipe operator is newer than sqlfluff's dialect, hence the noqa.)
SHOW DYNAMIC TABLES IN DATABASE pipelines_db ->> SELECT "name", "refresh_mode", "refresh_mode_reason" FROM $1; -- noqa: PRS, LT05

-- Last day of refreshes: what each one did and how long it took.
SELECT
    name,
    state,
    refresh_action,
    reinit_reason,
    refresh_start_time,
    DATEDIFF(SECOND, refresh_start_time, refresh_end_time) AS duration_seconds
FROM TABLE(
    pipelines_db.information_schema.dynamic_table_refresh_history(
        name_prefix => 'PIPELINES_DB.'
    )
)
ORDER BY refresh_start_time DESC;

-- Reinitialisations only. Frequent rebuilds of one table point at an
-- upstream job doing INSERT OVERWRITE or bulk deletes.
SELECT
    name,
    reinit_reason,
    refresh_start_time,
    DATEDIFF(SECOND, refresh_start_time, refresh_end_time) AS duration_seconds
FROM TABLE(
    pipelines_db.information_schema.dynamic_table_refresh_history(
        name_prefix => 'PIPELINES_DB.',
        result_limit => 10000
    )
)
WHERE refresh_action = 'REINITIALIZE'
ORDER BY refresh_start_time DESC;

-- Failed or cancelled refreshes.
SELECT
    name,
    state,
    state_code,
    state_message,
    refresh_start_time
FROM TABLE(
    pipelines_db.information_schema.dynamic_table_refresh_history(
        name_prefix => 'PIPELINES_DB.',
        error_only => TRUE
    )
)
ORDER BY refresh_start_time DESC;
