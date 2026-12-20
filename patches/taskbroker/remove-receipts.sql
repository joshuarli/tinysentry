BEGIN IMMEDIATE;
DROP TRIGGER IF EXISTS tinysentry_skip_replay;
DROP TRIGGER IF EXISTS tinysentry_record_retirement;
DROP TABLE IF EXISTS tinysentry_receipts;
COMMIT;
