// SPDX-FileCopyrightText: 2025 Nomadic Labs <contact@nomadic-labs.com>
// SPDX-License-Identifier: MIT

use tezos_data_encoding::{enc::BinWriter, nom::NomReader};

#[test]
pub fn test_macro_expansion() {
    // By default, this test fails if at least one expanded file is
    // missing or wrong. To generate or regenerate all expanded files,
    // call `MACROTEST=overwrite cargo test`.

    let macrotest_env_variable = "MACROTEST";
    let overwrite = "overwrite";

    match std::env::var_os(macrotest_env_variable) {
        None => macrotest::expand_without_refresh("tests/expand/*.rs"),
        Some(ref v) if v == overwrite => macrotest::expand("tests/expand/*.rs"),
        Some(v) => panic!(
            "Unrecognized value for environment variable {macrotest_env_variable:?}, expected {overwrite:?} got {v:?}"
        ),
    }
}

pub fn check_roundtrip<T: std::fmt::Debug + PartialEq + BinWriter + for<'a> NomReader<'a>>(t: T) {
    let mut serialized = vec![];
    t.bin_write(&mut serialized)
        .expect("serialization should succeed");
    let (remaining_input, deserialized) =
        T::nom_read(&serialized).expect("deserialization should succeed");
    assert!(remaining_input.is_empty());
    assert_eq!(t, deserialized)
}

pub fn check_serialization<T: BinWriter>(t: T, expected: &[u8]) {
    let mut serialized = vec![];
    t.bin_write(&mut serialized)
        .expect("serialization should succeed");
    assert_eq!(serialized, expected)
}

mod doc_example {
    use super::*;

    #[derive(Debug, PartialEq, BinWriter, NomReader)]
    struct S {
        a: i32,
        b: Option<Vec<bool>>,
    }

    #[test]
    fn test_roundtrip() {
        check_roundtrip(S {
            a: -42,
            b: Some(vec![true, false, false]),
        })
    }
}

mod enum_implicit_tags {
    use super::*;

    #[derive(Debug, PartialEq, BinWriter, NomReader)]
    enum E {
        A,
        B,
    }

    #[test]
    fn test_roundtrip() {
        check_roundtrip(E::A);
        check_roundtrip(E::B);
        check_serialization(E::A, &[0]);
        check_serialization(E::B, &[1])
    }
}

mod enum_explicit_tags {
    use super::*;

    #[derive(Debug, PartialEq, BinWriter, NomReader)]
    enum E {
        #[encoding(tag = 4)]
        A,
        #[encoding(tag = 12)]
        B,
    }

    #[test]
    fn test_roundtrip() {
        check_roundtrip(E::A);
        check_roundtrip(E::B);
        check_serialization(E::A, &[4]);
        check_serialization(E::B, &[12])
    }
}

mod enum_large_tags {
    use super::*;

    #[derive(Debug, PartialEq, BinWriter, NomReader)]
    #[encoding(tags = "u16")]
    enum E {
        #[encoding(tag = 256)]
        A,
        #[encoding(tag = 257)]
        B,
        #[encoding(tag = 10)]
        C,
    }

    #[test]
    fn test_roundtrip() {
        check_roundtrip(E::A);
        check_roundtrip(E::B);
        check_roundtrip(E::C);
        check_serialization(E::A, &[1, 0]);
        check_serialization(E::B, &[1, 1]);
        check_serialization(E::C, &[0, 10])
    }
}

mod struct_unit {
    use super::*;

    #[derive(Debug, PartialEq, BinWriter, NomReader)]
    struct Unit {
        unit: (),
    }

    #[test]
    fn test_roundtrip() {
        check_roundtrip(Unit { unit: () });
        check_serialization(Unit { unit: () }, &[])
    }
}

mod struct_dynamic {
    use super::*;

    #[derive(Debug, PartialEq, BinWriter, NomReader)]
    struct Bytes {
        bytes: Vec<u8>,
    }

    #[derive(Debug, PartialEq, BinWriter, NomReader)]
    #[encoding(dynamic)]
    struct DynBytes {
        bytes: Vec<u8>,
    }

    #[test]
    fn test_roundtrip() {
        check_roundtrip(Bytes {
            bytes: vec![1, 2, 3],
        });
        check_roundtrip(DynBytes {
            bytes: vec![1, 2, 3],
        });
        check_serialization(
            Bytes {
                bytes: vec![1, 2, 3],
            },
            &[1, 2, 3],
        );
        check_serialization(
            DynBytes {
                bytes: vec![1, 2, 3],
            },
            &[0, 0, 0, 3, 1, 2, 3],
        )
    }
}

