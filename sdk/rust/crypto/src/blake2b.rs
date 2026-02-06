// Copyright (c) SimpleStaking, Viable Systems and Tezedge Contributors
// SPDX-FileCopyrightText: 2023 TriliTech <contact@trili.tech>
//
// SPDX-License-Identifier: MIT

use cryptoxide::blake2b::Blake2b;
use cryptoxide::digest::Digest;
use serde::{Deserialize, Serialize};
use thiserror::Error;

#[derive(Serialize, Deserialize, Error, Debug, PartialEq, Eq, Clone, Copy)]
pub enum Blake2bError {
    #[error("Output digest length must be between 16 and 64 bytes.")]
    InvalidLength,
}

/// Generate digest of length 256 bits (32bytes) from arbitrary binary data
pub fn digest_256(data: &[u8]) -> [u8; 32] {
    digest(data)
}

// Generate digest of length 160 bits (20bytes) from arbitrary binary data
pub fn digest_160(data: &[u8]) -> [u8; 20] {
    digest(data)
}

/// Generate digest of length 128 bits (16bytes) from arbitrary binary data
pub fn digest_128(data: &[u8]) -> [u8; 16] {
    digest(data)
}

/// Marker type for output length validation at compile time.
/// Use in where clauses: `where Out<N>: ValidOutputLen`
pub struct Out<const N: usize>;

/// Trait bound for valid BLAKE2b output lengths (16-64 bytes).
/// Cannot be implemented outside this crate (sealed).
///
/// # Example
/// ```
/// use tezos_crypto_rs::blake2b::{Out, ValidOutputLen, digest};
///
/// fn hash<const N: usize>(data: &[u8]) -> [u8; N]
/// where
///     Out<N>: ValidOutputLen,
/// {
///     digest(data)
/// }
/// ```
pub trait ValidOutputLen: sealed::Sealed {}

mod sealed {
    pub trait Sealed {}

    macro_rules! impl_valid {
        ($($n:expr),*) => {$(
            impl Sealed for super::Out<$n> {}
            impl super::ValidOutputLen for super::Out<$n> {}
        )*};
    }

    impl_valid!(
        16, 17, 18, 19, 20, 21, 22, 23, 24, 25, 26, 27, 28, 29, 30, 31, 32, 33, 34, 35, 36, 37, 38,
        39, 40, 41, 42, 43, 44, 45, 46, 47, 48, 49, 50, 51, 52, 53, 54, 55, 56, 57, 58, 59, 60, 61,
        62, 63, 64
    );
}

/// Computes a BLAKE2b digest of the given data with a specified output length.
///
/// # Type Parameters
/// * `N` - The output length in bytes (must be between 16 and 64 inclusive)
///
/// # Arguments
/// * `data` - The input data to hash
///
/// # Returns
/// A fixed-size array containing the hash digest
///
/// # Examples
/// ```
/// use tezos_crypto_rs::blake2b::digest;
///
/// let hash = digest::<32>(b"hello world");
/// assert_eq!(hash.len(), 32);
/// ```
///
/// # Compile-time checks
///
/// Values outside the valid range will fail to compile:
///
/// ```compile_fail
/// use tezos_crypto_rs::blake2b::digest;
///
/// // This should fail: blake2b does not support hashes shorter than 16 bytes
/// let _ = digest::<15>(b"hello world");
/// ```
///
/// ```compile_fail
/// use tezos_crypto_rs::blake2b::digest;
///
/// // This should fail: blake2b does not support hashes longer than 64 bytes
/// let _ = digest::<65>(b"hello world");
/// ```
pub fn digest<const N: usize>(data: &[u8]) -> [u8; N]
where
    Out<N>: ValidOutputLen,
{
    compute_hash(|hasher| hasher.input(data))
}

/// Computes a BLAKE2b digest of multiple data chunks with a specified output length.
///
/// This function hashes all provided data items sequentially, which is useful for
/// hashing compound data structures without manually concatenating them.
///
/// # Type Parameters
/// * `N` - The output length in bytes (must be between 16 and 64 inclusive)
/// * `T` - An iterable collection of data items
/// * `I` - Items that can be converted to byte slices
///
/// # Arguments
/// * `data` - An iterable of items to hash sequentially
///
/// # Returns
/// A fixed-size array containing the hash digest
///
/// # Examples
/// ```
/// use tezos_crypto_rs::blake2b::digest_all;
///
/// let parts = vec![b"hello", b"     ", b"world"];
/// let hash = digest_all::<32, _, _>(parts);
/// assert_eq!(hash.len(), 32);
/// ```
pub fn digest_all<const N: usize, T, I>(data: T) -> [u8; N]
where
    Out<N>: ValidOutputLen,
    T: IntoIterator<Item = I>,
    I: AsRef<[u8]>,
{
    compute_hash(|hasher| {
        for chunk in data {
            hasher.input(chunk.as_ref());
        }
    })
}

