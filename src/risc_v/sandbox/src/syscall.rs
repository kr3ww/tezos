use rvemu::emulator::Emulator;
use std::{
    error::Error,
    io::{self, Write},
    process::exit,
};

// Named register mapping, named after RISC-V Spec ABI
// E.g. a7 => x17
const A0: u64 = 10;
const A6: u64 = 16;
const A7: u64 = 17;

/// Extension ID for [sbi_console_putchar]
const SBI_CONSOLE_PUTCHAR: u64 = 0x01;

/// SBI extension ID 0x01
fn sbi_console_putchar(emu: &mut Emulator) -> Result<(), Box<dyn Error>> {
    let c = emu.cpu.xregs.read(A0) as u8;
    io::stdout().lock().write_all(&[c])?;
    emu.cpu.xregs.write(A0, 0);
    Ok(())
}

/// Extension ID for [sbi_shutdown]
const SBI_SHUTDOWN: u64 = 0x08;

/// SBI extension ID 0x08
fn sbi_shutdown() -> ! {
    eprintln!("Received SBI shutdown request");
    exit(0)
}

/// Extension ID for Tezos-specific functions
const SBI_FIRMWARE_TEZOS: u64 = 0x0A000000;

/// Handle a system call originating from the user program.
pub fn handle(emu: &mut Emulator) -> Result<(), Box<dyn Error>> {
    // System call number is contained in a7.
    let sbi_extension = emu.cpu.xregs.read(A7);
    match sbi_extension {
        SBI_CONSOLE_PUTCHAR => sbi_console_putchar(emu),
        SBI_SHUTDOWN => sbi_shutdown(),
        SBI_FIRMWARE_TEZOS => {
            let sbi_function = emu.cpu.xregs.read(A6);
            #[allow(clippy::match_single_binding)]
            match sbi_function {
                _ => panic!(
                    "Unimplemented Tezos SBI extension ({sbi_extension}) function {sbi_function}"
                ),
            }
        }
        _ => panic!("Unimplemented SBI extension {sbi_extension}"),
    }
}
