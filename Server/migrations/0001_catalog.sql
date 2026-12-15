CREATE TABLE programs (
    program_key TEXT NOT NULL,
    revision INTEGER NOT NULL CHECK (revision > 0),
    sort_order INTEGER NOT NULL,
    digest TEXT NOT NULL CHECK (length(digest) = 64),
    metadata TEXT NOT NULL CHECK (json_valid(metadata)),
    PRIMARY KEY (program_key, revision),
    -- Seed upserts target this triple. Different bytes for an existing
    -- revision still violate the primary key and abort publication.
    UNIQUE (program_key, revision, digest)
);
