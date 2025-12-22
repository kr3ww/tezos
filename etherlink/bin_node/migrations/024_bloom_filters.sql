-- add colums to store the bloom filters efficiently
ALTER TABLE blocks
ADD COLUMN bloom_1 INT64 DEFAULT 0;
ALTER TABLE blocks
ADD COLUMN bloom_2 INT64 DEFAULT 0;
ALTER TABLE blocks
ADD COLUMN bloom_3 INT64 DEFAULT 0;
ALTER TABLE blocks
ADD COLUMN bloom_4 INT64 DEFAULT 0;
ALTER TABLE blocks
ADD COLUMN bloom_5 INT64 DEFAULT 0;
ALTER TABLE blocks
ADD COLUMN bloom_6 INT64 DEFAULT 0;
ALTER TABLE blocks
ADD COLUMN bloom_7 INT64 DEFAULT 0;
ALTER TABLE blocks
ADD COLUMN bloom_8 INT64 DEFAULT 0;
ALTER TABLE blocks
ADD COLUMN bloom_9 INT64 DEFAULT 0;
ALTER TABLE blocks
ADD COLUMN bloom_10 INT64 DEFAULT 0;
ALTER TABLE blocks
ADD COLUMN bloom_11 INT64 DEFAULT 0;
ALTER TABLE blocks
ADD COLUMN bloom_12 INT64 DEFAULT 0;
ALTER TABLE blocks
ADD COLUMN bloom_13 INT64 DEFAULT 0;
ALTER TABLE blocks
ADD COLUMN bloom_14 INT64 DEFAULT 0;
ALTER TABLE blocks
ADD COLUMN bloom_15 INT64 DEFAULT 0;
ALTER TABLE blocks
ADD COLUMN bloom_16 INT64 DEFAULT 0;
ALTER TABLE blocks
ADD COLUMN bloom_17 INT64 DEFAULT 0;
ALTER TABLE blocks
ADD COLUMN bloom_18 INT64 DEFAULT 0;
ALTER TABLE blocks
ADD COLUMN bloom_19 INT64 DEFAULT 0;
ALTER TABLE blocks
ADD COLUMN bloom_20 INT64 DEFAULT 0;
ALTER TABLE blocks
ADD COLUMN bloom_21 INT64 DEFAULT 0;
ALTER TABLE blocks
ADD COLUMN bloom_22 INT64 DEFAULT 0;
ALTER TABLE blocks
ADD COLUMN bloom_23 INT64 DEFAULT 0;
ALTER TABLE blocks
ADD COLUMN bloom_24 INT64 DEFAULT 0;
ALTER TABLE blocks
ADD COLUMN bloom_25 INT64 DEFAULT 0;
ALTER TABLE blocks
ADD COLUMN bloom_26 INT64 DEFAULT 0;
ALTER TABLE blocks
ADD COLUMN bloom_27 INT64 DEFAULT 0;
ALTER TABLE blocks
ADD COLUMN bloom_28 INT64 DEFAULT 0;
ALTER TABLE blocks
ADD COLUMN bloom_29 INT64 DEFAULT 0;
ALTER TABLE blocks
ADD COLUMN bloom_30 INT64 DEFAULT 0;
ALTER TABLE blocks
ADD COLUMN bloom_31 INT64 DEFAULT 0;
ALTER TABLE blocks
ADD COLUMN bloom_32 INT64 DEFAULT 0;

-- we drop the DEFAULT 0 property by creating a new table now that the previous
-- content was updated
DROP INDEX block_hash_index;
ALTER TABLE blocks
RENAME TO blocks_old;

CREATE TABLE blocks (
  version INT8 NOT NULL,
  level serial PRIMARY KEY,
  hash VARCHAR(32) NOT NULL,
  block BLOB NOT NULL,
  bloom_1 INT64 NOT NULL,
  bloom_2 INT64 NOT NULL,
  bloom_3 INT64 NOT NULL,
  bloom_4 INT64 NOT NULL,
  bloom_5 INT64 NOT NULL,
  bloom_6 INT64 NOT NULL,
  bloom_7 INT64 NOT NULL,
  bloom_8 INT64 NOT NULL,
  bloom_9 INT64 NOT NULL,
  bloom_10 INT64 NOT NULL,
  bloom_11 INT64 NOT NULL,
  bloom_12 INT64 NOT NULL,
  bloom_13 INT64 NOT NULL,
  bloom_14 INT64 NOT NULL,
  bloom_15 INT64 NOT NULL,
  bloom_16 INT64 NOT NULL,
  bloom_17 INT64 NOT NULL,
  bloom_18 INT64 NOT NULL,
  bloom_19 INT64 NOT NULL,
  bloom_20 INT64 NOT NULL,
  bloom_21 INT64 NOT NULL,
  bloom_22 INT64 NOT NULL,
  bloom_23 INT64 NOT NULL,
  bloom_24 INT64 NOT NULL,
  bloom_25 INT64 NOT NULL,
  bloom_26 INT64 NOT NULL,
  bloom_27 INT64 NOT NULL,
  bloom_28 INT64 NOT NULL,
  bloom_29 INT64 NOT NULL,
  bloom_30 INT64 NOT NULL,
  bloom_31 INT64 NOT NULL,
  bloom_32 INT64 NOT NULL
);
CREATE UNIQUE INDEX block_hash_index ON blocks (hash);

-- insert the content of the old table into the new one
INSERT INTO blocks (version, level, hash, block, bloom_1, bloom_2, bloom_3, bloom_4, bloom_5, bloom_6, bloom_7, bloom_8, bloom_9, bloom_10, bloom_11, bloom_12, bloom_13, bloom_14, bloom_15, bloom_16, bloom_17, bloom_18, bloom_19, bloom_20, bloom_21, bloom_22, bloom_23, bloom_24, bloom_25, bloom_26, bloom_27, bloom_28, bloom_29, bloom_30, bloom_31, bloom_32)
SELECT version, level, hash, block, bloom_1, bloom_2, bloom_3, bloom_4, bloom_5, bloom_6, bloom_7, bloom_8, bloom_9, bloom_10, bloom_11, bloom_12, bloom_13, bloom_14, bloom_15, bloom_16, bloom_17, bloom_18, bloom_19, bloom_20, bloom_21, bloom_22, bloom_23, bloom_24, bloom_25, bloom_26, bloom_27, bloom_28, bloom_29, bloom_30, bloom_31, bloom_32
FROM blocks_old;

-- drop the old table
DROP TABLE blocks_old;
