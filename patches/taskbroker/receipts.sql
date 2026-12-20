BEGIN IMMEDIATE;

CREATE TABLE IF NOT EXISTS tinysentry_receipts (
    sequence INTEGER PRIMARY KEY,
    id TEXT NOT NULL,
    partition INTEGER NOT NULL,
    offset INTEGER NOT NULL,
    taskname TEXT NOT NULL,
    replays INTEGER NOT NULL DEFAULT 0,
    UNIQUE (id, partition, offset, taskname)
) STRICT;

SELECT id, taskname, partition, offset, status FROM inflight_taskactivations LIMIT 0;
SELECT sequence, id, taskname, partition, offset, replays FROM tinysentry_receipts LIMIT 0;

DROP TRIGGER IF EXISTS tinysentry_record_retirement;
DROP TRIGGER IF EXISTS tinysentry_skip_replay;

CREATE TRIGGER tinysentry_record_retirement
AFTER DELETE ON inflight_taskactivations
WHEN OLD.status NOT IN ('Unspecified', 'Pending', 'Claimed', 'Failure', 'Retry', 'Delay')
BEGIN
    SELECT CASE WHEN OLD.status NOT IN ('Processing', 'Complete')
        THEN RAISE(ABORT, 'unexpected Taskbroker retirement status') END;
    INSERT INTO tinysentry_receipts(id, partition, offset, taskname)
    VALUES (OLD.id, OLD.partition, OLD.offset, OLD.taskname);
    DELETE FROM tinysentry_receipts WHERE sequence <= last_insert_rowid() - 65536;
END;

CREATE TRIGGER tinysentry_skip_replay
BEFORE INSERT ON inflight_taskactivations
BEGIN
    UPDATE tinysentry_receipts SET replays = replays + 1
    WHERE id = NEW.id AND partition = NEW.partition AND offset = NEW.offset
        AND taskname = NEW.taskname;
    SELECT CASE WHEN changes() > 0 THEN RAISE(IGNORE) END;
END;

COMMIT;
