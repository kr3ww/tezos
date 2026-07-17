//
// SPDX-License-Identifier: MIT
// SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>
//

use std::{env, error::Error, fs, path::PathBuf};

use tezos_smart_rollup_instrument::{
    instrument, Mode, DEFAULT_MAX_CALL_DEPTH, WATERMARK_EXPORT,
};

const USAGE: &str = "\
usage: smart-rollup-instrument [--watermark] <PATH>

  <PATH>        WASM module to instrument; the result is written alongside it
                with the extension `.instr.wasm`.

  --watermark   Instead of trapping past the depth ceiling, never trap and
                record the highest depth reached in a global exported as
                `__max_call_depth_reached`. For measuring how deep real
                workloads recurse. Not for production kernels: nothing bounds
                the depth, so a runaway recursion exhausts a real stack.
";

fn parse_args() -> Result<(String, Mode), Box<dyn Error>> {
    let mut mode = Mode::Guard {
        max_call_depth: DEFAULT_MAX_CALL_DEPTH,
    };
    let mut input = None;

    for arg in env::args().skip(1) {
        match arg.as_str() {
            "--watermark" => mode = Mode::Watermark,
            "-h" | "--help" => {
                print!("{USAGE}");
                std::process::exit(0);
            }
            flag if flag.starts_with('-') => {
                return Err(format!("unknown flag: {flag}\n\n{USAGE}").into())
            }
            path if input.is_none() => input = Some(path.to_owned()),
            extra => return Err(format!("unexpected argument: {extra}").into()),
        }
    }

    match input {
        Some(input) => Ok((input, mode)),
        None => Err(format!("missing <PATH>\n\n{USAGE}").into()),
    }
}

pub fn main() -> Result<(), Box<dyn Error>> {
    let (input, mode) = match parse_args() {
        Ok(parsed) => parsed,
        Err(e) => {
            eprintln!("{e}");
            std::process::exit(2);
        }
    };

    let bytes = fs::read(&input).map_err(|e| format!("cannot read {input}: {e}"))?;
    let instrumented = instrument(&bytes, mode)?;

    let mut out = PathBuf::from(&input);
    out.set_extension("instr.wasm");
    fs::write(&out, &instrumented.module)
        .map_err(|e| format!("cannot write {}: {e}", out.display()))?;

    let what = match mode {
        Mode::Guard { max_call_depth } => format!("guarded at depth {max_call_depth}"),
        Mode::Watermark => format!("watermark exported as `{WATERMARK_EXPORT}`"),
    };
    println!(
        "wrote {} ({} bytes); instrumented {} functions; {what}",
        out.display(),
        instrumented.module.len(),
        instrumented.functions,
    );
    Ok(())
}
