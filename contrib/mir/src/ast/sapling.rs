// SPDX-FileCopyrightText: 2026 Functori <contact@functori.com>
//
// SPDX-License-Identifier: MIT

//! Binary encoding for Sapling transaction types.
//!
//! Format validated against real octez-client output (Phase -1 PoC).
//!
//! Transaction encoding (from core.ml UTXO.transaction_encoding):
//!   inputs:      list with 4B length prefix, each 352 bytes fixed
//!   outputs:     list with 4B length prefix, each variable
//!   binding_sig: 64 bytes fixed
//!   balance:     int64 big-endian
//!   root:        32 bytes fixed
//!   bound_data:  bytes with 4B length prefix

/// Groth16 proof size: 48 (A, G1) + 96 (B, G2) + 48 (C, G1) = 192 bytes.
/// Fixed by the Groth16 proof system over BLS12-381.
pub const GROTH16_PROOF_SIZE: usize = 192;

/// Sapling note plaintext base size before memo (in encrypted ciphertext payload):
/// 11 (diversifier) + 8 (value) + 32 (rcm) + 4 (memo_size prefix) + 16 (AEAD tag) = 71 bytes.
/// The full payload_enc size is NOTE_PLAINTEXT_BASE_SIZE + memo_size.
pub const NOTE_PLAINTEXT_BASE_SIZE: usize = 71;

/// A Sapling spend input.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct SaplingInput {
    /// Value commitment (32 bytes).
    pub cv: [u8; 32],
    /// Nullifier (32 bytes).
    pub nf: [u8; 32],
    /// Randomized verification key (32 bytes).
    pub rk: [u8; 32],
    /// Groth16 spend proof (192 bytes: A(48) + B(96) + C(48)).
    pub proof: Vec<u8>,
    /// Spend authorization signature (64 bytes).
    pub signature: [u8; 64],
}

/// Sapling ciphertext (encrypted note).
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct SaplingCiphertext {
    /// Value commitment (32 bytes).
    pub cv: [u8; 32],
    /// Ephemeral public key (32 bytes).
    pub epk: [u8; 32],
    /// Encrypted payload (71 + memo_size bytes).
    pub payload_enc: Vec<u8>,
    /// Encryption nonce (24 bytes).
    pub nonce_enc: [u8; 24],
    /// Outgoing ciphertext (80 bytes).
    pub payload_out: [u8; 80],
    /// Outgoing nonce (24 bytes).
    pub nonce_out: [u8; 24],
}

/// A Sapling output.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct SaplingOutput {
    /// Note commitment (32 bytes).
    pub cm: [u8; 32],
    /// Groth16 output proof (192 bytes).
    pub proof: Vec<u8>,
    /// Encrypted ciphertext.
    pub ciphertext: SaplingCiphertext,
}

/// A complete Sapling transaction.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct SaplingTransaction {
    /// Spend inputs.
    pub inputs: Vec<SaplingInput>,
    /// Outputs.
    pub outputs: Vec<SaplingOutput>,
    /// Binding signature (64 bytes).
    pub binding_sig: [u8; 64],
    /// Balance in mutez (negative = shield, positive = unshield, 0 = transfer).
    pub balance: i64,
    /// Merkle root used for this transaction (32 bytes).
    pub root: [u8; 32],
    /// Bound data (packed key_hash for unshield, empty otherwise).
    pub bound_data: Vec<u8>,
    /// Raw bytes of each input (for sighash computation).
    /// Each entry = Data_encoding.Binary of one input (352 bytes).
    pub raw_inputs: Vec<Vec<u8>>,
    /// Raw bytes of each output (for sighash computation).
    /// Each entry = Data_encoding.Binary of one output (variable).
    pub raw_outputs: Vec<Vec<u8>>,
}

/// Errors during Sapling transaction decoding.
#[derive(Debug, Clone)]
pub enum SaplingDecodeError {
    /// Not enough bytes remaining.
    UnexpectedEof {
        /// Bytes needed.
        expected: usize,
        /// Bytes available.
        remaining: usize,
    },
    /// Invalid length prefix.
    InvalidLength(u32),
}

impl std::fmt::Display for SaplingDecodeError {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        match self {
            Self::UnexpectedEof {
                expected,
                remaining,
            } => write!(f, "unexpected EOF: need {expected} bytes, have {remaining}"),
            Self::InvalidLength(n) => write!(f, "invalid length: {n}"),
        }
    }
}

// --- Decoding helpers ---

fn read_fixed<const N: usize>(
    data: &[u8],
    pos: usize,
) -> Result<([u8; N], usize), SaplingDecodeError> {
    if pos + N > data.len() {
        return Err(SaplingDecodeError::UnexpectedEof {
            expected: N,
            remaining: data.len() - pos,
        });
    }
    let mut buf = [0u8; N];
    buf.copy_from_slice(&data[pos..pos + N]);
    Ok((buf, pos + N))
}

fn read_vec(data: &[u8], pos: usize, len: usize) -> Result<(Vec<u8>, usize), SaplingDecodeError> {
    if pos + len > data.len() {
        return Err(SaplingDecodeError::UnexpectedEof {
            expected: len,
            remaining: data.len() - pos,
        });
    }
    Ok((data[pos..pos + len].to_vec(), pos + len))
}

