use nom::{bytes::complete::take, combinator::map};
use primitive_types::{H256, U256};
use tezos_data_encoding::enc as tezos_enc;
use tezos_data_encoding::nom as tezos_nom;
use tezos_data_encoding::{
    enc::{BinResult, BinWriter},
    nom::{NomError, NomReader, NomResult},
};

#[derive(PartialEq, Debug)]
pub struct BlockNumber(pub U256);
impl BinWriter for BlockNumber {
    fn bin_write(&self, data: &mut Vec<u8>) -> BinResult {
        //TODO This should be addressed as part of the #8020 issue
        let number = if self.0 > U256::from(u32::MAX) {
            u32::MAX
        } else {
            self.0.as_u32()
        };
        tezos_enc::u32(&number, data)
    }
}

impl NomReader<'_> for BlockNumber {
    fn nom_read(bytes: &[u8]) -> NomResult<Self> {
        let (bytes, number) = nom::number::complete::be_u32(bytes)?;
        Ok((bytes, BlockNumber(U256::from(number))))
    }
}

#[derive(PartialEq, Debug)]
pub struct OperationHash(pub H256);

impl NomReader<'_> for OperationHash {
    fn nom_read(bytes: &[u8]) -> NomResult<'_, Self> {
        let (remaining, hash) =
            map(take::<usize, &[u8], NomError>(32_usize), H256::from_slice)(bytes)?;
        Ok((remaining, OperationHash(hash)))
    }
}

impl BinWriter for OperationHash {
    fn bin_write(&self, data: &mut Vec<u8>) -> BinResult {
        tezos_enc::put_bytes(&self.0.to_fixed_bytes(), data);
        Ok(())
    }
}

impl From<H256> for OperationHash {
    fn from(hash: H256) -> Self {
        Self(hash)
    }
}

impl From<OperationHash> for H256 {
    fn from(hash: OperationHash) -> Self {
        hash.0
    }
}
#[derive(PartialEq, Debug)]
pub struct BlockHash(pub H256);
impl NomReader<'_> for BlockHash {
    fn nom_read(bytes: &[u8]) -> NomResult<'_, Self> {
        let (remaining, hash) =
            map(take::<usize, &[u8], NomError>(32_usize), H256::from_slice)(bytes)?;
        Ok((remaining, BlockHash(hash)))
    }
}

impl BinWriter for BlockHash {
    fn bin_write(&self, data: &mut Vec<u8>) -> BinResult {
        tezos_enc::put_bytes(&self.0.to_fixed_bytes(), data);
        Ok(())
    }
}

impl From<H256> for BlockHash {
    fn from(hash: H256) -> Self {
        Self(hash)
    }
}
impl From<BlockHash> for H256 {
    fn from(hash: BlockHash) -> Self {
        hash.0
    }
}

// PlaceHolder Type for temporary unused fields
#[derive(PartialEq, Debug, Clone)]
pub struct Empty;

impl BinWriter for Empty {
    fn bin_write(&self, _: &mut Vec<u8>) -> BinResult {
        Ok(())
    }
}

impl NomReader<'_> for Empty {
    fn nom_read(input: &'_ [u8]) -> NomResult<'_, Self> {
        Ok((input, Self))
    }
}

// PlaceHolder Type for temporary unused fields that encode as vectors
#[derive(PartialEq, Debug)]
pub struct VecEmpty;

impl BinWriter for VecEmpty {
    fn bin_write(&self, output: &mut Vec<u8>) -> BinResult {
        tezos_enc::u32(&0, output)
    }
}
impl NomReader<'_> for VecEmpty {
    fn nom_read(input: &'_ [u8]) -> NomResult<'_, Self> {
        // We expect an empty vector, so we just consume the size of the vector
        let (input, _) = tezos_nom::size(input)?;
        Ok((input, Self))
    }
}
