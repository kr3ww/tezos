// SPDX-FileCopyrightText: 2024 TriliTech <contact@trili.tech>
//
// SPDX-License-Identifier: MIT

use crate::inbox::{InboxFile, Message};
use clap::Parser;
use jstz_crypto::{keypair_from_passphrase, public_key::PublicKey, secret_key::SecretKey};
use jstz_proto::context::account::{Address, Nonce, ParsedCode};
use jstz_proto::operation::{Content, DeployFunction, Operation, SignedOperation, RunFunction};
use std::error::Error;
use std::path::Path;
use serde::{Serialize, Serializer};
use http::{Method, HeaderMap, Uri};
use base64::{engine::general_purpose::URL_SAFE, Engine};

const DEFAULT_GAS_LIMIT: u32 = 100_000;

type Result<T> = std::result::Result<T, Box<dyn Error>>;

#[allow(unused)]
#[path = "../../../sandbox/src/inbox/file.rs"]
mod inbox;

#[derive(Parser)]
#[command(long_about = None)]
pub struct Cli {
    #[arg(long, value_name = "NUM_ACCOUNTS")]
    accounts: usize,
}

fn main() -> Result<()> {
    let accounts = Cli::parse().accounts;

    if accounts == 0 {
        return Err("--accounts must be greater than zero".into());
    }

    let keys = gen_keys(accounts)?;
    let mut accounts: Vec<Account> = keys.into();

    // Level 1 - setup
    let (fa2_address, deploy) = deploy_fa2(accounts.first_mut().unwrap())?;
    let batch_mint = batch_mint(&mut accounts, &fa2_address)?;

    let level1 = vec![deploy, batch_mint];

    // Level 2 - transfers
    let len = accounts.len();
    let mut transfers = Vec::with_capacity(len * len);

    for token_id in 0..len {
        for (from, amount) in (token_id..(token_id + len)).zip(0..len) {
            let to = accounts[(from + 1) % len].address.clone();
            let transfer = Transfer {
                token_id,
                amount: len - amount,
                to
            };

            let account = &mut accounts[from % len];
            let op = transfer_op(account, &fa2_address, &transfer)?;

            transfers.push(op);
        }
    }

    // Level 3 - checking
    let tokens = 0..accounts.len();
    let balances = accounts.iter_mut().map(|a| balance(a, &fa2_address, tokens.clone())).collect::<Result<Vec<_>>>()?;

    // Output inbox file
    let inbox = InboxFile(vec![level1, transfers, balances]);
    inbox.save(Path::new("./inbox.json"))?;
    Ok(())
}

#[derive(Debug, Serialize)]
struct MintNew<'a> {
    token_id: usize,
    #[serde(serialize_with = "address_ser")]
    owner: &'a Address,
    amount: usize
}

#[derive(Debug, Serialize)]
struct BalanceRequest<'a> {
    token_id: usize,
    #[serde(serialize_with = "address_ser")]
    owner: &'a Address
}

#[derive(Debug, Serialize)]
struct Transfer {
    token_id: usize,
    amount: usize,
    #[serde(serialize_with = "address_ser")]
    to: Address
}

#[derive(Debug, Serialize)]
struct TransferToken<'a> {
    #[serde(serialize_with = "address_ser")]
    from: &'a Address,
    transfers: &'a [&'a Transfer]
}

fn address_ser<S>(address: &Address, ser: S) -> std::result::Result<S::Ok, S::Error> where S: Serializer {
    let address = address.to_base58();
    String::serialize(&address, ser)
}

fn transfer_op(account: &mut Account, fa2: &Address, transfer: &Transfer) -> Result<Message> {
    let transfer = [TransferToken {
        from: &account.address,
        transfers: &[&transfer]
    }];

    let body = serde_json::ser::to_vec(&transfer)?;

    let op = Operation {
        source: account.address.clone(),
        nonce: account.nonce.clone(),
        content: Content::RunFunction(RunFunction {
            uri: Uri::try_from(format!("tezos://{fa2}/transfer"))?,
            method: Method::POST,
            headers: HeaderMap::default(),
            body: Some(body),
            gas_limit: DEFAULT_GAS_LIMIT.try_into()?
        })
    };

    let hash = op.hash();
    let signed_op = SignedOperation::new(account.pk.clone(), account.sk.sign(&hash)?, op);

    let bytes = bincode::serialize(&signed_op)?;

    account.nonce = account.nonce.next();
    let message = Message::External { external: bytes };

    Ok(message)
}

