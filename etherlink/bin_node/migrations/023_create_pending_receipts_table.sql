-- Migration to create pending_receipts table for instant confirmations
CREATE TABLE pending_receipts (
    hash TEXT PRIMARY KEY NOT NULL,
    receipt BLOB NOT NULL
);
