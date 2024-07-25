use std::cmp::Ordering;
use std::ops::{Add, Div, Mul, Sub};

use crypto_bigint::{Encoding, Integer, NonZero, U8192};
use serde::ser::SerializeStruct;
use serde::{Serialize, Serializer};

use crate::z::EuclideanDivResult;

/// Signed integer with range (-2^8192, 2^8192)
/// Does not check for overflows!
#[derive(Debug, Clone, PartialEq)]
pub struct Bignum {
    pub positive: bool,
    pub uint: U8192,
}

impl Serialize for Bignum {
    fn serialize<S>(&self, serializer: S) -> Result<S::Ok, S::Error>
    where
        S: Serializer,
    {
        // Use a Serde struct serializer to serialize the Bignum struct
        let mut state = serializer.serialize_struct("Bignum", 2)?;
        state.serialize_field("positive", &self.positive)?;

        // Serialize the uint field as a byte array
        let uint_bytes = self.uint.to_be_bytes();
        state.serialize_field("uint", &uint_bytes[..])?;

        state.end()
    }
}

impl crate::z::Z for Bignum {
    fn zero() -> Self {
        Bignum {
            positive: true,
            uint: U8192::ZERO.clone(),
        }
    }

    fn default() -> Self {
        Bignum {
            positive: true,
            uint: U8192::ZERO.clone(),
        }
    }

    fn from(n: u64) -> Self {
        Bignum {
            positive: true,
            uint: <U8192 as From<_>>::from(n),
        }
    }

    fn from_string(s: &str, base: u64) -> Self {
        todo!()
    }

    fn from_i64(i: i64) -> Self {
        todo!()
    }

    // TODO handle sign
    fn from_bytes_be(b: Vec<u8>, positive: bool) -> Self {
        let mut padded = [0u8; 1024];
        let length = b.len();
        if length <= 1024 {
            padded[1024 - length..].copy_from_slice(&b);
        } else {
            panic!("Input vector is too large");
        }

        let res = Bignum {
            positive,
            uint: U8192::from_be_bytes(padded),
        };
        res
    }

    // TODO handle sign
    fn to_bytes_be(&self) -> (Vec<u8>, bool) {
        (U8192::to_be_bytes(&self.uint).into(), self.positive)
    }

    fn eq_abs(&self, rhs: &Self) -> bool {
        U8192::eq(&self.uint, &rhs.uint)
    }

    fn less_than_abs(&self, rhs: &Self) -> bool {
        U8192::cmp(&self.uint, &rhs.uint).is_lt()
    }

    fn less_than(&self, rhs: &Self) -> bool {
        let both_positive = self.positive && rhs.positive;
        let both_negative = !self.positive && !rhs.positive;
        let self_negative_rhs_positive = !self.positive && rhs.positive;
        let less_than_abs = self.less_than_abs(&rhs);

        let result_if_both_positive = both_positive && less_than_abs;
        let result_if_both_negative = both_negative && !less_than_abs;
        let result_if_self_negative_rhs_positive = self_negative_rhs_positive;

        result_if_both_positive | result_if_both_negative | result_if_self_negative_rhs_positive
    }

    fn add(&self, rhs: &Self) -> Self {
        let mut res = Self::zero();
        // TODO use subtle crate for booleans, or use u32
        match (self.positive, rhs.positive, self.less_than_abs(&rhs)) {
            (true, true, _) => {
                res.uint = <U8192 as Add>::add(self.uint, rhs.uint);
                res.positive = true;
            }
            (false, false, _) => {
                res.uint = <U8192 as Add>::add(self.uint, rhs.uint);
                res.positive = false;
            }
            (true, false, true) => {
                res.uint = <U8192 as Sub>::sub(rhs.uint, self.uint);
                res.positive = false;
            }
            (true, false, false) => {
                res.uint = <U8192 as Sub>::sub(self.uint, rhs.uint);
                res.positive = true;
            }
            (false, true, true) => {
                res.uint = <U8192 as Sub>::sub(rhs.uint, self.uint);
                res.positive = true;
            }
            (false, true, false) => {
                res.uint = <U8192 as Sub>::sub(self.uint, rhs.uint);
                res.positive = false;
            }
        }
        res
    }

    fn sub(&self, rhs: &Self) -> Self {
        self.add(&rhs.neg())
    }

    fn mul(&self, rhs: &Self) -> Self {
        let mut res = Self::zero();
        res.uint = <U8192 as Mul>::mul(self.uint, rhs.uint);
        res.positive = self.positive == rhs.positive;
        res
    }

    fn sqr(&self) -> Self {
        Bignum {
            positive: true,
            uint: self.uint.square_wide().0,
        }
    }

    fn neg(&self) -> Self {
        Bignum {
            positive: !self.positive,
            uint: self.uint.clone(),
        }
    }

    fn divide_by_2_exact(&mut self) {
        self.uint >>= 1u32;
    }

    fn divide_by_4(&mut self) {
        self.uint >>= 2u32;
    }

    fn is_odd(&self) -> bool {
        crypto_bigint::Uint::is_odd(&self.uint).into()
    }

