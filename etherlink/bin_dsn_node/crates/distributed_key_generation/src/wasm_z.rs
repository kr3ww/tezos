use std::cmp::Ordering::{Equal, Less};
use std::cmp::{Ordering, PartialEq};
use std::ops::{Add, Mul, Rem, ShlAssign, ShrAssign, Sub};

use crypto_bigint::subtle::Choice;
use crypto_bigint::{Encoding, Integer, NonZero, U4096, U512};
use rug::integer::Order::Msf;
use rug::ops::NegAssign;
use rug::Complete;
use serde::ser::SerializeStruct;
use serde::{Serialize, Serializer};

use crate::z::{EuclideanDivResult, Z};

/// Signed integer with range (-2^8192, 2^8192)
/// Does not check for overflows!
#[derive(Debug, Clone)]
pub struct Bignum {
    pub positive: bool,
    pub uint: U4096,
}

impl PartialEq for Bignum {
    fn eq(&self, other: &Self) -> bool {
        (self.uint.eq(&other.uint)) && (self.positive == other.positive)
    }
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

impl PartialEq for EuclideanDivResult<Bignum> {
    fn eq(&self, other: &Self) -> bool {
        self.quotient.eq_abs(&other.quotient)
            && self.remainder.eq_abs(&other.remainder)
            && self.quotient.positive == other.quotient.positive
            && self.remainder.positive == other.remainder.positive
    }
}

impl Rem for &Bignum {
    type Output = Bignum;

    fn rem(self, rhs: Self) -> Self::Output {
        Bignum {
            positive: self.positive,
            uint: self.uint.rem_vartime(&NonZero::new(rhs.uint).unwrap()),
        }
    }
}

impl crate::z::Z for Bignum {
    fn zero() -> Self {
        Bignum {
            positive: true,
            uint: U4096::ZERO.clone(),
        }
    }

    fn default() -> Self {
        Bignum {
            positive: true,
            uint: U4096::ZERO.clone(),
        }
    }

    fn from(n: u64) -> Self {
        Bignum {
            positive: true,
            uint: <U4096 as From<_>>::from(n),
        }
    }

    fn from_string(s: &str, base: u64) -> Self {
        todo!()
    }

    fn from_i64(i: i64) -> Self {
        todo!()
    }

    fn from_bytes_be(b: Vec<u8>, positive: bool) -> Self {
        let mut padded = [0u8; 512];
        let length = b.len();
        //println!("bytes in bignum conv = {:?}", b);

        if length > 512 {
            panic!("Input vector is too large");
        }

        padded[512 - length..].copy_from_slice(&b);

        Bignum {
            positive,
            uint: U4096::from_be_bytes(padded),
        }
    }

    fn to_bytes_be(&self) -> (Vec<u8>, bool) {
        let b: Vec<u8> = U4096::to_be_bytes(&self.uint).into();
        (b, self.positive)
    }

    fn eq_abs(&self, rhs: &Self) -> bool {
        U4096::eq(&self.uint, &rhs.uint)
    }

    // TODO strict inequality?
    fn less_than_abs(&self, rhs: &Self) -> bool {
        U4096::cmp(&self.uint, &rhs.uint) == Less
    }

    // TODO not tested
    fn less_than(&self, rhs: &Self) -> bool {
        let both_positive = self.positive && rhs.positive;
        let both_negative = !self.positive && !rhs.positive;
        let self_negative_rhs_positive = !self.positive && rhs.positive;
        let less_than_abs = self.less_than_abs(&rhs);

        let result_if_both_positive = both_positive && less_than_abs;
        let result_if_both_negative = both_negative && !less_than_abs;
        let result_if_self_negative_rhs_positive = self_negative_rhs_positive;

        result_if_both_positive || result_if_both_negative || result_if_self_negative_rhs_positive

        /*let mut a = rug::Integer::from_digits(self.to_bytes_be().0.as_slice(), Msf);
        if !self.positive {
            a.neg_assign();
        }
        let mut b = rug::Integer::from_digits(rhs.to_bytes_be().0.as_slice(), Msf);
        if !rhs.positive {
            b.neg_assign();
        }

        a.less_than(&b)*/
    }