fn read_u32_be(data: &[u8], pos: usize) -> Result<(u32, usize), SaplingDecodeError> {
    let (bytes, pos) = read_fixed::<4>(data, pos)?;
    Ok((u32::from_be_bytes(bytes), pos))
}

fn read_i64_be(data: &[u8], pos: usize) -> Result<(i64, usize), SaplingDecodeError> {
    let (bytes, pos) = read_fixed::<8>(data, pos)?;
    Ok((i64::from_be_bytes(bytes), pos))
}

impl SaplingInput {
    /// Decode a single input. Fixed size: 352 bytes.
    pub fn decode(data: &[u8], pos: usize) -> Result<(Self, usize), SaplingDecodeError> {
        let (cv, pos) = read_fixed::<32>(data, pos)?;
        let (nf, pos) = read_fixed::<32>(data, pos)?;
        let (rk, pos) = read_fixed::<32>(data, pos)?;
        let (proof, pos) = read_vec(data, pos, GROTH16_PROOF_SIZE)?;
        let (signature, pos) = read_fixed::<64>(data, pos)?;
        Ok((
            Self {
                cv,
                nf,
                rk,
                proof,
                signature,
            },
            pos,
        ))
    }
}

impl SaplingCiphertext {
    /// Encode a ciphertext to binary bytes (matching L1's Ciphertext.encoding).
    pub fn encode_to_bytes(ct: &SaplingCiphertext) -> Vec<u8> {
        let mut out = Vec::new();
        out.extend_from_slice(&ct.cv);
        out.extend_from_slice(&ct.epk);
        out.extend_from_slice(&(ct.payload_enc.len() as u32).to_be_bytes());
        out.extend_from_slice(&ct.payload_enc);
        out.extend_from_slice(&ct.nonce_enc);
        out.extend_from_slice(&ct.payload_out);
        out.extend_from_slice(&ct.nonce_out);
        out
    }

    /// Decode a ciphertext. Variable size (depends on memo_size via payload_enc).
    pub fn decode(data: &[u8], pos: usize) -> Result<(Self, usize), SaplingDecodeError> {
        let (cv, pos) = read_fixed::<32>(data, pos)?;
        let (epk, pos) = read_fixed::<32>(data, pos)?;
        let (payload_enc_len, pos) = read_u32_be(data, pos)?;
        let (payload_enc, pos) = read_vec(data, pos, payload_enc_len as usize)?;
        let (nonce_enc, pos) = read_fixed::<24>(data, pos)?;
        let (payload_out, pos) = read_fixed::<80>(data, pos)?;
        let (nonce_out, pos) = read_fixed::<24>(data, pos)?;
        Ok((
            Self {
                cv,
                epk,
                payload_enc,
                nonce_enc,
                payload_out,
                nonce_out,
            },
            pos,
        ))
    }
}

impl SaplingOutput {
    /// Decode a single output. Variable size.
    /// Order: cm(32) + proof(192) + ciphertext(variable).
    pub fn decode(data: &[u8], pos: usize) -> Result<(Self, usize), SaplingDecodeError> {
        let (cm, pos) = read_fixed::<32>(data, pos)?;
        let (proof, pos) = read_vec(data, pos, GROTH16_PROOF_SIZE)?;
        let (ciphertext, pos) = SaplingCiphertext::decode(data, pos)?;
        Ok((
            Self {
                cm,
                proof,
                ciphertext,
            },
            pos,
        ))
    }
}