    fn euclidean_div_ceil(&self, other: &Self) -> EuclideanDivResult<Self>
    where
        Self: Sized,
    {
        let divisor = NonZero::new(other.uint).unwrap();
        let (mut q, mut r) = U8192::div_rem(&self.uint, &divisor);

        // Check the signs of self and other to determine if we need to adjust the quotient
        let a_positive = self.positive;
        let b_positive = other.positive;

        if r != U8192::ZERO && (a_positive == b_positive) {
            q = q + U8192::ONE;
        }

        // Adjust remainder to have the opposite sign of the divisor
        if r != U8192::ZERO {
            r = if b_positive {
                r - other.uint
            } else {
                r + other.uint
            };
        }

        let quotient = Bignum {
            positive: a_positive,
            uint: q,
        };

        let remainder = Bignum {
            positive: !b_positive,
            uint: r,
        };

        EuclideanDivResult {
            quotient,
            remainder,
        }
    }

    fn oppose(&mut self) {
        todo!()
    }

    fn is_positive(&self) -> bool {
        self.positive
    }

    fn root(&self, n: u32) -> Self {
        todo!()
    }

    fn gcd(&self, other: &Self) -> Self {
        Bignum {
            positive: true,
            uint: U8192::gcd(&self.uint, &other.uint).unwrap(),
        }
    }

    fn extended_gcd(&self, other: &Self) -> (Self, Self, Self)
    where
        Self: Sized,
    {
        let zero = <Bignum as crate::z::Z>::from(0);
        let one = <Bignum as crate::z::Z>::from(1);

        let mut tmp = zero.clone();
        let mut s = zero.clone();
        let mut old_s = one.clone();
        let mut r = other.clone();
        let mut old_r = self.clone();

        while !r.eq_abs(&zero) {
            let EuclideanDivResult { quotient, .. } = old_r.euclidean_div_ceil(&r);

            tmp = r.clone();
            s = old_r.sub(&(quotient.mul(&r)));
            old_s = tmp;

            tmp = s.clone();
            s = old_s.sub(&(quotient.mul(&s)));
            old_s = tmp;
        }

        let bezout_t = if !other.eq_abs(&zero) {
            old_r
                .sub(&old_s.mul(self))
                .euclidean_div_ceil(other)
                .quotient
        } else {
            zero.clone()
        };

        let gcd = old_r;

        println!("gcd({:?},{:?})={:?}", self, other, gcd);
        //assert_eq!(gcd, (self.gcd(other)));
        (gcd, old_s, bezout_t)
    }

    fn divide_exact(&self, other: &Self) -> Self {
        Bignum {
            positive: true,
            uint: U8192::checked_div(&self.uint, &other.uint).unwrap(),
        }
    }

    fn divides(&self, other: &Self) -> bool {
        todo!()
    }

    // TODO support sign
    fn add_mod(&self, other: &Self, modulo: &Self) -> Self {
        assert!(self.is_positive() && other.is_positive());
        Bignum {
            positive: true,
            uint: U8192::add_mod(&self.uint, &other.uint, &modulo.uint),
        }
    }

    // TODO support sign
    fn sub_mod(&self, other: &Self, modulo: &Self) -> Self {
        assert!(self.is_positive() && other.is_positive());
        Bignum {
            positive: true,
            uint: U8192::sub_mod(&self.uint, &other.uint, &modulo.uint),
        }
    }

    fn take_mod(&self, modulo: &Self) -> Self {
        Bignum {
            positive: true,
            uint: U8192::add_mod(&self.uint, &U8192::ZERO, &modulo.uint),
        }
    }

    fn mul_mod(&self, other: &Self, modulo: &Self) -> Self {
        assert!(self.is_positive() && other.is_positive());
        Bignum {
            positive: true,
            uint: U8192::mul(self.uint, &other.uint),
        }
        .take_mod(&modulo)
    }

    fn set_sign(&mut self, positive: bool) {
        todo!()
    }

    fn div_floor(&self, other: &Self) -> Self {
        todo!()
    }

    fn bit_size(&self) -> u64 {
        U8192::bits(&self.uint).into()
    }

    fn get_bit(&self, index: u64) -> bool {
        U8192::bit(&self.uint, index as u32).into()
    }

    fn sqrt(&self) -> Self {
        Bignum {
            positive: self.positive,
            uint: U8192::checked_sqrt(&self.uint).unwrap(),
        }
    }

    fn next_prime(&self) -> Self {
        todo!()
    }

    fn kronecker(&self, other: &Self) -> i32 {
        todo!()
    }

    fn invert_mod(&self, modulo: &Self) -> Option<Self>
    where
        Self: Sized,
    {
        let res: Option<U8192> = U8192::inv_mod(&self.uint, &modulo.uint).into();
        res.map(|uint| Bignum {
            positive: self.positive,
            uint,
        })
    }

    fn compare(&self, other: &Self) -> Ordering {
        U8192::cmp(&self.uint, &other.uint)
    }

    fn sqrt_mod_prime(&self, prime: &Self) -> Option<Self>
    where
        Self: Sized,
    {
        todo!()
    }

    fn abs(&self) -> Self {
        todo!()
    }

    fn rem_trunc_inplace(&mut self, other: &Self) {
        let other_non_zero = NonZero::new(other.uint).expect("Non-zero value expected");
        self.uint %= other_non_zero;
        /*let divisor = NonZero::new(other.uint).unwrap();
        let (q, _) = U8192::div_rem(&self.uint, &divisor);

        let quotient_bignum = Bignum {
            positive: self.positive == other.positive,
            uint: q,
        };

        // Remainder = Dividend - (Quotient * Divisor)
        let product = q * other.uint;
        let remainder_uint = self.uint - product;

        self.uint = remainder_uint;*/
    }

    fn divide_pow2(&mut self, other: usize) {
        todo!()
    }

    fn divide_by_2(&mut self) {
        self.uint >>= 1u32;
    }
}
