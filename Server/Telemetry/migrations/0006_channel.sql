-- The channel a report came through (App Store, TestFlight, direct, nightly)
-- becomes a dimension of every aggregate and crash item, so the dashboard can
-- leave builds that are not releases out of every figure instead of only
-- counting them. Before this, the channel was a metric of its own. Rows
-- written before this take the channel every report of their day, app
-- version and OS version came through, and 'unknown' where those differ.
ALTER TABLE crashes ADD COLUMN channel TEXT NOT NULL DEFAULT 'unknown';
UPDATE crashes SET channel = COALESCE(
    (SELECT MIN(a.bucket) FROM aggregates a
     WHERE a.metric = 'channel' AND a.day = crashes.day AND a.app_version = crashes.app_version AND a.os_version = crashes.os_version
     HAVING COUNT(DISTINCT a.bucket) = 1),
    'unknown');

CREATE TABLE aggregates_by_channel (
    day TEXT NOT NULL,
    channel TEXT NOT NULL,
    app_version TEXT NOT NULL,
    os_version TEXT NOT NULL,
    metric TEXT NOT NULL,
    bucket TEXT NOT NULL,
    count INTEGER NOT NULL,
    PRIMARY KEY (day, channel, app_version, os_version, metric, bucket)
) WITHOUT ROWID;
INSERT INTO aggregates_by_channel
    SELECT a.day, COALESCE(c.channel, 'unknown'), a.app_version, a.os_version, a.metric, a.bucket, a.count
    FROM aggregates a
    LEFT JOIN (SELECT day, app_version, os_version, MIN(bucket) AS channel FROM aggregates WHERE metric = 'channel'
               GROUP BY 1, 2, 3 HAVING COUNT(DISTINCT bucket) = 1) c
        ON c.day = a.day AND c.app_version = a.app_version AND c.os_version = a.os_version
    WHERE a.metric <> 'channel';
DROP TABLE aggregates;
ALTER TABLE aggregates_by_channel RENAME TO aggregates;
CREATE INDEX aggregates_by_metric ON aggregates (metric, day);

-- A same-day snapshot written before this has no channel to move its rows
-- under; those nonces count once, as a diagnostics nonce does.
UPDATE nonces SET snapshot = NULL;
