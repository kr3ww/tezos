// SPDX-FileCopyrightText: 2025 Functori <contact@functori.com>
//
// SPDX-License-Identifier: MIT

use crate::fixture::Fixtures;
use serde_json::from_str;
use std::{fs, path::Path};

mod deserializer;
mod evalhost;
mod fixture;
mod helpers;

fn visit_dir(path: &Path, acc: &mut Vec<Fixtures>) {
    if path.is_dir() {
        for entry in fs::read_dir(path).unwrap() {
            let entry = entry.unwrap();
            let entry_path = entry.path();

            if entry_path.is_dir() {
                visit_dir(&entry_path, acc);
            } else if entry_path.is_file()
                && entry_path.file_name().unwrap() != "README.md"
            {
                println!(
                    "Reading fixture: {}/{:?}",
                    path.display(),
                    entry_path.file_name()
                );
                let content = fs::read_to_string(&entry_path).unwrap();
                let fixture: Fixtures = from_str(&content).unwrap();
                acc.push(fixture);
            }
        }
    }
}

fn read_all_fixtures<P: AsRef<Path>>(fixtures_dir: P) -> Vec<Fixtures> {
    let mut all_fixtures = Vec::new();
    visit_dir(fixtures_dir.as_ref(), &mut all_fixtures);
    all_fixtures
}

pub fn main() {
    // TODO: The hardcoded path will be deleted once the feature adding modular options
    // is added.
    let _check = read_all_fixtures("etherlink/kernel_latest/revm_evaluation/fixtures");
    println!("REVM evaluation ꜩ");
}
