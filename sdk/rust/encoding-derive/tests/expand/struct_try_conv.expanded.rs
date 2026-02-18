use tezos_data_encoding_derive::{BinWriter, HasEncoding, NomReader};
struct Intermediate(u16);
struct S {
    #[encoding(try_conv = "Intermediate")]
    value: u16,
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
impl<'_a> tezos_data_encoding::nom::NomReader<'_a> for S
where
    Intermediate: for<'a> tezos_data_encoding::nom::NomReader<'a>,
    u16: TryFrom<Intermediate>,
    <u16 as TryFrom<Intermediate>>::Error: core::fmt::Display,
{
    fn nom_read(bytes: &'_a [u8]) -> tezos_data_encoding::nom::NomResult<'_a, Self> {
        nom::combinator::map(
            nom::sequence::tuple((
                tezos_data_encoding::nom::field(
                    "S::value",
                    |input| {
                        let (remaining, intermediate) = <Intermediate as tezos_data_encoding::nom::NomReader>::nom_read(
                            input,
                        )?;
                        let value = <Intermediate as TryInto<
                            u16,
                        >>::try_into(intermediate)
                            .map_err(|e| nom::Err::Failure(
                                tezos_data_encoding::nom::NomError::conversion(
                                    input,
                                    e.to_string(),
                                ),
                            ))?;
                        Ok((remaining, value))
                    },
                ),
                tezos_data_encoding::nom::field("S::other", nom::number::complete::u8),
            )),
            |(value, other)| S { value, other },
        )(bytes)
    }
}
#[allow(unused_parens)]
#[allow(clippy::unnecessary_cast)]
#[allow(clippy::redundant_closure_call)]
impl tezos_data_encoding::enc::BinWriter for S
where
    Intermediate: tezos_data_encoding::enc::BinWriter,
    for<'__a> Intermediate: From<&'__a u16>,
{
    fn bin_write(&self, out: &mut Vec<u8>) -> tezos_data_encoding::enc::BinResult {
        (|data: &Self, out: &mut Vec<u8>| {
            tezos_data_encoding::enc::field(
                "S::value",
                |field, out: &mut Vec<u8>| <Intermediate>::from(field).bin_write(out),
            )(&data.value, out)?;
            tezos_data_encoding::enc::field(
                "S::other",
                tezos_data_encoding::enc::u8,
            )(&data.other, out)?;
            Ok(())
        })(self, out)
    }
}