/// Internal helper function to reduce code duplication between digest functions.
///
/// # Type Parameters
/// * `N` - The output length in bytes
/// * `F` - A closure that feeds data into the hasher
///
/// # Arguments
/// * `feed_data` - A closure that takes a mutable hasher reference and feeds it data
///
/// # Returns
/// A fixed-size array containing the hash digest
fn compute_hash<const N: usize, F>(feed_data: F) -> [u8; N]
where
    F: FnOnce(&mut Blake2b),
{
    let mut hasher = Blake2b::new(N);
    feed_data(&mut hasher);

    let mut output = [0u8; N];
    hasher.result(&mut output);
    output
}

/// Computes a full binary tree from the list [xs].
/// In this tree the ith leaf (from left to right) is the ith element of the
/// list [xs]. If [xs] is the empty list, then the result is the empty tree. If
/// the length of [xs] is not a power of 2, then the tree is padded with leaves
/// containing the last element of [xs] such that a full tree is obtained.
///
// Example: given the list [1, 2, 3, 4, 5], the tree
//
//         /\
//        /  \
//       /    \
//      /      \
//     /\      /\
//    /  \    /  \
//   /\  /\  /\  /\
//  1 2  3 4 5 5 5 5
//
//
// TODO: optimize it,
// this implementation will calculate the same hash [5, 5] two times.
pub fn merkle_tree<Leaf>(list: &[Leaf]) -> [u8; 32]
where
    Leaf: AsRef<[u8]>,
{
    use std::ops::{Index, RangeFrom, RangeTo};

    // Helper for calculating merkle tree
    // The wrapper around slice which repeats last item forever
    struct RepeatingSlice<'a, Leaf>(pub &'a [Leaf]);

    impl<Leaf> Index<usize> for RepeatingSlice<'_, Leaf> {
        type Output = Leaf;

        fn index(&self, index: usize) -> &Self::Output {
            if self.0.is_empty() {
                panic!();
            } else if index < self.0.len() {
                self.0.index(index)
            } else {
                self.0.last().unwrap()
            }
        }
    }

    impl<Leaf> Index<RangeFrom<usize>> for RepeatingSlice<'_, Leaf> {
        type Output = [Leaf];

        fn index(&self, index: RangeFrom<usize>) -> &Self::Output {
            if self.0.is_empty() {
                panic!();
            } else if index.start < self.0.len() {
                &self.0[index]
            } else {
                &self.0[(self.0.len() - 1)..]
            }
        }
    }

    impl<Leaf> Index<RangeTo<usize>> for RepeatingSlice<'_, Leaf> {
        type Output = [Leaf];

        fn index(&self, index: RangeTo<usize>) -> &Self::Output {
            if self.0.is_empty() {
                panic!();
            } else if index.end <= self.0.len() {
                &self.0[index]
            } else {
                &self.0[..self.0.len()]
            }
        }
    }

    fn merkle_tree_inner<Leaf>(list: &RepeatingSlice<Leaf>, degree: u32) -> [u8; 32]
    where
        Leaf: AsRef<[u8]>,
    {
        match degree {
            0 => digest_256(list[0].as_ref()),
            d => {
                let middle = 1 << (d - 1);
                digest_all([
                    merkle_tree_inner(&RepeatingSlice(&list[..middle]), d - 1),
                    merkle_tree_inner(&RepeatingSlice(&list[middle..]), d - 1),
                ])
            }
        }
    }

    if list.is_empty() {
        digest_256(&[])
    } else {
        merkle_tree_inner(&RepeatingSlice(list), 64 - (list.len() - 1).leading_zeros())
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn blake2b_256() {
        let hash = digest_256(b"hello world");
        let expected =
            hex::decode("256c83b297114d201b30179f3f0ef0cace9783622da5974326b436178aeef610")
                .unwrap();
        assert_eq!(expected, hash)
    }

    #[test]
    fn blake2b_128() {
        let hash = digest_128(b"hello world");
        let expected = hex::decode("e9a804b2e527fd3601d2ffc0bb023cd6").unwrap();
        assert_eq!(expected, hash);
    }

    #[test]
    fn blake2b_digest() {
        let hash = digest_256(b"hello world");
        assert_eq!(
            hash.to_vec(),
            hex::decode("256c83b297114d201b30179f3f0ef0cace9783622da5974326b436178aeef610")
                .unwrap()
        );
    }

    #[test]
    fn blake2b_digest_all() {
        let hash: [u8; 32] = digest_all(["hello", " ", "world"]);
        assert_eq!(
            hash.to_vec(),
            hex::decode("256c83b297114d201b30179f3f0ef0cace9783622da5974326b436178aeef610")
                .unwrap()
        );
    }
}
