use crate::Error;
use mir::{ast::Annotations, lexer::Prim, parser::Parser};
use tezos_data_encoding::types::BigInt;

#[derive(Debug, Clone, Copy, PartialEq, Eq, uniffi::Enum)]
#[allow(non_camel_case_types, clippy::upper_case_acronyms, missing_docs)]
pub enum P {
    parameter,
    storage,
    code,
    False,
    Elt,
    Left,
    None,
    Pair,
    Right,
    Some,
    True,
    Unit,
    PACK,
    UNPACK,
    BLAKE2B,
    SHA256,
    SHA512,
    ABS,
    ADD,
    AMOUNT,
    AND,
    BALANCE,
    CAR,
    CDR,
    CHECK_SIGNATURE,
    COMPARE,
    CONCAT,
    CONS,
    CREATE_ACCOUNT,
    CREATE_CONTRACT,
    IMPLICIT_ACCOUNT,
    DIP,
    DROP,
    DUP,
    EDIV,
    EMPTY_MAP,
    EMPTY_SET,
    EQ,
    EXEC,
    FAILWITH,
    GE,
    GET,
    GT,
    HASH_KEY,
    IF,
    IF_CONS,
    IF_LEFT,
    IF_NONE,
    INT,
    LAMBDA,
    LE,
    LEFT,
    LOOP,
    LSL,
    LSR,
    LT,
    MAP,
    MEM,
    MUL,
    NEG,
    NEQ,
    NIL,
    NONE,
    NOT,
    NOW,
    OR,
    PAIR,
    PUSH,
    RIGHT,
    SIZE,
    SOME,
    SOURCE,
    SENDER,
    SELF,
    STEPS_TO_QUOTA,
    SUB,
    SWAP,
    TRANSFER_TOKENS,
    SET_DELEGATE,
    UNIT,
    UPDATE,
    XOR,
    ITER,
    LOOP_LEFT,
    ADDRESS,
    CONTRACT,
    ISNAT,
    CAST,
    RENAME,
    bool,
    contract,
    int,
    key,
    key_hash,
    lambda,
    list,
    map,
    big_map,
    nat,
    option,
    or,
    pair,
    set,
    signature,
    string,
    bytes,
    mutez,
    timestamp,
    unit,
    operation,
    address,
    SLICE,
    DIG,
    DUG,
    EMPTY_BIG_MAP,
    APPLY,
    chain_id,
    CHAIN_ID,
    LEVEL,
    SELF_ADDRESS,
    never,
    NEVER,
    UNPAIR,
    VOTING_POWER,
    TOTAL_VOTING_POWER,
    KECCAK,
    SHA3,
    sapling_state,
    sapling_transaction_deprecated,
    SAPLING_EMPTY_STATE,
    SAPLING_VERIFY_UPDATE,
    ticket,
    TICKET_DEPRECATED,
    READ_TICKET,
    SPLIT_TICKET,
    JOIN_TICKETS,
    GET_AND_UPDATE,
    chest,
    chest_key,
    OPEN_CHEST,
    VIEW,
    view,
    constant,
    SUB_MUTEZ,
    tx_rollup_l2_address,
    MIN_BLOCK_TIME,
    sapling_transaction,
    EMIT,
    Lambda_rec,
    LAMBDA_REC,
    TICKET,
    BYTES,
    NAT,
    // Unstable primitives (they are not part of a released protocol)
    Transfer_tokens,
    Set_delegate,
    Create_contract,
    Emit,
    // BLS primitivies
    PAIRING_CHECK,
    bls12_381_g1,
    bls12_381_g2,
    bls12_381_fr,
    // If you add anything here, see the note about the order above.
}

