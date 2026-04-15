// SPDX-FileCopyrightText: [2023] Serokell <hi@serokell.io>
// SPDX-FileCopyrightText: 2025 Nomadic Labs <contact@nomadic-labs.com>
//
// SPDX-License-Identifier: MIT

fn main() {
    lalrpop::Configuration::new()
        .generate_in_source_tree()
        .process()
        .unwrap();

    // Generate OCaml bindings from #[ocaml::func] / #[ocaml::sig] annotations.
    let dune = std::env::var("INSIDE_DUNE").is_err();
    let lint = std::env::var("LINT").is_ok();
    if lint || dune {
        ocaml_build::Sigs::new(format!(
            "ocaml-api/{}mir_ocaml_gen.ml",
            if lint { ".expected-" } else { "" }
        ))
        .generate()
        .unwrap();
    }
}
