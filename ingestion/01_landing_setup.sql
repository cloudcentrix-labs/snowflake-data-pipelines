-- 01_landing_setup.sql
-- The landing zone every pattern below shares: a database with raw, silver
-- and gold schemas, a storage integration and an external stage on S3, and
-- the raw tables files load into.
--
-- Run as: ACCOUNTADMIN for the storage integration (it needs the account-level
--         CREATE INTEGRATION privilege), then SYSADMIN for everything else.
-- Replace: <aws_role_arn>, <bucket> and the S3 prefix. After creating the
--          integration, run DESC INTEGRATION and add its IAM user and external
--          ID to the trust policy of the AWS role.

USE ROLE accountadmin;

CREATE STORAGE INTEGRATION IF NOT EXISTS s3_landing_int
    TYPE = EXTERNAL_STAGE
    STORAGE_PROVIDER = 'S3'
    ENABLED = TRUE
    STORAGE_AWS_ROLE_ARN = '<aws_role_arn>'
    STORAGE_ALLOWED_LOCATIONS = ('s3://<bucket>/landing/');

GRANT USAGE ON INTEGRATION s3_landing_int TO ROLE sysadmin;

-- Shows STORAGE_AWS_IAM_USER_ARN and STORAGE_AWS_EXTERNAL_ID for the trust policy.
DESC INTEGRATION s3_landing_int;

USE ROLE sysadmin;

CREATE DATABASE IF NOT EXISTS pipelines_db;
CREATE SCHEMA IF NOT EXISTS pipelines_db.raw;
CREATE SCHEMA IF NOT EXISTS pipelines_db.silver;
CREATE SCHEMA IF NOT EXISTS pipelines_db.gold;

CREATE FILE FORMAT IF NOT EXISTS pipelines_db.raw.ff_parquet
    TYPE = PARQUET;

CREATE STAGE IF NOT EXISTS pipelines_db.raw.landing
    URL = 's3://<bucket>/landing/'
    STORAGE_INTEGRATION = s3_landing_int
    FILE_FORMAT = pipelines_db.raw.ff_parquet;

-- Raw tables. Change tracking lets dynamic tables refresh incrementally.
CREATE TABLE IF NOT EXISTS pipelines_db.raw.orders (
    order_id NUMBER(38, 0),
    customer_id NUMBER(38, 0),
    order_status VARCHAR,
    order_total NUMBER(12, 2),
    currency VARCHAR(3),
    ordered_at TIMESTAMP_NTZ,
    loaded_at TIMESTAMP_LTZ DEFAULT CURRENT_TIMESTAMP()
)
CHANGE_TRACKING = TRUE;

CREATE TABLE IF NOT EXISTS pipelines_db.raw.clickstream_events (
    event_id VARCHAR,
    session_id VARCHAR,
    customer_id NUMBER(38, 0),
    page_id NUMBER(38, 0),
    event_type VARCHAR,
    event_ts TIMESTAMP_NTZ,
    loaded_at TIMESTAMP_LTZ DEFAULT CURRENT_TIMESTAMP()
)
CHANGE_TRACKING = TRUE;

-- A small, slowly changing dimension used to enrich clicks.
CREATE TABLE IF NOT EXISTS pipelines_db.raw.pages (
    page_id NUMBER(38, 0),
    page_title VARCHAR,
    site_section VARCHAR
)
CHANGE_TRACKING = TRUE;

-- Check the stage can see files before loading anything.
LIST @pipelines_db.raw.landing;
