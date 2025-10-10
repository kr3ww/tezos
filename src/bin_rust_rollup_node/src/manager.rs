use crate::octez::Inbox;
use core::panic;
use futures::channel::mpsc::{UnboundedReceiver, UnboundedSender};
use octez_riscv::{
    machine_state::block_cache::block,
    machine_state::memory::Address,
    pvm::{
        PvmInput, PvmStatus,
        hooks::{NoHooks, PvmHooks, StdoutDebugHooks},
        node_pvm::NodePvm,
    },
    storage::Hash,
};
use sha2::{Digest, Sha256};
use std::{collections::VecDeque, fs, io::Write, path::Path, time::Duration};
use tezos_crypto_rs::hash::{HashTrait, SmartRollupHash, SmartRollupStateHash};

pub struct Commit {
    pub level: i32,
    pub root_hash: SmartRollupStateHash,
    pub ticks: i64,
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
    hooks: Hooks,
    metadata: Vec<u8>,
    commitment_period_in_blocks: u64,
    blocks_since_commit: u64,
    commit_tx: UnboundedSender<Commit>,
}

impl Manager {
    pub fn new(
        boot_sector: &[u8],
        debug_log: &Path,
        origination_level: u32,
        address: SmartRollupHash,
        commitment_period_in_blocks: u64,
        commit_tx: UnboundedSender<Commit>,
    ) -> anyhow::Result<Self> {
        let mut hooks = Hooks {
             file: std::fs::File::create(debug_log)?
        };
        
        let mut metadata: Vec<u8> = address.into();
        // big endian for reasons
        metadata.extend_from_slice(origination_level.to_be_bytes().as_ref());

        let mut pvm = NodePvm::empty();

        if let Ok(kernel_path) = str::from_utf8(boot_sector) {
            let parts: Vec<&str> = kernel_path.split(':').collect();
            if let ["kernel", kernel_path, kernel_checksum] = parts.as_slice() {
                let kernel = read_boot_sector_binary(kernel_path, kernel_checksum);
                pvm.install_boot_sector(&kernel);
            } else {
                pvm.install_boot_sector(kernel_path.as_bytes());
                panic!("expected kernel path with checksum, got {parts:?}");
            }
        } else {
            panic!("failed to read kernel path");
        }
        let level = pvm.get_current_level().unwrap_or(origination_level);

        // run until input :) 
        pvm.compute_step_many(&mut hooks, usize::MAX);

        Ok(Self {
            level,
            pvm,
            inbox_queue: VecDeque::new(),
            commit_queue: VecDeque::new(),
            hooks,
            metadata,
            commitment_period_in_blocks,
            blocks_since_commit: 0,
            commit_tx,
        })
    }

    fn receive_inbox(&mut self, inbox: Inbox) {
        self.inbox_queue.push_back(inbox);
    }

    fn process_inboxes(&mut self) {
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
                loop {
                    let status = self.pvm.get_status();
                    eprintln!("pvm status {status:?}");
                    match status {
                        PvmStatus::Evaluating => panic!("should be waiting for input"),
                        PvmStatus::WaitingForInput => break,
                        PvmStatus::WaitingForReveal => {
                            eprintln!("reveal");
                            self.pvm.set_input(PvmInput::Reveal(&self.metadata));
                            let steps = self.pvm.compute_step_many(&mut self.hooks, usize::MAX);
                            eprintln!("ran for {steps}");
                        }
                    }
                }

                let bytes = hex::decode(payload).unwrap();
                let input = PvmInput::InboxMessage {
                    inbox_level: self.level,
                    message_counter: message_counter as u64,
                    payload: bytes.as_ref(),
                };

                let accepted = self.pvm.set_input(input);
                if !accepted {
                    panic!("PVM rejected input at level {}", self.level);
                }

                let steps = self.pvm.compute_step_many(&mut self.hooks, usize::MAX);
                eprintln!("ran for {steps}");

            }

            self.blocks_since_commit += 1;

            if self.blocks_since_commit == self.commitment_period_in_blocks {
                let root_hash = self.pvm.hash();
                let ticks = self.pvm.get_tick();

                self.commit_queue.push_back(Commit {
                    level: self.level as i32,
                    root_hash: SmartRollupStateHash::try_from_bytes(root_hash.as_ref())
                        .expect("root hash is correct length"),
                    ticks: ticks as i64,
                });

                self.blocks_since_commit = 0;
            }
        }
    }

    fn send_commits() {
        // form a commitment to the current state
    }

    pub fn sync_manager(&mut self, mut rx: UnboundedReceiver<Inbox>) {
        loop {
            match rx.try_next() {
                Ok(Some(inbox)) => {
                    if inbox.level > self.level {
                        self.receive_inbox(inbox);
                        self.process_inboxes();
                    }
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

struct Hooks {
    file: std::fs::File,
}

impl PvmHooks for &'_ mut Hooks {
    fn write_debug_bytes(&mut self, bytes: &[u8]) {
        std::io::stderr().write_all(bytes).unwrap();
        std::io::stderr().flush().unwrap();
        let _ = self.file.write_all(bytes).unwrap();
        let _ = self.file.flush().unwrap();
    }
}