impl Into<mir::lexer::Prim> for P {
    fn into(self) -> mir::lexer::Prim {
        use mir::lexer::Prim;
        match self {
            P::parameter => Prim::parameter,
            P::storage => Prim::storage,
            P::code => Prim::code,
            P::False => Prim::False,
            P::Elt => Prim::Elt,
            P::Left => Prim::Left,
            P::None => Prim::None,
            P::Pair => Prim::Pair,
            P::Right => Prim::Right,
            P::Some => Prim::Some,
            P::True => Prim::True,
            P::Unit => Prim::Unit,
            P::PACK => Prim::PACK,
            P::UNPACK => Prim::UNPACK,
            P::BLAKE2B => Prim::BLAKE2B,
            P::SHA256 => Prim::SHA256,
            P::SHA512 => Prim::SHA512,
            P::ABS => Prim::ABS,
            P::ADD => Prim::ADD,
            P::AMOUNT => Prim::AMOUNT,
            P::AND => Prim::AND,
            P::BALANCE => Prim::BALANCE,
            P::CAR => Prim::CAR,
            P::CDR => Prim::CDR,
            P::CHECK_SIGNATURE => Prim::CHECK_SIGNATURE,
            P::COMPARE => Prim::COMPARE,
            P::CONCAT => Prim::CONCAT,
            P::CONS => Prim::CONS,
            P::CREATE_ACCOUNT => Prim::CREATE_ACCOUNT,
            P::CREATE_CONTRACT => Prim::CREATE_CONTRACT,
            P::IMPLICIT_ACCOUNT => Prim::IMPLICIT_ACCOUNT,
            P::DIP => Prim::DIP,
            P::DROP => Prim::DROP,
            P::DUP => Prim::DUP,
            P::EDIV => Prim::EDIV,
            P::EMPTY_MAP => Prim::EMPTY_MAP,
            P::EMPTY_SET => Prim::EMPTY_SET,
            P::EQ => Prim::EQ,
            P::EXEC => Prim::EXEC,
            P::FAILWITH => Prim::FAILWITH,
            P::GE => Prim::GE,
            P::GET => Prim::GET,
            P::GT => Prim::GT,
            P::HASH_KEY => Prim::HASH_KEY,
            P::IF => Prim::IF,
            P::IF_CONS => Prim::IF_CONS,
            P::IF_LEFT => Prim::IF_LEFT,
            P::IF_NONE => Prim::IF_NONE,
            P::INT => Prim::INT,
            P::LAMBDA => Prim::LAMBDA,
            P::LE => Prim::LE,
            P::LEFT => Prim::LEFT,
            P::LOOP => Prim::LOOP,
            P::LSL => Prim::LSL,
            P::LSR => Prim::LSR,
            P::LT => Prim::LT,
            P::MAP => Prim::MAP,
            P::MEM => Prim::MEM,
            P::MUL => Prim::MUL,
            P::NEG => Prim::NEG,
            P::NEQ => Prim::NEQ,
            P::NIL => Prim::NIL,
            P::NONE => Prim::NONE,
            P::NOT => Prim::NOT,
            P::NOW => Prim::NOW,
            P::OR => Prim::OR,
            P::PAIR => Prim::PAIR,
            P::PUSH => Prim::PUSH,
            P::RIGHT => Prim::RIGHT,
            P::SIZE => Prim::SIZE,
            P::SOME => Prim::SOME,
            P::SOURCE => Prim::SOURCE,
            P::SENDER => Prim::SENDER,
            P::SELF => Prim::SELF,
            P::STEPS_TO_QUOTA => Prim::STEPS_TO_QUOTA,
            P::SUB => Prim::SUB,
            P::SWAP => Prim::SWAP,
            P::TRANSFER_TOKENS => Prim::TRANSFER_TOKENS,
            P::SET_DELEGATE => Prim::SET_DELEGATE,
            P::UNIT => Prim::UNIT,
            P::UPDATE => Prim::UPDATE,
            P::XOR => Prim::XOR,
            P::ITER => Prim::ITER,
            P::LOOP_LEFT => Prim::LOOP_LEFT,
            P::ADDRESS => Prim::ADDRESS,
            P::CONTRACT => Prim::CONTRACT,
            P::ISNAT => Prim::ISNAT,
            P::CAST => Prim::CAST,
            P::RENAME => Prim::RENAME,
            P::bool => Prim::bool,
            P::contract => Prim::contract,
            P::int => Prim::int,
            P::key => Prim::key,
            P::key_hash => Prim::key_hash,
            P::lambda => Prim::lambda,
            P::list => Prim::list,
            P::map => Prim::map,
            P::big_map => Prim::big_map,
            P::nat => Prim::nat,
            P::option => Prim::option,
            P::or => Prim::or,
            P::pair => Prim::pair,
            P::set => Prim::set,
            P::signature => Prim::signature,
            P::string => Prim::string,
            P::bytes => Prim::bytes,
            P::mutez => Prim::mutez,
            P::timestamp => Prim::timestamp,
            P::unit => Prim::unit,
            P::operation => Prim::operation,
            P::address => Prim::address,
            P::SLICE => Prim::SLICE,
            P::DIG => Prim::DIG,
            P::DUG => Prim::DUG,
            P::EMPTY_BIG_MAP => Prim::EMPTY_BIG_MAP,
            P::APPLY => Prim::APPLY,
            P::chain_id => Prim::chain_id,
            P::CHAIN_ID => Prim::CHAIN_ID,
            P::LEVEL => Prim::LEVEL,
            P::SELF_ADDRESS => Prim::SELF_ADDRESS,
            P::never => Prim::never,
            P::NEVER => Prim::NEVER,
            P::UNPAIR => Prim::UNPAIR,
            P::VOTING_POWER => Prim::VOTING_POWER,
            P::TOTAL_VOTING_POWER => Prim::TOTAL_VOTING_POWER,
            P::KECCAK => Prim::KECCAK,
            P::SHA3 => Prim::SHA3,
            P::sapling_state => Prim::sapling_state,
            P::sapling_transaction_deprecated => Prim::sapling_transaction_deprecated,
            P::SAPLING_EMPTY_STATE => Prim::SAPLING_EMPTY_STATE,
            P::SAPLING_VERIFY_UPDATE => Prim::SAPLING_VERIFY_UPDATE,
            P::ticket => Prim::ticket,
            P::TICKET_DEPRECATED => Prim::TICKET_DEPRECATED,
            P::READ_TICKET => Prim::READ_TICKET,
            P::SPLIT_TICKET => Prim::SPLIT_TICKET,
            P::JOIN_TICKETS => Prim::JOIN_TICKETS,
            P::GET_AND_UPDATE => Prim::GET_AND_UPDATE,
            P::chest => Prim::chest,
            P::chest_key => Prim::chest_key,
            P::OPEN_CHEST => Prim::OPEN_CHEST,
            P::VIEW => Prim::VIEW,
            P::view => Prim::view,
            P::constant => Prim::constant,
            P::SUB_MUTEZ => Prim::SUB_MUTEZ,
            P::tx_rollup_l2_address => Prim::tx_rollup_l2_address,
            P::MIN_BLOCK_TIME => Prim::MIN_BLOCK_TIME,
            P::sapling_transaction => Prim::sapling_transaction,
            P::EMIT => Prim::EMIT,
            P::Lambda_rec => Prim::Lambda_rec,
            P::LAMBDA_REC => Prim::LAMBDA_REC,
            P::TICKET => Prim::TICKET,
            P::BYTES => Prim::BYTES,
            P::NAT => Prim::NAT,
            // Unstable primitives (they are not part of a released protocol)
            P::Transfer_tokens => Prim::Transfer_tokens,
            P::Set_delegate => Prim::Set_delegate,
            P::Create_contract => Prim::Create_contract,
            P::Emit => Prim::Emit,
            // BLS primitivies
            P::PAIRING_CHECK => Prim::PAIRING_CHECK,
            P::bls12_381_g1 => Prim::bls12_381_g1,
            P::bls12_381_g2 => Prim::bls12_381_g2,
            P::bls12_381_fr => Prim::bls12_381_fr,
            // If you add anything here, see the note about the order above.
        }
    }
}

