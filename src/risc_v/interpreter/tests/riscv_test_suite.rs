// SPDX-FileCopyrightText: 2024 Nomadic Labs <contact@nomadic-labs.com>
//
// SPDX-License-Identifier: MIT

use lazy_static::lazy_static;
use risc_v_interpreter::parser::instruction::Instr;
use risc_v_interpreter::parser::parse_block;
use std::process::Command;

fn compute_offset(src: &str, dest: &str) -> i64 {
    i64::from_str_radix(dest, 16).unwrap() - i64::from_str_radix(src, 16).unwrap()
}

/// For most instructions, the objdump output can be directly compared with
/// the pretty-printed parsed instructions. For branching instructions, objdump
/// prints the computed branching address, rather than the offset, which is what
/// these instructions actually encode in their immediate field.
fn transform_objdump_instr<'a>(address: &'a str, instr: &'a str, args: &'a str) -> String {
    let op = instr.trim();
    let args = args.split(' ').next().unwrap().trim();
    match op {
        "beq" | "bne" | "blt" | "bge" | "bltu" | "bgeu" => {
            let mut args = args.split(',');
            let rs1 = args.next().unwrap();
            let rs2 = args.next().unwrap();
            let branch_address = args.next().unwrap();
            let offset = compute_offset(address, branch_address);
            format!("{} {},{},{}", op, rs1, rs2, offset)
        }
        "jal" => {
            let mut args = args.split(',');
            let rd = args.next().unwrap();
            let branch_address = args.next().unwrap();
            let offset = compute_offset(address, branch_address);
            format!("{} {},{}", op, rd, offset)
        }
        _ => {
            if args.is_empty() {
                op.to_string()
            } else {
                format!("{} {}", op, args)
            }
        }
    }
}

fn reassembly_objdump_instr(address: i64, instr: &OInstr) -> String {
    match instr.op.as_str() {
        "beq" | "bne" | "blt" | "bge" | "bltu" | "bgeu" => {
            let OArg::Name(ref rs1) = instr.args[0] else {
                todo!()
            };
            let OArg::Name(ref rs2) = instr.args[1] else {
                todo!()
            };
            let OArg::Immediate(branch_address) = instr.args[2] else {
                todo!()
            };
            let offset = branch_address - address;
            format!("{} {},{},{}", instr.op, rs1, rs2, offset)
        }
        "jal" => {
            let OArg::Name(ref rd) = instr.args[0] else {
                todo!()
            };
            let OArg::Immediate(branch_address) = instr.args[1] else {
                todo!()
            };
            let offset = branch_address - address;
            format!("{} {},{}", instr.op, rd, offset)
        }
        op => {
            let args = instr
                .args
                .iter()
                .map(|arg| match arg {
                    OArg::Name(str) => str.clone(),
                    OArg::Immediate(imm) => format!("0x{imm:x}"),
                    OArg::Offset(off, reg) => format!("{off}({reg})"),
                })
                .collect::<Vec<_>>()
                .join(",");

            if args.is_empty() {
                op.to_owned()
            } else {
                format!("{} {}", op, args)
            }
        }
    }
}

const OBJDUMP: &str = "objdump";
const OBJDUMP_OPTS: [&str; 3] = ["--disassemble", "-M", "no-aliases,numeric"];

lazy_static! {
    static ref LLVM_OBJDUMP: bool = {
        let output = Command::new(OBJDUMP)
            .arg("--version")
            .output()
            .expect("Failed to run objdump");
        let first_line = std::str::from_utf8(output.stdout.as_slice())
            .expect("Bad UTF-8 encoding")
            .lines()
            .next()
            .expect("Unexpected objdump output");
        first_line.contains("LLVM")
    };
}

/// Disassemble a RISC-V binary using objdump and return a vector of tuples
/// consisting of the address of the instruction, the parsed instruction, and
/// the objdump output for the instruction. When `disassembled` is true,
/// `file_path` is expected to point to a file containing the output of
/// a previous objdump run.
fn objdump(file_path: &str, disassembled: bool) -> Vec<(String, Instr, String)> {
    if disassembled {
        // If the file has been object-dumped already, we assert that it must be
        // in GNU format.
        return gnu_objdump(file_path, true);
    }

    if *LLVM_OBJDUMP {
        llvm_objdump(file_path)
    } else {
        gnu_objdump(file_path, false)
    }
}

/// GNU-specific implementation of [objdump]
fn gnu_objdump(file_path: &str, disassembled: bool) -> Vec<(String, Instr, String)> {
    let contents = if disassembled {
        std::fs::read_to_string(file_path).expect("Failed to read file")
    } else {
        let output = Command::new(OBJDUMP)
            .args(OBJDUMP_OPTS)
            .arg(file_path)
            .output()
            .expect("Failed to run objdump");
        std::str::from_utf8(&output.stdout).unwrap().to_string()
    };

    let mut instructions = Vec::new();

    for line in contents.lines().skip(4) {
        let Some((address, rest)) = line.split_once(':') else {
            continue;
        };
        let Some((encoded, raw_objdump_instr)) = rest.trim().split_once(' ') else {
            continue;
        };
        let raw_objdump_instr = raw_objdump_instr.trim();
        let (instr, args) = raw_objdump_instr
            .split_once('\t')
            .unwrap_or((raw_objdump_instr, ""));
        let address = address.trim();
        let parsed_instr = parse_hex_instr(encoded, true);
        let objdump_instr = transform_objdump_instr(address, instr, args);
        instructions.push((address.to_string(), parsed_instr, objdump_instr))
    }
    assert!(
        !instructions.is_empty(),
        "Could not extract any instructions from {}",
        file_path
    );
    instructions
}