    fn add(&self, rhs: &Self) -> Self {
        let mut res = Self::zero();
        // TODO use subtle crate for booleans, or use u32
        match (self.positive, rhs.positive, self.less_than_abs(&rhs)) {
            (true, true, _) => {
                res.uint = <U4096 as Add>::add(self.uint, rhs.uint);
                res.positive = true;
            }
            (false, false, _) => {
                res.uint = <U4096 as Add>::add(self.uint, rhs.uint);
                res.positive = false;
            }
            (true, false, true) => {
                res.uint = <U4096 as Sub>::sub(rhs.uint, self.uint);
                res.positive = false;
            }
            (true, false, false) => {
                res.uint = <U4096 as Sub>::sub(self.uint, rhs.uint);
                res.positive = true;
            }
            (false, true, true) => {
                res.uint = <U4096 as Sub>::sub(rhs.uint, self.uint);
                res.positive = true;
            }
            (false, true, false) => {
                res.uint = <U4096 as Sub>::sub(self.uint, rhs.uint);
                res.positive = false;
            }
        }
        res

        /*let mut a = rug::Integer::from_digits(self.to_bytes_be().0.as_slice(), Msf);
        if !self.positive {
            a.neg_assign();
        }
        let mut b = rug::Integer::from_digits(rhs.to_bytes_be().0.as_slice(), Msf);
        if !rhs.positive {
            b.neg_assign();
        }

        let res = a.add(&b);

        Self::from_bytes_be(res.to_bytes_be().0, res.is_positive())*/
    }

    fn sub(&self, rhs: &Self) -> Self {
        self.add(&rhs.neg())
    }

    fn mul(&self, rhs: &Self) -> Self {
        /*let mut a = rug::Integer::from_digits(self.to_bytes_be().0.as_slice(), Msf);
        if !self.positive {
            a.neg_assign();
        }
        let mut b = rug::Integer::from_digits(rhs.to_bytes_be().0.as_slice(), Msf);
        if !rhs.positive {
            b.neg_assign();
        }

        let res = a.mul(&b);

        Self::from_bytes_be(res.to_bytes_be().0, res.is_positive())*/

        let mut res = Self::zero();
        let (lo, _hi) = U4096::split_mul(&self.uint, &rhs.uint);
        res.uint = lo;
        res.positive = self.positive == rhs.positive;
        res
    }

    fn sqr(&self) -> Self {
        Bignum {
            positive: true,
            uint: self.uint.square_wide().0,
        }
        /*let mut a = rug::Integer::from_digits(self.to_bytes_be().0.as_slice(), Msf);
        if !self.positive {
            a.neg_assign();
        }

        a.square_mut();
        Self::from_bytes_be(a.to_bytes_be().0, a.is_positive())*/
    }

    fn neg(&self) -> Self {
        Bignum {
            positive: !self.positive,
            uint: self.uint.clone(),
        }
    }

    fn divide_by_2_exact(&mut self) {
        self.uint = self.uint.shr_vartime(1u32);
        //*self = self.divide_exact(&<Self as crate::z::Z>::from(2u64))

        /*let mut a = rug::Integer::from_digits(self.to_bytes_be().0.as_slice(), Msf);
        if !self.positive {
            a.neg_assign();
        }

        a.div_exact_u_mut(2);
        *self = Self::from_bytes_be(a.to_bytes_be().0, a.is_positive())*/
    }

    fn divide_by_4(&mut self) {
        self.uint = self.uint.shr_vartime(2u32);
        /*let mut a = rug::Integer::from_digits(self.to_bytes_be().0.as_slice(), Msf);
        if !self.positive {
            a.neg_assign();
        }

        a.div_exact_u_mut(4);
        *self = Self::from_bytes_be(a.to_bytes_be().0, a.is_positive())*/
    }

