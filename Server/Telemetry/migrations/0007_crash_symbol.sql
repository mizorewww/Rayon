-- The function a crash or hang item's first app frame is in, which
-- `make telemetry-crashes` (scripts/crashes.ts) writes once it has the
-- build's dSYM; NULL until then. The dashboard groups items by it, so one
-- crash in one function counts together across builds.
ALTER TABLE crashes ADD COLUMN symbol TEXT;
