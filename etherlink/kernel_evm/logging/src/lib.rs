// SPDX-FileCopyrightText: 2023 Nomadic Labs <contact@nomadic-labs.com>
//
// SPDX-License-Identifier: MIT

#[doc(hidden)]
pub use tezos_smart_rollup_debug::debug_msg;

#[derive(PartialEq)]
pub enum Level {
    Info,
    Error,
    Fatal,
    Debug,
    Debug2,
    Benchmarking,
}

impl std::fmt::Display for Level {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        match &self {
            Level::Info => write!(f, "Info"),
            Level::Error => write!(f, "Error"),
            Level::Fatal => write!(f, "Fatal"),
            Level::Debug => write!(f, "Debug"),
            Level::Debug2 => write!(f, "Debug"),
            Level::Benchmarking => write!(f, "Benchmarking"),
        }
    }
}

impl Level {
    // some log level are behind feature flags
    pub fn is_activated(&self) -> bool {
        match &self {
            Level::Info => true,
            Level::Error => true,
            Level::Fatal => true,
            Level::Debug => cfg!(feature = "debug"),
            Level::Debug2 => cfg!(feature = "debug2"),
            Level::Benchmarking => cfg!(feature = "benchmark"),
        }
    }
}

#[cfg(feature = "alloc")]
#[macro_export]
macro_rules! log {
    ($host: expr, $level: expr, $($args: expr),*) => {
        {
            if ($level.is_activated()){
                $crate::debug_msg!($host, "[{}] {}\n", $level, { &alloc::format!($($args), *) });
            }
        }
    };
}
