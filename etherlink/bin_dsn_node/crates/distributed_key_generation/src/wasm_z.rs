use std::cmp::Ordering;
use crate::z::EuclideanDivResult;

impl crate::z::Z for crypto_bigint::Uint<> {
    fn zero() -> Self {
        todo!()
    }

    fn default() -> Self {
        todo!()
    }

    fn from(n: u64) -> Self {
        todo!()
    }

    fn from_string(s: &str, base: u64) -> Self {
        todo!()
    }

    fn from_i64(i: i64) -> Self {
        todo!()
    }

    fn from_bytes_be(b: Vec<u8>) -> Self {
        todo!()
    }

    fn to_bytes_be(&self) -> Vec<u8> {
        todo!()
    }

    fn eq_abs(&self, rhs: &Self) -> bool {
        todo!()
    }

    fn less_than_abs(&self, rhs: &Self) -> bool {
        todo!()
    }

    fn less_than(&self, rhs: &Self) -> bool {
        todo!()
    }

    fn add(&self, rhs: &Self) -> Self {
        todo!()
    }

    fn sub(&self, rhs: &Self) -> Self {
        todo!()
    }

    fn mul(&self, rhs: &Self) -> Self {
        todo!()
    }

    fn sqr(&self) -> Self {
        todo!()
    }

    fn neg(&self) -> Self {
        todo!()
    }

    fn divide_by_2_exact(&mut self) {
        todo!()
    }

    fn divide_by_4(&mut self) {
        todo!()
    }

    fn is_odd(&self) -> bool {
        todo!()
    }

    fn euclidean_div_ceil(&self, other: &Self) -> EuclideanDivResult<Self> where Self: Sized {
        todo!()
    }

    fn oppose(&mut self) {
        todo!()
    }

    fn is_positive(&self) -> bool {
        todo!()
    }

    fn root(&self, n: u32) -> Self {
        todo!()
    }

    fn gcd(&self, other: &Self) -> Self {
        todo!()
    }

    fn extended_gcd(&self, other: &Self) -> (Self, Self, Self) where Self: Sized {
        todo!()
    }

    fn divide_exact(&self, other: &Self) -> Self {
        todo!()
    }

    fn divides(&self, other: &Self) -> bool {
        todo!()
    }

    fn add_mod(&self, other: &Self, modulo: &Self) -> Self {
        todo!()
    }

    fn sub_mod(&self, other: &Self, modulo: &Self) -> Self {
        todo!()
    }

    fn take_mod(&self, modulo: &Self) -> Self {
        todo!()
    }

    fn mul_mod(&self, other: &Self, modulo: &Self) -> Self {
        todo!()
    }

    fn set_sign(&mut self, positive: bool) {
        todo!()
    }

    fn div_floor(&self, other: &Self) -> Self {
        todo!()
    }

    fn bit_size(&self) -> u64 {
        todo!()
    }

    fn get_bit(&self, index: u64) -> bool {
        todo!()
    }

    fn sqrt(&self) -> Self {
        todo!()
    }

    fn next_prime(&self) -> Self {
        todo!()
    }

    fn kronecker(&self, other: &Self) -> i32 {
        todo!()
    }

    fn invert_mod(&self, modulo: &Self) -> Option<Self> where Self: Sized {
        todo!()
    }

    fn compare(&self, other: &Self) -> Ordering {
        todo!()
    }

    fn remove(&self, factor: &Self) -> (Self, u32) where Self: Sized {
        todo!()
    }

    fn sqrt_mod_prime(&self, prime: &Self) -> Option<Self> where Self: Sized {
        todo!()
    }

    fn abs(&self) -> Self {
        todo!()
    }

    fn pow_mod(&self, exponent: &Self, modulo: &Self) -> Self {
        todo!()
    }

    fn rem_trunc_inplace(&mut self, other: &Self) {
        todo!()
    }

    fn divide_pow2(&mut self, other: usize) {
        todo!()
    }

    fn divide_by_2(&mut self) {
        todo!()
    }
}