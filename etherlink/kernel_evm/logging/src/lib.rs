// SPDX-FileCopyrightText: 2023 Nomadic Labs <contact@nomadic-labs.com>
//
// SPDX-License-Identifier: MIT

#[doc(hidden)]
pub use tezos_smart_rollup_debug::debug_str;
use tezos_smart_rollup_mock::MockHost;

#[derive(PartialEq, PartialOrd, Clone, Copy)]
pub enum Level {
    Info,
    Error,
    Fatal,
    Debug,
    Benchmarking,
}

impl std::fmt::Display for Level {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        match &self {
            Level::Info => write!(f, "Info"),
            Level::Error => write!(f, "Error"),
            Level::Fatal => write!(f, "Fatal"),
            Level::Debug => write!(f, "Debug"),
            Level::Benchmarking => write!(f, "Benchmarking"),
        }
    }
}

pub trait WithVerbosity {
    fn verbosity(&self) -> Level;
}

impl WithVerbosity for MockHost {
    fn verbosity(&self) -> Level {
        Level::Debug
    }
}

#[cfg(feature = "alloc")]
#[macro_export]
macro_rules! log {
    ($host: expr, $level: expr, $fmt: expr $(, $arg:expr)*)  => {
        match $level {
            $crate::Level::Debug => {
                if $host.verbosity() < $crate::Level::Debug
                {}
                else
                {
                    let msg = format!("[{}] {}\n", $level, format_args!($fmt $(, $arg)*));
                    $host.write_debug(&msg);
                }
            }
            $crate::Level::Benchmarking => {
                if $host.verbosity() < $crate::Level::Benchmarking
                {}
                else
                {
                    let msg = format!("[{}] {}\n", $level, format_args!($fmt $(, $arg)*));
                    $host.write_debug(&msg);
                }
            }
            $crate::Level::Info | $crate::Level::Error | $crate::Level::Fatal => {
                let msg = format!("[{}] {}\n", $level, format_args!($fmt $(, $arg)*));
                $host.write_debug(&msg);
            }
        }
    };
}
