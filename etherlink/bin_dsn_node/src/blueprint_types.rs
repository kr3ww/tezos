// SPDX-FileCopyrightText: 2024 Nomadic Labs <contact@nomadic-labs.com>
//
// SPDX-License-Identifier: MIT

use chrono::{DateTime, Utc};
use serde::de::Error;
use serde::{Deserialize, Deserializer};
use serde_derive::{Deserialize, Serialize};

#[derive(Debug, PartialEq, Serialize, Deserialize)]
pub(crate) struct WithEventsEncoding {
    blueprint: Blueprint,
    delayed_transactions: Vec<DelayedTransaction>,
}

mod rfc3339 {
    use chrono::{DateTime, NaiveDateTime, Utc};
    use serde::{self, Deserialize, Deserializer, Serializer};

    const FORMAT: &'static str = "%Y-%m-%dT%H:%M:%SZ";

    pub fn serialize<S>(date: &DateTime<Utc>, serializer: S) -> Result<S::Ok, S::Error>
    where
        S: Serializer,
    {
        let s = format!("{}", date.format(FORMAT));
        serializer.serialize_str(&s)
    }

    pub fn deserialize<'de, D>(deserializer: D) -> Result<DateTime<Utc>, D::Error>
    where
        D: Deserializer<'de>,
    {
        let s = String::deserialize(deserializer)?;
        let dt = NaiveDateTime::parse_from_str(&s, FORMAT).map_err(serde::de::Error::custom)?;
        Ok(DateTime::<Utc>::from_naive_utc_and_offset(dt, Utc))
    }
}

#[derive(Debug, PartialEq, Serialize, Deserialize)]
struct Blueprint {
    number: String,
    #[serde(with = "rfc3339")]
    timestamp: DateTime<Utc>,
    payload: Vec<ExternalPayload>,
}

#[derive(Debug, PartialEq, Clone, Serialize, Deserialize)]
#[serde(untagged)]
enum ExternalPayload {
    #[serde(with = "hex")]
    External(Vec<u8>),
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