fn balance(account: &mut Account, fa2: &Address, tokens: std::ops::Range<usize>) -> Result<Message> {
    let reqs: Vec<_> = tokens.map(|i| BalanceRequest { owner: &account.address, token_id: i}).collect();
    let query = serde_json::ser::to_vec(&reqs)?;
    let query = URL_SAFE.encode(&query);

    let op = Operation {
        source: account.address.clone(),
        nonce: account.nonce.clone(),
        content: Content::RunFunction(RunFunction {
            uri: Uri::try_from(format!("tezos://{fa2}/balance_of?requests={query}"))?,
            method: Method::GET,
            headers: HeaderMap::default(),
            body: None,
            gas_limit: DEFAULT_GAS_LIMIT.try_into()?
        })
    };

    let hash = op.hash();
    let signed_op = SignedOperation::new(account.pk.clone(), account.sk.sign(&hash)?, op);

    let bytes = bincode::serialize(&signed_op)?;

    account.nonce = account.nonce.next();
    let message = Message::External { external: bytes };

    Ok(message)
}

fn batch_mint(accounts: &mut [Account], fa2: &Address) -> Result<Message>{
    let amount = accounts.len();
    let mints: Vec<_> = accounts.iter().enumerate().map(|(i, a)| MintNew {
        token_id: i,
        owner: &a.address,
        amount
    }).collect();

    let body = serde_json::ser::to_vec(&mints)?;
    let account = &mut accounts[0];

    let op = Operation {
        source: account.address.clone(),
        nonce: account.nonce.clone(),
        content: Content::RunFunction(RunFunction {
            uri: Uri::try_from(format!("tezos://{fa2}/mint_new"))?,
            method: Method::POST,
            headers: HeaderMap::default(),
            body: Some(body),
            gas_limit: DEFAULT_GAS_LIMIT.try_into()?
        })
    };

    let hash = op.hash();
    let signed_op = SignedOperation::new(account.pk.clone(), account.sk.sign(&hash)?, op);

    let bytes = bincode::serialize(&signed_op)?;

    account.nonce = account.nonce.next();
    let message = Message::External { external: bytes };

    Ok(message)
}

const FA2: &str = include_str!("../../fa2/dist/index.js");

fn deploy_fa2(account: &mut Account) -> Result<(Address, inbox::Message)> {
    let code: ParsedCode = FA2.to_string().try_into()?;

    let address = Address::digest(
        format!("{}{}{}", &account.address, code, account.nonce.next().to_string()).as_bytes(),
    )?;

    let op = Operation {
        source: account.address.clone(),
        nonce: account.nonce.clone(),
        content: Content::DeployFunction(DeployFunction {
            function_code: code,
            account_credit: 0,
        }),
    };

    let hash = op.hash();
    let signed_op = SignedOperation::new(account.pk.clone(), account.sk.sign(&hash)?, op);

    let bytes = bincode::serialize(&signed_op)?;

    account.nonce = account.nonce.next();
    let message = Message::External { external: bytes };

    Ok((address, message))
}

fn gen_keys(num: usize) -> Result<Vec<Account>> {
    let mut res = Vec::with_capacity(num);

    for i in 0..num {
        let (sk, pk) = keypair_from_passphrase(&i.to_string())?;
        let account = Account {
            address: Address::try_from(&pk)?,
            sk,
            pk,
            nonce: Default::default(),
        };
        res.push(account)
    }

    Ok(res)
}

struct Account {
    nonce: Nonce,
    sk: SecretKey,
    pk: PublicKey,
    address: Address,
}
