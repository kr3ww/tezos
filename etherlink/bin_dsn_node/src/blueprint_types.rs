// SPDX-FileCopyrightText: 2024 Nomadic Labs <contact@nomadic-labs.com>
//
// SPDX-License-Identifier: MIT

use serde_derive::{Deserialize, Serialize};

#[derive(Debug, PartialEq, Serialize, Deserialize)]
pub(crate) struct WithEventsEncoding {
    blueprint: Blueprint,
    delayed_transactions: Vec<DelayedTransaction>,
}

#[derive(Debug, PartialEq, Serialize, Deserialize)]
struct Blueprint {
    number: String,
    payload: Vec<String>,
    timestamp: String,
}

#[derive(Debug, PartialEq, Serialize, Deserialize)]
enum DelayedTransactionKind {
    Transaction,
    Deposit,
}

#[derive(Debug, PartialEq, Serialize, Deserialize)]
struct DelayedTransaction {
    kind: DelayedTransactionKind,
    hash: String,
    raw: String,
}
