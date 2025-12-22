-- add the column version to the blocks table, default to 0
ALTER TABLE blocks
ADD COLUMN version INT8 DEFAULT 0;

-- rename the table, we will create a new one without the `DEFAULT` property
DROP INDEX block_hash_index;
ALTER TABLE blocks
RENAME TO blocks_old;

-- recreate the blocks table along with its index
-- schemas and index was gathered using the debug print store schemas command
CREATE TABLE blocks (
  version INT8 NOT NULL,
  level serial PRIMARY KEY,
  hash VARCHAR(32) NOT NULL,
  block BLOB NOT NULL
);
CREATE UNIQUE INDEX block_hash_index ON blocks (hash);

-- insert the content of the old table into the new one
INSERT INTO blocks (version, level, hash, block)
SELECT version, level, hash, block
FROM blocks_old;

-- drop the old table
DROP TABLE blocks_old;
