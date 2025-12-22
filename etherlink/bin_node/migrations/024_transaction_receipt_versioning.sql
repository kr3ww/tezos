-- add the column version to the blocks table, default to 0
ALTER TABLE transactions
ADD COLUMN version INT8 DEFAULT 0;
