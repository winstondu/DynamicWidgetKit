-- The kit version each revision is written for. Revisions published before
-- this migration carry it as the legacy libraryVersion in their metadata.
ALTER TABLE programs ADD COLUMN kit_version INTEGER NOT NULL DEFAULT 0;

UPDATE programs
SET kit_version = CAST(json_extract(metadata, '$.libraryVersion') AS INTEGER),
    metadata = json_set(json_remove(metadata, '$.libraryVersion', '$.languageVersion'),
                        '$.kitVersion', CAST(json_extract(metadata, '$.libraryVersion') AS INTEGER))
WHERE json_type(metadata, '$.libraryVersion') = 'integer';

CREATE INDEX programs_by_kit_version ON programs (kit_version, program_key, revision);
