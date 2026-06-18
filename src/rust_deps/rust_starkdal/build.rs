// SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>
//
// SPDX-License-Identifier: MIT

pub fn main() {
    // Does not generate the bindings when building with dune; they are
    // generated only manually (mirrors src/rust_deps/rust_igd_next).
    let not_in_dune = std::env::var("INSIDE_DUNE").is_err();

    if not_in_dune {
        ocaml_build::Sigs::new("ocaml-api/starkdal_gen.ml")
            .generate()
            .unwrap();
    }
}