#[derive(Debug, Clone, PartialEq, Eq, uniffi::Enum)]
pub enum A {
    Special(String),
    Field(String),
    Variable(String),
    Type(String),
}

impl<'a> Into<mir::ast::annotations::Annotation<'a>> for A {
    fn into(self) -> mir::ast::annotations::Annotation<'a> {
        use mir::ast::annotations::Annotation;
        match self {
            A::Special(s) => Annotation::Special(s.into()),
            A::Field(s) => Annotation::Field(s.into()),
            A::Variable(s) => Annotation::Variable(s.into()),
            A::Type(s) => Annotation::Type(s.into()),
        }
    }
}

// fn testons(x: &mir::ast::micheline::Micheline<'_>) -> M {
//     match x {
//         mir::ast::Micheline::Seq(michelines) => {
//             let v = michelines.iter().map(|m| testons(m)).collect();
//             M::Seq(v)
//         }
//         mir::ast::Micheline::String(string) => M::String(string.clone()),
//         mir::ast::Micheline::Int(big_int) => M::Int(big_int.try_into().unwrap()),
//         mir::ast::Micheline::Bytes(items) => M::Bytes(items.to_owned()),
//         mir::ast::Micheline::App(prim, michelines, annotations) => {
//             let v = michelines.iter().map(|m| testons(m)).collect();
//             M::App(todo!(), v, todo!())
//         }
//     }
// }

