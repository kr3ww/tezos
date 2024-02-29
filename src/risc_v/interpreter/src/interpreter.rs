// SPDX-FileCopyrightText: 2023 TriliTech <contact@trili.tech>
//
// SPDX-License-Identifier: MIT

pub mod rv32i;
pub mod rv64i;
pub mod rv64zicsr;

#[cfg(test)]
mod tests {
    use crate::{
        backend_test, create_backend, create_state,
        machine_state::{bus::main_memory::M4G, mode::Mode, MachineState, MachineStateLayout},
        program::Program,
    };
    use std::fs;

    backend_test!(program_interp, F, {
        let tests_dir = "../../../tezt/tests/riscv-tests/generated/";

        for f in std::fs::read_dir(tests_dir).unwrap() {
            let file = f.unwrap();
            if file.path().is_dir() {
                continue;
            }
            let path = file.path();
            let fname = path.to_string_lossy();
            if fname == "../../../tezt/tests/riscv-tests/generated/rv64ui-p-add" {
                let contents = fs::read(path).expect("Failed to read binary");

                let program = Program::<M4G>::from_elf(&contents).unwrap();

                let mut backend = create_backend!(MachineStateLayout<M4G>, F);
                let mut state =
                    create_state!(MachineState, MachineStateLayout<M4G>, F, backend, M4G);

                state
                    .setup_boot(&program, Mode::Machine)
                    .expect("Boot failed");

                state.step_many(600, |_| true);

                // println!("PC: {:x}", state.hart.pc.read());
                // for i in 1..=600 {
                //     println!("PC: {:x}", state.hart.pc.read());
                //     state.step();
                // }
            }
        }
    });
}
