use blsttc::G1Affine;
use rlp::{DecoderError, RlpDecodable, RlpEncodable};
use tezos_ethereum::rlp_helpers;

pub const G1_COMPRESSED_SIZE: usize = 48;

pub struct TpkeCombinator {
    shares: Vec<LazyShare>,
    threshold: usize,
    indices: Vec<usize>,
}

pub enum LazyShare {
    Raw(TpkeDecryptionShare),
    Valid((u8, G1Affine)),
    Invalid,
}

#[derive(Debug, Default, RlpDecodable, RlpEncodable)]
pub struct TpkeDecryptionShares(pub Vec<TpkeDecryptionShare>);

#[derive(Debug)]
pub struct TpkeDecryptionShare {
    pub key_holder_id: u8,
    pub raw_bytes: [u8; G1_COMPRESSED_SIZE],
}

impl TpkeCombinator {
    pub fn new(shares: TpkeDecryptionShares, threshold: usize) -> Self {
        Self {
            shares: shares.0.into_iter().map(LazyShare::Raw).collect(),
            threshold,
            indices: (0..threshold).collect(),
        }
    }

    pub fn next(&mut self) -> Option<Vec<(u8, G1Affine)>> {
        let n = self.shares.len();
        let k = self.threshold;

        if k > n {
            return None;
        }

        let mut subset: Vec<(u8, G1Affine)> = Vec::with_capacity(k);
        for idx in self.indices.iter() {
            if let Some(dsh) = self.shares[*idx].evaluate() {
                subset.push(dsh)
            } else {
                break;
            }
        }

        return Some(subset);

        let mut i = k - 1;
        while i > 0 && self.indices[i] == n - k + i {
            i -= 1;
        }

        if self.indices[0] == n - k {
            return None;
        }

        self.indices[i] += 1;
        for j in i + 1..k {
            self.indices[j] = self.indices[j - 1] + 1;
        }

        if subset.len() == k {
            Some(subset)
        } else {
            self.next()
        }
    }
}

impl LazyShare {
    pub fn evaluate(&mut self) -> Option<(u8, G1Affine)> {
        *self = match self {
            LazyShare::Raw(dsh) => match dsh.parse_checked() {
                Some(res) => LazyShare::Valid(res),
                None => LazyShare::Invalid,
            },
            LazyShare::Valid(dsh) => return Some(dsh.clone()),
            LazyShare::Invalid => return None,
        };
        self.evaluate()
    }
}

impl TpkeDecryptionShares {
    pub fn with_capacity(capacity: usize) -> Self {
        Self(Vec::with_capacity(capacity))
    }

    pub fn push(&mut self, key_holder_id: u8, raw_bytes: [u8; G1_COMPRESSED_SIZE]) {
        self.0.push(TpkeDecryptionShare {
            key_holder_id,
            raw_bytes,
        });
    }
}

impl TpkeDecryptionShare {
    pub fn parse_checked(&self) -> Option<(u8, G1Affine)> {
        G1Affine::from_compressed(&self.raw_bytes)
            .map(|elt| (self.key_holder_id, elt))
            .into()
    }
}

impl rlp::Encodable for TpkeDecryptionShare {
    fn rlp_append(&self, stream: &mut rlp::RlpStream) {
        stream.begin_list(2);
        stream.append(&self.key_holder_id);
        stream.append_iter(self.raw_bytes);
    }
}

impl rlp::Decodable for TpkeDecryptionShare {
    fn decode(decoder: &rlp::Rlp) -> Result<Self, rlp::DecoderError> {
        if !decoder.is_list() {
            return Err(DecoderError::RlpExpectedToBeList);
        }
        if decoder.item_count()? != 2 {
            return Err(DecoderError::RlpIncorrectListLen);
        }
        let key_holder_id: u8 = decoder.at(0)?.as_val()?;
        let raw_bytes = rlp_helpers::decode_fixed_byte_array(&decoder.at(1)?)?;
        Ok(TpkeDecryptionShare {
            key_holder_id,
            raw_bytes,
        })
    }
}

#[cfg(test)]
mod tests {}
