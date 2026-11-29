-- The last bucketed usage snapshot counted for a same-day nonce, so an
-- updated report from the same day moves its buckets without counting a
-- second report. Null on diagnostics-only reports and rows written before
-- this migration; deleted with the nonce row after three days.
ALTER TABLE nonces ADD COLUMN snapshot TEXT;
