// SPDX-FileCopyrightText: [2023] Serokell <hi@serokell.io>
//
// SPDX-License-Identifier: MIT

fn main() {
    lalrpop::Configuration::new()
        .generate_in_source_tree()
        .process()
        .unwrap();

    #[cfg(feature = "ocaml-bindings")]
    ocaml_build::Sigs::new("ocaml-api/mir_gen.ml")
        .generate()
        .unwrap();
}