mod struct_bytes_twice {
    use super::*;

    #[derive(Debug, PartialEq, BinWriter, NomReader)]
    struct S {
        #[encoding(dynamic, list)]
        bytes_1: Vec<u8>,
        bytes_2: Vec<u8>,
    }

    #[test]
    fn test_roundtrip() {
        check_roundtrip(S {
            bytes_1: vec![1, 2, 3],
            bytes_2: vec![2, 3, 4],
        });
        check_serialization(
            S {
                bytes_1: vec![1, 2, 3],
                bytes_2: vec![2, 3, 4],
            },
            &[0, 0, 0, 3, 1, 2, 3, 2, 3, 4],
        )
    }
}

mod custom_serde {
    use super::*;
    use tezos_data_encoding::{enc::BinResult, nom::NomResult};

    fn write_plus_one(value: &u32, out: &mut Vec<u8>) -> BinResult {
        let transformed = value.wrapping_add(1);
        out.extend_from_slice(&transformed.to_be_bytes());
        Ok(())
    }

    fn read_minus_one(input: &[u8]) -> NomResult<u32> {
        use nom::number::{complete::u32, Endianness};
        let (rest, raw) = u32(Endianness::Big)(input)?;
        Ok((rest, raw.wrapping_sub(1)))
    }

    #[derive(Debug, PartialEq, BinWriter, NomReader)]
    struct S {
        #[encoding(bin_write_with = "write_plus_one", nom_read_with = "read_minus_one")]
        value: u32,
        other: u8,
    }

    #[test]
    fn test_roundtrip() {
        check_roundtrip(S {
            value: 42,
            other: 7,
        });
    }

    #[test]
    fn test_serialization() {
        // value=42 should be serialized as 43 (42+1) big-endian
        check_serialization(
            S {
                value: 42,
                other: 7,
            },
            &[0, 0, 0, 43, 7],
        );
    }
}

mod custom_serde_with {
    use super::*;

    mod u32_plus_one {
        pub fn bin_write(value: &u32, out: &mut Vec<u8>) -> tezos_data_encoding::enc::BinResult {
            let transformed = value.wrapping_add(1);
            out.extend_from_slice(&transformed.to_be_bytes());
            Ok(())
        }

        pub fn nom_read(input: &[u8]) -> tezos_data_encoding::nom::NomResult<u32> {
            let (rest, raw) = nom::number::complete::u32::<_, tezos_data_encoding::nom::NomError>(
                nom::number::Endianness::Big,
            )(input)?;
            Ok((rest, raw.wrapping_sub(1)))
        }
    }

    #[derive(Debug, PartialEq, BinWriter, NomReader)]
    struct S {
        #[encoding(with = "u32_plus_one")]
        value: u32,
        other: u8,
    }

    #[test]
    fn test_roundtrip() {
        check_roundtrip(S {
            value: 42,
            other: 7,
        });
    }

    #[test]
    fn test_serialization() {
        // Same behavior as custom_serde: value=42 serialized as 43
        check_serialization(
            S {
                value: 42,
                other: 7,
            },
            &[0, 0, 0, 43, 7],
        );
    }
}

mod conv_attribute {
    use super::*;
    use tezos_data_encoding::enc;

    /// Intermediate type that doubles a u16 on the wire.
    /// Wire value = field value * 2.
    struct Doubled(u16);

    impl BinWriter for Doubled {
        fn bin_write(&self, out: &mut Vec<u8>) -> enc::BinResult {
            self.0.bin_write(out)
        }
    }

    impl<'a> NomReader<'a> for Doubled {
        fn nom_read(input: &'a [u8]) -> tezos_data_encoding::nom::NomResult<'a, Self> {
            let (rest, v) = nom::number::complete::u16::<_, tezos_data_encoding::nom::NomError>(
                nom::number::Endianness::Big,
            )(input)?;
            Ok((rest, Doubled(v)))
        }
    }

    impl From<Doubled> for u16 {
        fn from(d: Doubled) -> u16 {
            d.0 / 2
        }
    }

    impl From<&u16> for Doubled {
        fn from(v: &u16) -> Doubled {
            Doubled(v * 2)
        }
    }