#[derive(Clone, Copy)]
pub enum OwnedMicheline {
    Int(BigInt),
    String(String),
    Bytes(Vec<u8>),
    App(Prim, Vec<OwnedMicheline>, A), // adjust lifetime/ownership
    Seq(Vec<OwnedMicheline>),
}

#[derive(Debug, Clone, Eq, PartialEq, uniffi::Enum)]
pub enum M {
    Int(u64),
    String(String),
    Bytes(Vec<u8>),
    App(P, Vec<M>, A),
    Seq(Vec<M>),
}

pub struct MichelineArena {
    owned: Vec<OwnedMicheline>,
}

impl MichelineArena {
    pub fn new() -> Self {
        Self { owned: Vec::new() }
    }

    pub fn insert<'a>(&'a mut self, owned: OwnedMicheline) -> mir::ast::Micheline<'a> {
        // Push into arena so it lives as long as self
        self.owned.push(owned);

        // Get a reference to the just-inserted element
        let last = self.owned.last().unwrap();

        // Recurse: build a borrowed Micheline from it
        match last {
            OwnedMicheline::Int(i) => mir::ast::Micheline::Int(i.into()),
            OwnedMicheline::String(s) => mir::ast::Micheline::String(s.clone()),
            OwnedMicheline::Bytes(b) => mir::ast::Micheline::Bytes(b.clone()),
            OwnedMicheline::App(p, args, ann) => {
                // convert children inside arena too
                let borrowed_args: Vec<mir::ast::Micheline<'a>> = args
                    .iter()
                    .map(|child| self.insert(child.clone()))
                    .collect();

                // store children inside arena to keep them alive
                let slice = self
                    .owned
                    .last() // you’d need a proper mechanism here to keep children alive
                    .unwrap();

                mir::ast::Micheline::App(*p, &borrowed_args, todo!("FIX ME"))
            }
            OwnedMicheline::Seq(ms) => {
                let borrowed_seq: Vec<mir::ast::Micheline<'a>> =
                    ms.iter().map(|child| self.insert(child.clone())).collect();
                mir::ast::Micheline::Seq(&borrowed_seq)
            }
        }
    }
}

#[derive(uniffi::Object, Debug)]
pub struct Micheline(pub(crate) Vec<u8>);

#[uniffi::export]
impl Micheline {
    #[doc = "Build a micheline value."]
    #[uniffi::constructor]
    pub fn new(micheline: &str) -> Result<Self, Error> {
        Ok(Self(
            Parser::new()
                .parse(micheline)
                .map_err(|err| Error::Parsing(err.to_string()))?
                .encode(),
        ))
    }

    #[doc = "Build a micheline script."]
    #[uniffi::constructor]
    pub fn script(micheline: &str) -> Result<Self, Error> {
        Ok(Self(
            Parser::new()
                .parse_top_level(micheline)
                .map_err(|err| Error::Parsing(err.to_string()))?
                .encode(),
        ))
    }

    #[doc = "Encode the micheline."]
    pub fn encode(&self) -> Vec<u8> {
        self.0.clone()
    }
}

// PyTest: Micheline.script("parameter unit ; storage unit ; code { CDR ; NIL operation ; PAIR }").encode().hex()

// Micheline in mir::ast::micheline / Prim in mir::lexer / Annotations in mir::ast::annotations
