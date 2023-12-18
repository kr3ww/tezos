use rvemu::emulator::Emulator;
use std::{
    error::Error,
    io::{self, Write},
    process::exit,
};

use crate::inbox::Inbox;

// Named register mapping, named after RISC-V Spec ABI
// E.g. a7 => x17
const A0: u64 = 10;
const A1: u64 = 11;
const A2: u64 = 12;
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

/// Function ID for [sbi_tezos_inbox_next]
const SBI_TEZOS_INBOX_NEXT: u64 = 0x01;

/// Move the Inbox to the next message.
fn sbi_tezos_inbox_next(emu: &mut Emulator, inbox: &mut Inbox) -> Result<(), Box<dyn Error>> {
    match inbox.next() {
        Some((level, id, length)) => {
            emu.cpu.xregs.write(A0, level as u64);
            emu.cpu.xregs.write(A1, id as u64);
            emu.cpu.xregs.write(A2, length as u64);
        }

        None => {
            emu.cpu.xregs.write(A0, 0);
            emu.cpu.xregs.write(A1, 0);
            emu.cpu.xregs.write(A2, 0);
        }
    }

    Ok(())
}

/// Function ID for [sbi_tezos_inbox_byte]
const SBI_TEZOS_INBOX_BYTE: u64 = 0x02;

/// Pull a byte from the current Inbox message.
fn sbi_tezos_inbox_byte(emu: &mut Emulator, inbox: &mut Inbox) -> Result<(), Box<dyn Error>> {
    let index = emu.cpu.xregs.read(A0);
    match inbox.byte(index as usize) {
        Some(byte) => emu.cpu.xregs.write(A0, byte as u64),
        None => panic!("Invalid inbox.byte() call"),
    }

    Ok(())
}

/// Handle a system call originating from the user program.
pub fn handle(emu: &mut Emulator, inbox: &mut Inbox) -> Result<(), Box<dyn Error>> {
    // System call number is contained in a7.
    let sbi_extension = emu.cpu.xregs.read(A7);
    match sbi_extension {
        SBI_CONSOLE_PUTCHAR => sbi_console_putchar(emu),
        SBI_SHUTDOWN => sbi_shutdown(),
        SBI_FIRMWARE_TEZOS => {
            let sbi_function = emu.cpu.xregs.read(A6);
            #[allow(clippy::match_single_binding)]
            match sbi_function {
                SBI_TEZOS_INBOX_NEXT => sbi_tezos_inbox_next(emu, inbox),
                SBI_TEZOS_INBOX_BYTE => sbi_tezos_inbox_byte(emu, inbox),
                _ => panic!(
                    "Unimplemented Tezos SBI extension ({sbi_extension}) function {sbi_function}"
                ),
            }
        }
        _ => panic!("Unimplemented SBI extension {sbi_extension}"),
    }
}
