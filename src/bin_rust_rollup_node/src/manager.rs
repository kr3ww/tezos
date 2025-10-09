use crate::octez::Inbox;
use octez_riscv::pvm::node_pvm::NodePvm;
use sha2::{Digest, Sha256};
use std::{collections::VecDeque, fs, sync::mpsc};
struct Commit;

fn verify_checksum(contents: &[u8], checksum: &str) -> bool {
    let mut hasher = Sha256::new();
    hasher.update(contents);
    let digest = format!("{:x}", hasher.finalize());
    digest == checksum
}

fn read_boot_sector_binary(path: &str, checksum: &str) -> Vec<u8> {
    let binary = fs::read(path).unwrap_or_else(|_| {
        panic!("Error installing boot sector: could not read binary at {path}")
    });
    assert!(
        verify_checksum(&binary, checksum),
        "Error installing boot sector: checksum mismatch for {path}"
    );
    binary
}

struct Manager {
    level: u32,
    pvm: NodePvm,
    inbox_queue: VecDeque<Inbox>,
    commit_queue: VecDeque<Commit>,
}

impl Manager {
    fn new(boot_sector: &[u8]) -> Self {
        let mut pvm = NodePvm::empty();

        if let Ok(kernel_path) = str::from_utf8(boot_sector) {
            let parts: Vec<&str> = kernel_path.split(':').collect();
            if let ["kernel", kernel_path, kernel_checksum] = parts.as_slice() {
                let kernel = read_boot_sector_binary(kernel_path, kernel_checksum);
                pvm.install_boot_sector(&kernel);
            } else {
                pvm.install_boot_sector(kernel_path.as_bytes());
            }
        }
        pvm.install_boot_sector(boot_sector);

        Self {
            level: 0,
            pvm,
            inbox_queue: VecDeque::new(),
            commit_queue: VecDeque::new(),
        }
    }

    fn receive_inbox() {
        // receive an inbox from a channel
    }

    fn form_commitment() {
        // form a commitment to the current state
    }

    fn run_steps(steps: u64) {
        // run the PVM for a certain number of steps
    }
}