    fn is_odd(&self) -> bool {
        /*let mut a = rug::Integer::from_digits(self.to_bytes_be().0.as_slice(), Msf);
        if !self.positive {
            a.neg_assign();
        }
        a.is_odd()*/
        crypto_bigint::Uint::is_odd(&self.uint).into()
    }

    // TODO ensure that is ceil division
    fn euclidean_div_ceil(&self, other: &Self) -> EuclideanDivResult<Self>
    where
        Self: Sized,
    {
        let divisor = NonZero::new(other.uint).unwrap();
        let (mut q, r) = U4096::div_rem_vartime(&self.uint, &divisor);

        let a_positive = self.positive;
        let b_positive = other.positive;
        let ab_positive = a_positive && b_positive;

        let mut quotient = Bignum {
            positive: ab_positive,
            uint: q,
        };
        let mut remainder = Bignum {
            positive: a_positive,
            uint: r,
        };

        if remainder.uint != U4096::ZERO
            && (self.compare(&Self::zero()).is_gt() && other.compare(&Self::zero()).is_gt()
                || (self.compare(&Self::zero()).is_lt() && other.compare(&Self::zero()).is_lt()))
        {
            quotient.uint = quotient.uint.add(&U4096::from(1u32));
            remainder = remainder.sub(other)
        }

        EuclideanDivResult {
            quotient,
            remainder,
        }

        /*let mut a = rug::Integer::from_digits(self.to_bytes_be().0.as_slice(), Msf);
        if !self.positive {
            a.neg_assign();
        }
        let mut b = rug::Integer::from_digits(other.to_bytes_be().0.as_slice(), Msf);
        if !other.positive {
            b.neg_assign();
        }

        let (q, r) = a.div_rem_ceil_ref(&b).complete();

        let q = Self::from_bytes_be(q.to_bytes_be().0, q.is_positive());

        let r = Self::from_bytes_be(r.to_bytes_be().0, r.is_positive());

        let res2 = EuclideanDivResult {
            quotient: q,
            remainder: r,
        };


        if !((res.quotient == res2.quotient) && (res.remainder == res2.remainder)) {
            println!("res={:?}, res2={:?}, bool={}", res, res2, (self.compare(&Self::zero()).is_gt() && other.compare(&Self::zero()).is_gt()
            || (self.compare(&Self::zero()).is_lt() && other.compare(&Self::zero()).is_lt())))
        }
        assert!(res.remainder == res2.remainder);
        assert!((res.quotient == res2.quotient));*/
    }

    fn oppose(&mut self) {
        self.positive = !self.positive
    }

    fn is_positive(&self) -> bool {
        self.positive
    }

    fn root(&self, n: u32) -> Self {
        todo!()
    }

    // TODO test it, it is fragile
    fn gcd(&self, other: &Self) -> Self {
        /*let mut s = self.clone();
        let mut o = other.clone();
        let mut a : Bignum = <Bignum as Z>::from(1u64);
        while !s.is_odd() && !o.is_odd() {
            s.uint >>= 2;
            o.uint >>= 2;
            a.uint.shl_assign(1u32);
        }*/
        /*if !s.is_odd() {
            std::mem::swap(&mut s, &mut o);
        }
        Bignum {
            positive: true,
            uint: U4096::gcd(&s.uint, &o.uint)
                .mul(&U4096::from(a)),
        }*/
        //let mut s = self.uint.clone();
        //let mut o = other.uint.clone();
        //if !<Choice as Into<bool>>::into(s.is_odd()) {
        /*if !s.is_odd() {
            std::mem::swap(&mut s, &mut o);
        }

        Bignum {
            positive: !(self.uint == U4096::ZERO && other.uint == U4096::ZERO),
            uint: U4096::gcd(&s.uint, &o.uint).mul(&a.uint),
        }*/
        let uint = U4096::gcd(&self.uint, &other.uint);
        //println!("gcd={:?}", uint);
        Bignum {
            positive: !(self.uint == U4096::ZERO && other.uint == U4096::ZERO),
            uint,
        }

        //self.extended_gcd(other).0
        /*let mut a = rug::Integer::from_digits(self.to_bytes_be().0.as_slice(), Msf);
        if !self.positive {
            a.neg_assign();
        }
        let mut b = rug::Integer::from_digits(other.to_bytes_be().0.as_slice(), Msf);
        if !other.positive {
            b.neg_assign();
        }

        let g = a.gcd_ref(&b).complete();

        let res2 = Self::from_bytes_be(g.to_bytes_be().0, g.is_positive());

        if !res.eq(&res2) {
            println!("res={:?}, res2={:?}", res, res2)
        }
        assert!(res.eq(&res2));
        res2*/
    }

