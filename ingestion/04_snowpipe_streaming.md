# Pattern 3: Snowpipe Streaming

When the requirement is seconds rather than minutes, Snowpipe Streaming writes rows straight into Snowflake tables from the Kafka connector or the Snowpipe Streaming SDK, with no files staged at all.

It is the right tool for operational dashboards and event streams. It is the wrong tool for data that is queried once a day: most "real-time" requests turn out to mean "before the 8am meeting", and a scheduled COPY or Snowpipe is far cheaper for that.

There is no SQL to run here. Streaming is configured in the client:

- **Kafka:** the Snowflake Connector for Kafka with the Snowpipe Streaming ingestion method.
- **Your own producer:** the Snowpipe Streaming SDK (Java, Python and Node.js). Since September 2026, Elastic Channels give each pipe one server-scaled ingestion path, so concurrent producers do not manage channel names or offset tokens. Delivery is at-least-once; use Named Channels where you need ordered, exactly-once ingestion.

Once rows are in `raw.clickstream_events`, everything in `dynamic_tables/` works the same as it does for file-based loading.

## Further reading

- [Snowpipe Streaming overview](https://docs.snowflake.com/en/user-guide/data-load-snowpipe-streaming-overview)
- [Release note: Elastic Channels for Snowpipe Streaming](https://docs.snowflake.com/en/release-notes/2026/other/2026-09-15-snowpipe-streaming-elastic-channels-ga)
