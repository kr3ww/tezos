use serde::{Deserialize, Serialize};
use std::collections::HashMap;
use std::sync::Arc;
use tokio::sync::Mutex;

#[derive(Clone, Debug, clap::Args)]
pub struct Args {
    // TODO sequencer endpoint
}

pub async fn run(_args: Args) {
    dsn_key_holder::main().await;
}
