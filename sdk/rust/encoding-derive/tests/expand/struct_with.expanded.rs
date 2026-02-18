use tezos_data_encoding_derive::{BinWriter, HasEncoding, NomReader};
mod u32_custom {
    pub fn bin_write(
        value: &u32,
        out: &mut Vec<u8>,
    ) -> tezos_data_encoding::enc::BinResult {
        let _ = value;
        let _ = out;
        Ok(())
    }
    pub fn nom_read(input: &[u8]) -> tezos_data_encoding::nom::NomResult<u32> {
        Ok((input, 0))
    }
}
struct S {
    #[encoding(with = "u32_custom")]
    value: u32,
    other: u8,
}
impl tezos_data_encoding::encoding::HasEncoding for S {
    fn encoding() -> tezos_data_encoding::encoding::Encoding {
        tezos_data_encoding::encoding::Encoding::Obj(
            "S",
            <[_]>::into_vec(
                ::alloc::boxed::box_new([
                    tezos_data_encoding::encoding::Field::new(
                        "value",
                        tezos_data_encoding::encoding::Encoding::Custom,
                    ),
                    tezos_data_encoding::encoding::Field::new(
                        "other",
                        tezos_data_encoding::encoding::Encoding::Uint8,
                    ),
                ]),
            ),
        )
    }
}
#[allow(unused_parens)]
#[allow(clippy::unnecessary_cast)]
#[allow(clippy::redundant_closure_call)]
impl<'_a> tezos_data_encoding::nom::NomReader<'_a> for S {
    fn nom_read(bytes: &'_a [u8]) -> tezos_data_encoding::nom::NomResult<'_a, Self> {
        nom::combinator::map(
            nom::sequence::tuple((
                tezos_data_encoding::nom::field("S::value", u32_custom::nom_read),
                tezos_data_encoding::nom::field("S::other", nom::number::complete::u8),
            )),
            |(value, other)| S { value, other },
        )(bytes)
    }
}
#[allow(unused_parens)]
#[allow(clippy::unnecessary_cast)]
#[allow(clippy::redundant_closure_call)]
impl tezos_data_encoding::enc::BinWriter for S {
    fn bin_write(&self, out: &mut Vec<u8>) -> tezos_data_encoding::enc::BinResult {
        (|data: &Self, out: &mut Vec<u8>| {
            tezos_data_encoding::enc::field(
                "S::value",
                u32_custom::bin_write,
            )(&data.value, out)?;
            tezos_data_encoding::enc::field(
                "S::other",
                tezos_data_encoding::enc::u8,
            )(&data.other, out)?;
            Ok(())
        })(self, out)
    }
}