    fn div_rem(&self, other: &Self) -> EuclideanDivResult<Self>
    where
        Self: Sized,
    {
        let divisor = NonZero::new(other.uint).unwrap();
        let (q, r) = U4096::div_rem_vartime(&self.uint, &divisor);
        EuclideanDivResult {
            quotient: Bignum {
                positive: true,
                uint: q,
            },
            remainder: Bignum {
                positive: true,
                uint: r,
            },
        }
    }

    // TODO very slow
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
            let EuclideanDivResult { quotient, .. } = old_r.div_rem(&r);

            tmp = r.clone();
            r = old_r.sub(&(quotient.mul(&r)));
            old_r = tmp;

            tmp = s.clone();
            s = old_s.sub(&(quotient.mul(&s)));
            old_s = tmp;
        }

        let bezout_t = if !other.eq_abs(&zero) {
            old_r.sub(&old_s.mul(self)).div_rem(other).quotient
        } else {
            zero.clone()
        };

        let gcd = old_r;
        //println!("gcd finished! {:? }", gcd);
        (gcd, old_s, bezout_t)

        /*let mut a = rug::Integer::from_digits(self.to_bytes_be().0.as_slice(), Msf);
        if !self.positive {
            a.neg_assign();
        }
        let mut b = rug::Integer::from_digits(other.to_bytes_be().0.as_slice(), Msf);
        if !other.positive {
            b.neg_assign();
        }

        let (gcd, t, s) = <rug::Integer as crate::z::Z>::extended_gcd(&a, &b);

        let gcd = Self::from_bytes_be(gcd.to_bytes_be().0, gcd.is_positive());
        let t = Self::from_bytes_be(t.to_bytes_be().0, t.is_positive());
        let s = Self::from_bytes_be(s.to_bytes_be().0, s.is_positive());

        (gcd, t, s)*/
    }

    // TODO expensive
    fn divide_exact(&self, other: &Self) -> Self {
        Bignum {
            positive: self.positive == other.positive,
            uint: U4096::wrapping_div_vartime(&self.uint, &NonZero::new(other.uint).unwrap()),
        }
        /*let mut a = rug::Integer::from_digits(self.to_bytes_be().0.as_slice(), Msf);
        if !self.positive {
            a.neg_assign();
        }
        let mut b = rug::Integer::from_digits(other.to_bytes_be().0.as_slice(), Msf);
        if !other.positive {
            b.neg_assign()
        }

        let res = rug::Integer::div_exact_ref(&a, &b).complete();
        Self::from_bytes_be(res.to_bytes_be().0, res.is_positive())*/
    }

    fn divides(&self, other: &Self) -> bool {
        todo!()
    }

    // TODO support sign
    fn add_mod(&self, other: &Self, modulo: &Self) -> Self {
        assert!(modulo.is_positive());
        /*let mut a = rug::Integer::from_digits(self.to_bytes_be().0.as_slice(), Msf);
        if !self.positive {
            a.neg_assign();
        }
        let mut b = rug::Integer::from_digits(other.to_bytes_be().0.as_slice(), Msf);
        if !other.positive {
            b.neg_assign();
        }
        let m = rug::Integer::from_digits(modulo.to_bytes_be().0.as_slice(), Msf);
        let res = (a + b).modulo(&m);
        Self::from_bytes_be(res.to_bytes_be().0, res.is_positive())*/
        /*Bignum {
            positive: true,
            uint: U4096::add_mod(&self.uint, &other.uint, &modulo.uint),
        }*/
        Self::add(&self, &other).take_mod(&modulo)
    }

    // TODO support sign
    fn sub_mod(&self, other: &Self, modulo: &Self) -> Self {
        assert!(modulo.is_positive());
        /*let mut a = rug::Integer::from_digits(self.to_bytes_be().0.as_slice(), Msf);
        if !self.positive {
            a.neg_assign();
        }
        let mut b = rug::Integer::from_digits(other.to_bytes_be().0.as_slice(), Msf);
        if !other.positive {
            b.neg_assign();
        }
        let m = rug::Integer::from_digits(modulo.to_bytes_be().0.as_slice(), Msf);
        let res = (a - b).modulo(&m);
        Self::from_bytes_be(res.to_bytes_be().0, res.is_positive())*/
        let mut res = (&((self % modulo).sub(&(other % modulo))) % modulo);

        if !res.is_positive() {
            res = res.add(modulo)
        }
        res.take_mod(modulo)
        //let mut res =  Self::sub(&self, &other).take_mod(&modulo);

        /*Bignum {
            positive: true,
            uint: U4096::sub_mod(&self.uint, &other.uint, &modulo.uint),
        }*/
    }

    fn take_mod(&self, modulo: &Self) -> Self {
        assert!(modulo.is_positive());
        Bignum {
            positive: true,
            uint: U4096::rem_vartime(&self.uint, &NonZero::new(modulo.uint).unwrap()),
        }
        /*let mut a = rug::Integer::from_digits(self.to_bytes_be().0.as_slice(), Msf);
        if !self.positive {
            a.neg_assign();
        }
        let m = rug::Integer::from_digits(modulo.to_bytes_be().0.as_slice(), Msf);
        let res = a.modulo(&m);
        Self::from_bytes_be(res.to_bytes_be().0, res.is_positive())*/
    }

    fn mul_mod(&self, other: &Self, modulo: &Self) -> Self {
        assert!(modulo.is_positive());
        /*let mut a = rug::Integer::from_digits(self.to_bytes_be().0.as_slice(), Msf);
        if !self.positive {
            a.neg_assign();
        }
        let mut b = rug::Integer::from_digits(other.to_bytes_be().0.as_slice(), Msf);
        if !other.positive {
            b.neg_assign();
        }
        let m = rug::Integer::from_digits(modulo.to_bytes_be().0.as_slice(), Msf);
        let res = (a * b).modulo(&m);
        Self::from_bytes_be(res.to_bytes_be().0, res.is_positive())*/
        /*assert!(modulo.is_positive());
        Bignum {
            positive: true,
            uint: U4096::mul(self.uint, &other.uint),
        }
        .take_mod(&modulo)*/
        let mut res = &Self::mul(&self, &other) % (&modulo);
        if !res.is_positive() {
            res = res.add(modulo)
        }
        res.take_mod(modulo)
    }

    fn set_sign(&mut self, positive: bool) {
        todo!()
    }

    fn div_floor(&self, other: &Self) -> Self {
        todo!()
    }

    fn bit_size(&self) -> u64 {
        U4096::bits(&self.uint).into()
        /*let a = rug::Integer::from_digits(self.to_bytes_be().0.as_slice(), Msf);

        rug::Integer::significant_bits_64(&a)*/
    }

    fn get_bit(&self, index: u64) -> bool {
        /*let mut a = rug::Integer::from_digits(self.to_bytes_be().0.as_slice(), Msf);
        if !self.positive {
            a.neg_assign();
        }
        a.get_bit(index as u32)*/
        U4096::bit(&self.uint, index as u32).into()
    }

    fn sqrt(&self) -> Self {
        Bignum {
            positive: self.positive,
            uint: U4096::checked_sqrt(&self.uint).unwrap(),
        }
        /*let mut a = rug::Integer::from_digits(self.to_bytes_be().0.as_slice(), Msf);
        if !self.positive {
            a.neg_assign();
        }

        a.sqrt_mut();
        Self::from_bytes_be(a.to_bytes_be().0, a.is_positive())*/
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
        assert!(modulo.positive);
        let res: Option<U4096> = U4096::inv_mod(&self.uint, &modulo.uint).into();
        res.map(|uint| Bignum {
            positive: self.positive,
            uint,
        })
        /*let mut a = rug::Integer::from_digits(self.to_bytes_be().0.as_slice(), Msf);
        if !self.positive {
            a.neg_assign();
        }

        let m = rug::Integer::from_digits(modulo.to_bytes_be().0.as_slice(), Msf);

        a.invert_mut(&m).unwrap();
        Option::from(Self::from_bytes_be(a.to_bytes_be().0, a.is_positive()))*/
    }

    fn compare(&self, other: &Self) -> Ordering {
        /*let mut a = rug::Integer::from_digits(self.to_bytes_be().0.as_slice(), Msf);
        if !self.positive {
            a.neg_assign();
        }
        let mut b = rug::Integer::from_digits(other.to_bytes_be().0.as_slice(), Msf);
        if !other.positive {
            b.neg_assign();
        }

        a.cmp(&b)*/
        match (self.positive, other.positive) {
            (true, true) => U4096::cmp(&self.uint, &other.uint),
            (false, false) => U4096::cmp(&other.uint, &self.uint),
            (true, false) => Ordering::Greater,
            (false, true) => Ordering::Less,
        }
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

        /*let mut a = rug::Integer::from_digits(self.to_bytes_be().0.as_slice(), Msf);
        if !self.positive {
            a.neg_assign();
        }
        let mut b = rug::Integer::from_digits(other.to_bytes_be().0.as_slice(), Msf);
        if !other.positive {
            b.neg_assign();
        }

        a.rem_trunc_assign(&b);
        *self = Self::from_bytes_be(a.to_bytes_be().0, a.is_positive())*/

        /*let divisor = NonZero::new(other.uint).unwrap();
        let (q, _) = U4096::div_rem(&self.uint, &divisor);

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
        self.uint = self.uint.shr_vartime(other as u32);
        /*let mut a = rug::Integer::from_digits(self.to_bytes_be().0.as_slice(), Msf);
        if !self.positive {
            a.neg_assign();
        }
        rug::Integer::shr_assign(&mut a, other);
        *self = Self::from_bytes_be(a.to_bytes_be().0, a.is_positive())*/
    }

    // TODO check
    fn divide_by_2(&mut self) {
        let mut s = self.clone();
        s.uint >>= 1u32;
        // rounding toward -infinity
        if self.is_odd() && !self.positive {
            s.uint = s.uint.add(U4096::from(1u32));
        }
        *self = s;

        //self.uint = U4096::div_rem(&self.uint, &NonZero::new(U4096::from(2u8)).unwrap()).0;
        //*self = self.divide_exact(&<Bignum as crate::z::Z>::from(2u64))
        /*let mut a = rug::Integer::from_digits(self.to_bytes_be().0.as_slice(), Msf);
        if !self.positive {
            a.neg_assign();
        }

        rug::Integer::shr_assign(&mut a, 1u32); // changes sign if self=0
        let res = Self::from_bytes_be(a.to_bytes_be().0, a.is_positive());
        if (s  != res) {
            println!("res={:?}, res'={:?}, even={:?}, sg={}", s, res, ev, sgn)
        }
        //assert!(s == res);
        *self = res;*/
    }
}