    #[derive(Debug, PartialEq, BinWriter, NomReader)]
    struct ConvStruct {
        #[encoding(conv = "Doubled")]
        value: u16,
        other: u8,
    }

    #[derive(Debug, PartialEq, NomReader)]
    struct FromStruct {
        #[encoding(from = "Doubled")]
        value: u16,
        other: u8,
    }

    #[derive(Debug, PartialEq, BinWriter)]
    struct IntoStruct {
        #[encoding(into = "Doubled")]
        value: u16,
        other: u8,
    }

    #[test]
    fn test_conv_roundtrip() {
        check_roundtrip(ConvStruct {
            value: 21,
            other: 7,
        });
    }

    #[test]
    fn test_conv_serialization() {
        // value=21 should be serialized as Doubled(42), i.e. 42 as big-endian u16
        check_serialization(
            ConvStruct {
                value: 21,
                other: 7,
            },
            &[0, 42, 7],
        );
    }

    #[test]
    fn test_from_deserialization() {
        // Wire bytes: Doubled(42) as u16 big-endian + other=7
        let bytes = [0u8, 42, 7];
        let (remaining, s) = FromStruct::nom_read(&bytes).expect("deserialization should succeed");
        assert!(remaining.is_empty());
        assert_eq!(s.value, 21);
        assert_eq!(s.other, 7);
    }

    #[test]
    fn test_into_serialization() {
        // value=21 should be serialized as Doubled(42), i.e. 42 as big-endian u16
        check_serialization(
            IntoStruct {
                value: 21,
                other: 7,
            },
            &[0, 42, 7],
        );
    }
}

mod try_conv_attribute {
    use super::*;
    use tezos_data_encoding::enc;

    /// Intermediate type: wraps a u16 but only converts to u16 if even.
    struct EvenU16(u16);

    impl BinWriter for EvenU16 {
        fn bin_write(&self, out: &mut Vec<u8>) -> enc::BinResult {
            self.0.bin_write(out)
        }
    }

    impl<'a> NomReader<'a> for EvenU16 {
        fn nom_read(input: &'a [u8]) -> tezos_data_encoding::nom::NomResult<'a, Self> {
            let (rest, v) = nom::number::complete::u16::<_, tezos_data_encoding::nom::NomError>(
                nom::number::Endianness::Big,
            )(input)?;
            Ok((rest, EvenU16(v)))
        }
    }

    impl TryFrom<EvenU16> for u16 {
        type Error = String;
        fn try_from(e: EvenU16) -> Result<u16, String> {
            if e.0 % 2 == 0 {
                Ok(e.0)
            } else {
                Err(format!("odd value: {}", e.0))
            }
        }
    }

    impl From<&u16> for EvenU16 {
        fn from(v: &u16) -> Self {
            EvenU16(*v)
        }
    }

    #[derive(Debug, PartialEq, BinWriter, NomReader)]
    struct TryConvStruct {
        #[encoding(try_conv = "EvenU16")]
        value: u16,
        other: u8,
    }

    #[derive(Debug, PartialEq, NomReader)]
    struct TryFromStruct {
        #[encoding(try_from = "EvenU16")]
        value: u16,
        other: u8,
    }

    #[test]
    fn test_try_conv_roundtrip() {
        // Even value: roundtrip succeeds
        check_roundtrip(TryConvStruct {
            value: 42,
            other: 7,
        });
    }

    #[test]
    fn test_try_conv_serialization() {
        // value=42 should be serialized as EvenU16(42), i.e. 42 as big-endian u16
        check_serialization(
            TryConvStruct {
                value: 42,
                other: 7,
            },
            &[0, 42, 7],
        );
    }

    #[test]
    fn test_try_from_deserialization_success() {
        // Wire bytes: EvenU16(42) as u16 big-endian + other=7
        let bytes = [0u8, 42, 7];
        let (remaining, s) =
            TryFromStruct::nom_read(&bytes).expect("deserialization should succeed");
        assert!(remaining.is_empty());
        assert_eq!(s.value, 42);
        assert_eq!(s.other, 7);
    }

    #[test]
    fn test_try_from_deserialization_failure() {
        // Wire bytes: EvenU16(43) — odd, conversion should fail
        let bytes = [0u8, 43, 7];
        let result = TryFromStruct::nom_read(&bytes);
        assert!(matches!(result, Err(nom::Err::Failure(_))));
    }
}
