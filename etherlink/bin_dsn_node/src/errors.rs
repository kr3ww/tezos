// SPDX-FileCopyrightText: 2024 Nomadic Labs <contact@nomadic-labs.com>
//
// SPDX-License-Identifier: MIT

use thiserror::Error;

#[derive(Debug, Error)]
pub enum Error {
    #[error("Missing path and query component")]
    MissingPathQuery,

    #[error("Host component missing in URI")]
    UriHostMissing,

    #[error("Port component missing in URI")]
    UriPortMissing,

    #[error("Received SIGINT")]
    SigInt,

    #[error("Received SIGTERM")]
    SigTerm,
}
