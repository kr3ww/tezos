// SPDX-FileCopyrightText: 2023-2025 Functori <contact@functori.com>
//
// SPDX-License-Identifier: MIT

#[macro_export]
macro_rules! write_host {
    ($host: expr, $($args: expr),*) => {
        {
            if cfg!(not(feature = "disable-file-logs")) {
                extern crate alloc;
                writeln!(
                    $host.buffer.borrow_mut(),
                    "{}",
                    { &alloc::format!($($args), *) },
                ).unwrap()
            }
        }
    };
}

#[macro_export]
macro_rules! write_out {
    ($output_file: expr, $($args: expr),*) => {
        {
            if cfg!(not(feature = "disable-file-logs")) {
                extern crate alloc;
                if let Some(ref mut output) = $output_file {
                    writeln!(
                        output,
                        "{}",
                        { &alloc::format!($($args), *) },
                    ).unwrap()
                } else {
                    println!(
                        "{}",
                        { &alloc::format!($($args), *) }
                    )
                }
            }
        }
    };
}
