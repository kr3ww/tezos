use crate::octez::Inbox;
use core::panic;
use futures::channel::mpsc::UnboundedReceiver;
use octez_riscv::{
    pvm::{PvmInput, hooks::StdoutDebugHooks, node_pvm::NodePvm},
    storage::Hash,
};
use sha2::{Digest, Sha256};
use std::{collections::VecDeque, fs, time::Duration};
use tezos_crypto_rs::hash::{HashTrait, SmartRollupStateHash};

struct Commit {
    level: u64,
    root_hash: SmartRollupStateHash,
    ticks: u64,
}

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

pub struct Manager {
    level: u32,
    pvm: NodePvm,
    inbox_queue: VecDeque<Inbox>,
    commit_queue: VecDeque<Commit>,
}

impl Manager {
    pub fn new(boot_sector: &[u8]) -> Self {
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
        let level = pvm.get_current_level().unwrap_or(0);

        Self {
            level,
            pvm,
            inbox_queue: VecDeque::new(),
            commit_queue: VecDeque::new(),
        }
    }

    fn receive_inbox(&mut self, inbox: Inbox) {
        self.inbox_queue.push_back(inbox);
    }

    fn process_inboxes(&mut self) {
        // Process all pending inboxes
        // For each inbox
        // check the level that the PVM is at.
        // ensure the inbox level is 1 greater than the PVM level.
        // If so, create a PVM input type and pass it in to set input.
        while let Some(inbox) = self.inbox_queue.pop_front() {
            if inbox.level != self.level.wrapping_add(1) {
                panic!(
                    "Inbox level {} does not match expected level {}",
                    inbox.level,
                    self.level.wrapping_add(1)
                );
            }

            self.level = inbox.level;

            for (message_counter, payload) in inbox.messages.iter().enumerate() {
                let input = PvmInput::InboxMessage {
                    inbox_level: self.level,
                    message_counter: message_counter as u64,
                    payload: payload.as_bytes(),
                };

                let accepted = self.pvm.set_input(input);
                if !accepted {
                    panic!("PVM rejected input at level {}", self.level);
                }

                let _ = self.pvm.compute_step_many(StdoutDebugHooks, usize::MAX);
            }

            let root_hash = self.pvm.hash();

            let ticks = self.pvm.get_tick();

            self.commit_queue.push_back(Commit {
                level: self.level as u64,
                root_hash: SmartRollupStateHash::try_from_bytes(root_hash.as_ref())
                    .expect("root hash is correct length"),
                ticks,
            });
        }
    }

    fn send_commits() {
        // form a commitment to the current state
    }

    pub fn sync_manager(&self, mut rx: UnboundedReceiver<Inbox>) {
        loop {
            match rx.try_next() {
                Ok(Some(inbox)) => {
                    println!("Received inbox: {inbox:?}")
                }
                Ok(None) => {
                    println!("Channel closed abruptly");
                    break;
                }
                Err(_) => {
                    // Err indicates there was no messages but the channel
                    // is still open
                    std::thread::sleep(Duration::from_millis(1000));
                }
            }
        }
    }
}
