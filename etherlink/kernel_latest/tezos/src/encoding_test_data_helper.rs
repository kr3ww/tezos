// SPDX-FileCopyrightText: 2025 Nomadic Labs <contact@nomadic-labs.com>
//
// SPDX-License-Identifier: MIT

use std::fs;

pub fn fetch_generated_data(dir: &str, file: &str) -> String {
    let basename = std::path::Path::new(&file)
        .file_stem()
        .expect("Should have been able to extract the basename")
        .to_str()
        .expect("Should be valid Unicode");

    let filepath = format!(
        "{}/{}/{}_{}.out",
        env!("CARGO_MANIFEST_DIR"),
        "../../tezt/tests/expected/tezlink_generate.ml",
        dir,
        basename
    );

    println!("{}", &filepath);
    fs::read_to_string(filepath).expect("Should have been able to read the file")
}