impl SaplingTransaction {
    /// Decode a complete sapling_transaction from binary bytes.
    /// Format: inputs(4B len + data) + outputs(4B len + data) +
    ///         binding_sig(64) + balance(i64 BE) + root(32) +
    ///         bound_data(4B len + data).
    pub fn decode(data: &[u8]) -> Result<Self, SaplingDecodeError> {
        let mut pos = 0;

        // Inputs (capture raw bytes for sighash)
        let (inputs_len, p) = read_u32_be(data, pos)?;
        pos = p;
        let inputs_end =
            pos.checked_add(inputs_len as usize)
                .ok_or(SaplingDecodeError::UnexpectedEof {
                    expected: 0,
                    remaining: 0,
                })?;
        let mut inputs = Vec::new();
        let mut raw_inputs = Vec::new();
        while pos < inputs_end {
            let input_start = pos;
            let (input, p) = SaplingInput::decode(data, pos)?;
            raw_inputs.push(data[input_start..p].to_vec());
            pos = p;
            inputs.push(input);
        }
        if pos != inputs_end {
            return Err(SaplingDecodeError::InvalidLength(inputs_len));
        }

        // Outputs (capture raw bytes for sighash)
        let (outputs_len, p) = read_u32_be(data, pos)?;
        pos = p;
        let outputs_end =
            pos.checked_add(outputs_len as usize)
                .ok_or(SaplingDecodeError::UnexpectedEof {
                    expected: 0,
                    remaining: 0,
                })?;
        let mut outputs = Vec::new();
        let mut raw_outputs = Vec::new();
        while pos < outputs_end {
            let output_start = pos;
            let (output, p) = SaplingOutput::decode(data, pos)?;
            raw_outputs.push(data[output_start..p].to_vec());
            pos = p;
            outputs.push(output);
        }
        if pos != outputs_end {
            return Err(SaplingDecodeError::InvalidLength(outputs_len));
        }

        // Binding signature
        let (binding_sig, pos) = read_fixed::<64>(data, pos)?;

        // Balance
        let (balance, pos) = read_i64_be(data, pos)?;

        // Root
        let (root, pos) = read_fixed::<32>(data, pos)?;

        // Bound data
        let (bd_len, pos) = read_u32_be(data, pos)?;
        let (bound_data, pos) = read_vec(data, pos, bd_len as usize)?;

        if pos != data.len() {
            return Err(SaplingDecodeError::InvalidLength(pos as u32));
        }

        Ok(Self {
            inputs,
            outputs,
            binding_sig,
            balance,
            root,
            bound_data,
            raw_inputs,
            raw_outputs,
        })
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    // Shield transaction from Phase -1 PoC (0 inputs, 1 output, balance=-100000000)
    const SHIELD_TX_HEX: &str = "00000000000001f33dcbf4f0bf8d7594459c311a4a67d9a7c17f98681bf0a5ad57fa7da86d6f120499e1eb6d8d1fa4273f6fb681e6a606e2c46797d11ca5aa6e34edc922be887aa896b14c16eeef88cb782516226fa3dd3280662f182d1e619caae56c2ad2b613dfa85c4f5d1bf3ebd878e28e354e3d52630f8706e80b7e39aafd1408affd8c3184142800eace989ceeb6df95d93bd7bd0829d18d23b6b918a86f99c72a44aa40ba57fc9deba126e9327f15c3c5f7daaa3e831d16e2d929d7aa2550a1375673174df78d085f14e27c8cfd250c9f0230b57b7706ebc1f13a33b547e656f837a50caa0136b209659ab6322aef3409524b601d5264b7b0fbeb4aa3413e50285a65410ad4ea63c4b15d97c0c817e73f7bee2b30c6b7a6839544ab7bbdb5e0ec78bb44f20000004fa6dd7f716e153b575d20c31de60c9c0c1f82aec1dbaced9a2e7f0057f553c8d78d9372fc7c762139858d29d79499cd5985bde6a03b21d1e8d6a38b879c45f7fe981e2007ab5f9fd297416d0b5598bdc5f30fb3df1143a87ad1a6de37801ed3d911735f288633b6f2aa6a6fa761eec52da02102fb370b238540eb6cd41f334133fcee06cb80f43870f3e937084f97a45dc7ee9c91c85b8d7f3aa6f20ffdecddcb1e7679c2da427ad0e898a0a265cdbe06142e8d7cc18c02665af9150923e4a41bfa317d4db7763b3b54d6db23670de4d16b04b902d6a25b6dce3afc5f910516bd9eeb2a62ca378e5bc9b5039804328f2d872bff6d866e5058234548785dc3d91026f6118a7b83770cf94f4d4ba05c01fffffffffa0a1f00fbc2f4300c01f0b7820d00e3347c8da4ee614674376cbc45359daa54f9b5493e00000000";

    #[test]
    fn encoding_roundtrip() {
        // Decode then re-encode, verify byte-identical output
        let data = hex::decode(SHIELD_TX_HEX).unwrap();
        let tx = SaplingTransaction::decode(&data).unwrap();

        // Re-encode
        let mut out = Vec::new();
        // Inputs list (4B length prefix + raw bytes)
        let inputs_bytes: Vec<u8> = tx.raw_inputs.iter().flatten().copied().collect();
        out.extend_from_slice(&(inputs_bytes.len() as u32).to_be_bytes());
        out.extend_from_slice(&inputs_bytes);
        // Outputs list
        let outputs_bytes: Vec<u8> = tx.raw_outputs.iter().flatten().copied().collect();
        out.extend_from_slice(&(outputs_bytes.len() as u32).to_be_bytes());
        out.extend_from_slice(&outputs_bytes);
        // binding_sig
        out.extend_from_slice(&tx.binding_sig);
        // balance (i64 BE)
        out.extend_from_slice(&tx.balance.to_be_bytes());
        // root
        out.extend_from_slice(&tx.root);
        // bound_data
        out.extend_from_slice(&(tx.bound_data.len() as u32).to_be_bytes());
        out.extend_from_slice(&tx.bound_data);

        assert_eq!(out, data, "Encoding roundtrip mismatch");
    }

    #[test]
    fn decode_shield_transaction() {
        let data = hex::decode(SHIELD_TX_HEX).unwrap();
        let tx = SaplingTransaction::decode(&data).unwrap();
        assert_eq!(tx.inputs.len(), 0);
        assert_eq!(tx.outputs.len(), 1);
        assert_eq!(tx.balance, -100_000_000);
        assert_eq!(tx.bound_data.len(), 0);
        assert_eq!(tx.outputs[0].ciphertext.payload_enc.len(), 79); // 71 + memo_size(8)
    }
}