#[derive(Debug, Clone)]
struct OInstr {
    op: String,
    args: Vec<OArg>,
}

impl OInstr {
    fn from_line(line: &str) -> Option<Self> {
        let line = line.trim();
        let (op, args) = line.split_once('\t').unwrap_or((line, ""));
        let args = args
            .trim()
            .split(',')
            .map(str::trim)
            .filter(|s| !s.is_empty())
            .map(OArg::from_str)
            .collect::<Option<Vec<_>>>()?;
        Some(Self {
            op: op.trim().to_owned(),
            args,
        })
    }
}

fn parse_imm(imm: &str) -> Option<i64> {
    imm.strip_prefix("0x")
        .and_then(|s| i64::from_str_radix(s, 16).ok())
        .or_else(|| imm.parse().ok())
}

#[derive(Debug, Clone)]
enum OArg {
    Name(String),
    Immediate(i64),
    Offset(i64, String),
}

impl OArg {
    fn from_str(arg: &str) -> Option<Self> {
        let offset_split = arg
            .split(|c| c == '(' || c == ')')
            .filter(|s| !s.is_empty())
            .collect::<Vec<_>>();
        match offset_split.as_slice() {
            ["", reg] => Some(Self::Offset(0, reg.to_string())),
            [offset, reg] => Some(Self::Offset(parse_imm(offset).unwrap(), reg.to_string())),
            [one] => Some(
                parse_imm(one)
                    .map(Self::Immediate)
                    .unwrap_or_else(|| Self::Name(one.to_string())),
            ),
            _ => {
                eprintln!("> oarg = {offset_split:?}");
                None
            }
        }
    }
}

/// LLVM-specific implementation of [objdump]
fn llvm_objdump(file_path: &str) -> Vec<(String, Instr, String)> {
    let contents = {
        let output = Command::new(OBJDUMP)
            .args(OBJDUMP_OPTS)
            .arg(file_path)
            .output()
            .expect("Failed to run objdump");
        std::str::from_utf8(output.stdout.as_slice())
            .expect("Invalid UTF-8 encoding")
            .to_string()
    };

    let parse_line = |line: &str| -> Option<_> {
        // Example line
        // 80000004: 6f 20 80 2c   jal     x0, 0x800022cc <wtf>

        let line = line.trim();

        let (address_str, tail) = line.split_once(':')?;
        let (hex_instr, tail) = tail.trim().split_once("  ")?;
        let line = tail
            .trim()
            .split_once(|c| c == '<' || c == '#')
            .unwrap_or((tail, ""))
            .0
            .trim();

        let address = i64::from_str_radix(address_str, 16).unwrap();
        let instr = OInstr::from_line(line)?;

        let parsed_instr = parse_hex_instr(hex_instr.replace(' ', "").as_str(), false);
        let objdump_instr = reassembly_objdump_instr(address, &instr);

        Some((address_str.to_string(), parsed_instr, objdump_instr))
    };

    contents.lines().skip(4).filter_map(parse_line).collect()
}

/// Parse one encoded instruction
fn parse_hex_instr(encoded: &str, rev: bool) -> Instr {
    let mut bytes = hex::decode(encoded).unwrap();

    if rev {
        bytes.reverse();
    }

    parse_block(&bytes)[0]
}

fn check_instructions(fname: &str, instructions: Vec<(String, Instr, String)>) {
    for (address, parsed_instr, objdump_instr) in instructions {
        let printed_instr = parsed_instr.to_string();
        if printed_instr.starts_with("unknown") || objdump_instr == "unimp" {
            continue;
        }
        assert_eq!(
            printed_instr, objdump_instr,
            "{} at address {}",
            fname, address
        );
    }
}

#[test]
fn parser_riscv_test_suite() {
    let tests_dir = "../../../tezt/tests/riscv-tests/generated/";

    for f in std::fs::read_dir(tests_dir).unwrap() {
        let file = f.unwrap();
        if file.path().is_dir() {
            continue;
        }
        let path = file.path();
        let fname = path.to_string_lossy();
        let instructions = objdump(&fname, false);
        check_instructions(&fname, instructions)
    }
}

#[ignore]
#[test]
fn parser_riscv_jstz() {
    // Test currently disabled in CI because running objdump on the jstz kernel
    // is slow (~15 min) and the resulting file is very large (~110MB).
    // To run locally, generate a dump on the compiled jstz kernel:
    // `objdump -d -M no-aliases,numeric jstz/target/riscv64gc-unknown-hermit/release/jstz > interpreter/tests/jstz_objdump`
    let fname = "tests/jstz_objdump";
    let instructions = objdump(fname, true);
    check_instructions(fname, instructions)
}
