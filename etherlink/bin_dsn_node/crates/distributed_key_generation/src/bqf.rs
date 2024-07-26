// SPDX-FileCopyrightText: 2024 Nomadic Labs <contact@nomadic-labs.com>
//
// SPDX-License-Identifier: MIT

use std::cmp::Ordering::{Equal, Greater, Less};
use std::fmt::Debug;

use rand_core::CryptoRng;
use serde::Serialize;

use crate::z::{self};

pub trait BinaryQuadraticForm<Z>
where
    Z: crate::z::Z + std::fmt::Debug + Clone + PartialEq,
{
    fn new(a: &Z, b: &Z, c: &Z) -> Self;

    fn new_with_discriminant(a: &Z, b: &Z, discriminant: &Z) -> Self;

    fn a(&self) -> Z;
    fn b(&self) -> Z;
    fn c(&self) -> Z;

    //fn random<R: CryptoRng>(rng: &mut R) -> Self;

    fn equals(&self, other: &Self) -> bool;

    fn rho(&self) -> Self;

    fn discriminant(&self) -> Z;

    fn identity(&self) -> Self;

    fn normalize(&self) -> Self;

    fn reduce(&self) -> Self;

    fn is_normal(&self) -> bool;

    fn is_reduced(&self) -> bool;

    // TODO: this is the most expensive operation
    // due to the amount of reductions
    /// https://www.ams.org/journals/mcom/2003-72-244/S0025-5718-03-01518-7/S0025-5718-03-01518-7.pdf
    /// Quadratic form (u,v,w)=uX^2+vXY+wY^2
    /// How to compose two forms (u1,v1,w1) and (u2,v2,w2) of same discriminant D < 0?
    /// (so in the same class group)
    ///
    /// By computing the 2x4 matrix
    /// M = [Ax Bx Cx Dx; Ay By Cy Dy]
    /// with the following constraints:
    /// - Ax = [gcd(u1,u2,(v1+v2)/2) =: G]
    /// - Ay = 0
    /// - By = u1/Ax
    /// - Cy = u2/Ax
    /// - Dy = [(v1+v2)/2 =: s] / Ax
    /// - [m := -(v1-v2)/2] = Bx*Cy-By*Cx
    /// - w1 = Cx*Dy-Cy*Dx
    /// - w2 = Bx*Dy-By*Dx
    ///
    /// The composition of the two forms is then
    /// (u3,v3,w3) = (By*Cy-Ay*Dy, (Ax*Dy+Ay*Dx)-(Bx*Cy+By*Cx), Bx*Cx-Ax*Dx)
    ///
    /// How to compute M concretely?
    /// Using Atkins' refinement
    ///
    /// 1. Compute G, Bx and By
    /// 2. Extended GCD on Bx and By: Bx*bx+By*by=gcd(Bx,By) until bx and by
    /// both are at most ceil(|D|^1/4)
    /// 3. this gives us the first two columns of M: [G; 0] and [bx; by]
    /// 4. then the remaining coefficients are given by
    /// If bx != 0:
    /// - cx = (bx*u2-m*ax)/u1
    /// - cy = (by*cx+m)/bx
    /// - dx = (bx*s-w2*ax)/u1
    /// - dy = (dx*ay+s)/ax
    /// If bx = 0 then [w1 0 -s u2] is orthogonal to both rows of M:
    /// that is the following equalities on the inner products
    /// ax*w1-cx*s+dx*u2 = 0
    /// ay*w1-cy*s+dy*u2 = 0
    /// give us
    /// dx = (cx*s-ax*w1)/u2
    /// cy = (dy*u2+ay*w1)/s
    /// "Gives a form very close to reduced"
    /// TODO: it would be interesting to see how to make this constant-time
    fn compose(&self, other: &Self) -> Self
    where
        Self: Sized,
    {
        let mut g = self.b().add(&other.b());
        g.divide_by_2_exact();
        let w = self.a().gcd(&other.a()).gcd(&g);
        let mut h = other.b().sub(&self.b());
        h.divide_by_2_exact();
        let j = Clone::clone(&w);
        let s = self.a().divide_exact(&w);
        let t = other.a().divide_exact(&w);
        let u = g.divide_exact(&w);
        let st = s.mul(&t);
        let (mu, nu) = t.mul_mod(&u, &st).solve_congruence(
            &h.mul_mod(&u, &st).add_mod(&s.mul_mod(&self.c(), &st), &st),
            &st,
        );
        let (lambda, _) = t
            .mul_mod(&nu, &s)
            .solve_congruence(&h.sub_mod(&t.mul_mod(&mu, &s), &s), &s);
        let k = mu.add(&nu.mul(&lambda));
        //println!("k={:?}, t={:?}, k*t={:?}", k, t, k.mul(&t));
        let l = k.mul(&t).sub(&h).divide_exact(&s);
        let m = t
            .mul(&u)
            .mul(&k)
            .sub(&h.mul(&u))
            .sub(&self.c().mul(&s))
            .divide_exact(&st);
        let b = j.mul(&u).sub(&k.mul(&t)).sub(&l.mul(&s));
        let c = k.mul(&l).sub(&j.mul(&m));
        Self::new(&st, &b, &c).reduce()
    }

    // For squaring https://www.michaelstraka.com/posts/classgroups/
    // optimization if discriminant is negative of a prime
    fn double(&self) -> Self
    where
        Self: Sized,
    {
        let (mu, _) = self.b().solve_congruence(&self.c(), &self.a());
        let a = self.a().sqr();
        let b = self.b().sub(&Z::from(2).mul(&self.a()).mul(&mu));
        let rhs = self.b().mul(&mu).sub(&self.c()).divide_exact(&self.a());
        let c = mu.sqr().sub(&rhs);
        Self::new(&a, &b, &c).reduce()
    }

    // TODO: this is the most expensive function, try windowing methods
    // TODO reduce is called more frequently than compose
    // We can use double and add with Shamir's window trick (q-ary decomposition)
    // See https://gite.lirmm.fr/crypto/bicycl/-/blob/master/src/bicycl/qfi.inl?ref_type=heads#L1162
    // https://github.com/jtcoolen/GLV_arkworks/blob/main/src/lib.rs#L84
    // https://github.com/jtcoolen/asymmetric_crypto/blob/master/elliptic_curves/ec_elgamal_codage_decodage.gp#L100
    // TODO does not work with negative exponent
    fn pow(&self, exponent: &Z) -> Self
    where
        Self: Sized + Clone,
    {
        println!("in pow");
        // naive double and add
        let mut res = self.identity();
        let n = exponent.bit_size();
        for i in (0..n).rev() {
            res = res.compose(&res); // TODO what about using double after checking that the disc is neg of prime?
            if exponent.get_bit(i) {
                res = res.compose(self);
            }
            println!("hello");
        }
        println!("out of pow");
        res
    }

    fn inverse(self) -> Self;

    fn to_bytes(&self) -> Vec<u8>;

    fn prime_form(discriminant: &Z, prime: &Z) -> Self
    where
        Self: Sized,
    {
        let a = prime.clone();
        let mut b = discriminant.sqrt_mod_prime(&prime).unwrap();
        if b.is_odd() != discriminant.is_odd() {
            /* not same parity */
            b = prime.sub(&b);
        }
        Self::new_with_discriminant(&a, &b, discriminant).reduce()
    }

    fn class_number_bound<R: CryptoRng + rand_core::RngCore, RZ: z::RandomZ<Z = Z>>(
        _rng: &mut R,
        discriminant: &Z,
    ) -> Z;

    fn prime_to(&self, l: &Z) -> Self;
    fn to_maximal_order(&self, l: &Z, DeltaK: &Z) -> BQF<Z>;

    fn kernel_representative(&self, l: &Z, DeltaK: &Z) -> Z;

    fn multiexp(X: &Vec<BQF<Z>>, e: &Vec<Z>) -> BQF<Z>;
}

#[derive(Debug, Clone, Serialize)]
#[warn(dead_code)]
#[derive(PartialEq)]
pub struct BQF<Z>
where
    Z: crate::z::Z,
{
    a: Z,
    b: Z,
    c: Z,
}

impl<Z: z::Z + std::fmt::Debug + std::clone::Clone + std::cmp::PartialEq> BinaryQuadraticForm<Z>
    for BQF<Z>
{
    fn new(a: &Z, b: &Z, c: &Z) -> Self {
        BQF {
            a: Clone::clone(&a),
            b: Clone::clone(&b),
            c: Clone::clone(&c),
        }
    }

    fn new_with_discriminant(a: &Z, b: &Z, discriminant: &Z) -> Self {
        let mut c = b.sqr().sub(discriminant).divide_exact(a);
        c.divide_by_4();
        BQF {
            a: Clone::clone(&a),
            b: Clone::clone(&b),
            c,
        }
    }

    fn a(&self) -> Z {
        self.a.clone()
    }

    fn b(&self) -> Z {
        self.b.clone()
    }

    fn c(&self) -> Z {
        self.c.clone()
    }

    fn equals(&self, other: &Self) -> bool {
        self.a.eq(&other.a) && self.b.eq(&other.b) && self.c.eq(&other.c)
    }

    fn discriminant(&self) -> Z {
        self.b.sqr().sub(&Z::from(4).mul(&self.a.mul(&self.c)))
    }

    fn identity(&self) -> Self {
        let disc = self.discriminant();
        let b = if self.b.is_odd() {
            Z::from(1)
        } else {
            Z::from(0)
        };
        let mut c = Clone::clone(&b.sub(&disc));
        c.divide_by_4();
        BQF {
            a: Z::from(1),
            b,
            c,
        }
    }

    fn inverse(self) -> Self {
        BQF {
            a: self.a,
            b: self.b.neg(),
            c: self.c,
        }
        .reduce()
    }

    // TODO check/test correctness and benchmark
    // TODO inplace operations?
    // TODO check for overflow
    // seems to be a bottleneck
    fn normalize(&self) -> Self {
        let z::EuclideanDivResult {
            mut quotient,
            mut remainder,
        } = self.b.euclidean_div_ceil(&self.a);
        if quotient.is_odd() {
            remainder = remainder.add(&self.a)
        };
        quotient.divide_by_2();

        let b = remainder.clone();

        remainder = self.b.add(&remainder);
        remainder.divide_by_2();
        let c = self.c.sub(&quotient.mul(&remainder));
        BQF {
            a: self.a.clone(),
            b,
            c,
        }
    }

    /*fn reduce(&self) -> Self {
        let mut n = self.normalize();
        while n.a.less_than_abs(&n.c) {
            n = n.rho();
        }
        if n.a.eq_abs(&n.c) && !n.b.is_positive() {
            n.b.oppose()
        }
        n
    }*/

    fn rho(&self) -> Self {
        BQF {
            a: self.c.clone(),
            b: self.b.clone().neg(),
            c: self.a.clone(),
        }
        .normalize()
    }

    fn reduce(&self) -> BQF<Z> {
        let mut n;
        if !self.is_normal() {
            n = self.normalize()
        } else {
            n = self.clone()
        };
        let mut cmp;
        while {
            cmp = n.a.compare(&n.c);
            cmp == Greater
        } {
            n = n.rho();
        }
        if cmp == Equal && !n.b.is_positive() {
            n.b.oppose();
        }
        n
    }

    fn is_normal(&self) -> bool {
        self.b.compare(&self.a) == Less && !(self.b.compare(&self.a.neg()) == Less)
    }

    fn is_reduced(&self) -> bool {
        self.a.compare(&self.c) == Less
            && !(self.a.eq(&self.c) && self.b.compare(&Z::zero()) == Less)
    }

    fn to_bytes(&self) -> Vec<u8> {
        // Convert each field to bytes
        let mut bytes = Vec::new();
        let a = self.c.to_bytes_be();
        bytes.extend_from_slice(&a.0);
        bytes.extend_from_slice(&[u8::from(a.1)]);
        let b = self.c.to_bytes_be();
        bytes.extend_from_slice(&b.0);
        bytes.extend_from_slice(&[u8::from(b.1)]);
        let c = self.c.to_bytes_be();
        bytes.extend_from_slice(&c.0);
        bytes.extend_from_slice(&[u8::from(c.1)]);
        bytes
    }

    fn class_number_bound<R: CryptoRng + rand_core::RngCore, RZ: z::RandomZ<Z = Z>>(
        _rng: &mut R,
        discriminant: &Z,
    ) -> Z {
        // TODO write the correct calculation
        let target = discriminant.abs().sqrt().sqrt().divide_exact(&Z::from(8));
        let delta = Z::from(0);
        RZ::sample_range(_rng, &target.sub(&delta), &target.add(&delta))
    }

    fn prime_to(&self, l: &Z) -> Self {
        let mut g = self.a().gcd(l);
        let mut a = self.a();
        let mut b = self.b();
        let mut c = self.c();
        if g.compare(&Z::from(1u64)) == Greater {
            g = self.c().gcd(l);
            if g.compare(&Z::from(1u64)) == Greater {
                // Transform f into (a + b + c, -b - 2a, a)
                c = c.add(&self.a());
                c = c.add(&self.b());
                b = b.add(&self.a());
                b = b.add(&self.a());
                b = b.neg();
                std::mem::swap(&mut a, &mut c);
            } else {
                // c is coprime to l: transform f into (c, -b, a)
                std::mem::swap(&mut a, &mut c);
                b = b.neg();
            }
        }
        // else do nothing if a is already coprime to l
        BQF::new(&a, &b, &c)
    }

    fn to_maximal_order(&self, l: &Z, DeltaK: &Z) -> BQF<Z> {
        let new_self = self.prime_to(l);

        let (_, g0, g1) = l.extended_gcd(&new_self.a());

        let mut b = new_self.b().mul(&g0);
        b = b.add(&new_self.a().mul(&g1));

        BQF::new_with_discriminant(&new_self.a(), &b, DeltaK)
    }

    fn kernel_representative(&self, l: &Z, DeltaK: &Z) -> Z {
        let mut tmp0 = Z::default();
        let mut g0 = Z::from(1u64);
        let mut g1 = Z::from(0u64);

        let mut ft = self.clone();
        ft.to_maximal_order(l, DeltaK);

        let mut ft = ft.normalize();
        while ft.a().abs().compare(&ft.c().abs()) == Greater {
            tmp0 = g1.mul(&DeltaK);
            g1 = g1.mul(&ft.b());
            g1 = g1.add(&g0);
            g0 = g0.mul(&ft.b());
            g0 = g0.add(&tmp0.clone());

            ft = ft.rho();
        }

        if !ft.a().eq(&Z::from(1u64)) || !ft.b().eq(&Z::from(1u64)) {
            panic!("The form is not in the kernel")
        }

        let tmp1 = g0.gcd(&g1);
        g0 = g0.divide_exact(&tmp1);
        g1 = g1.divide_exact(&tmp1);

        tmp0 = g0.invert_mod(l).unwrap();
        g1 = g1.neg();
        tmp0 = tmp0.mul_mod(&g1, l);

        tmp0
    }

    fn multiexp(X: &Vec<BQF<Z>>, e: &Vec<Z>) -> BQF<Z> {
        println!("in multiexp");
        // Check for size inconsistencies or empty vectors
        if X.len() != e.len() || X.is_empty() {
            panic!("invalid size");
        }

        let blank = BQF::new(&Z::from(1), &Z::from(1), &Z::from(1));
        let n = X.len();
        let mut S = blank.clone();
        let mut R = blank.clone();
        let mut B = vec![blank.clone(); 16];
        let mut P = blank.clone(); // Initialize P

        // Find the largest element in 'e'
        let mut mt = e[0].clone();
        for i in 1..n {
            if e[i].compare(&mt) == Greater {
                mt = e[i].clone();
            }
        }

        let nb = (mt.bit_size() + 3) / 4;

        // Implementing Pippenger's algorithm
        for i in (0..nb).rev() {
            // Reset the array B for each iteration
            for j in 0..16 {
                B[j] = blank.clone();
            }

            for j in 0..n {
                mt = e[j].clone();
                Z::divide_pow2(&mut mt, (4 * i) as usize);
                let mut res = mt.clone();
                res.rem_trunc_inplace(&Z::from(16));

                let vv = res; // Assuming appropriate conversion
                let mut array = [0u8; std::mem::size_of::<usize>()];
                let bb = vv.to_bytes_be();
                if bb.0.len() == 1 {
                    array[0] = bb.0[0];
                }

                let k = usize::from_ne_bytes(array);

                if B[k] == blank {
                    B[k] = X[j].clone();
                } else {
                    B[k] = BQF::compose(&B[k], &X[j]);
                }
            }

            R = blank.clone();
            S = blank.clone();

            for j in (1..=15).rev() {
                if B[j] != blank {
                    if R == blank {
                        R = B[j].clone();
                    } else {
                        R = R.compose(&B[j]);
                    }
                }

                if R != blank {
                    if S == blank {
                        S = R.clone();
                    } else {
                        S = S.compose(&R);
                    }
                }
            }

            if P != blank {
                for _ in 0..4 {
                    P = P.compose(&P);
                }
            }

            if S != blank {
                if P == blank {
                    P = S.clone();
                } else {
                    P = P.compose(&S);
                }
            }
        }

        P.reduce()
    }
    // TODO (harder): implement compose, double, pow
    // reverse-engineer their implementation
    //https://gite.lirmm.fr/crypto/bicycl/-/blob/master/src/bicycl/qfi.inl?ref_type=heads#L621

    // TODO special algo for exponentiations in F: https://eprint.iacr.org/2022/1466.pdf
}

fn normalize2<Z: z::Z + Clone>(x: BQF<Z>) -> BQF<Z> {
    // assume delta<0 and a>0
    let a_sub_b = x.a.sub(&x.b);
    let s_f = a_sub_b.div_floor(&Z::from(2).mul(&x.a));

    BQF {
        a: x.a.clone(),
        b: x.b.add(&Z::from(2).mul(&s_f).mul(&x.a)),
        c: x.a.mul(&s_f.sqr()).add(&x.b.mul(&s_f)).add(&x.c),
    }
}

fn rho2<Z: z::Z + Clone>(x: &BQF<Z>) -> BQF<Z> {
    let qf_new = BQF {
        a: x.c.clone(),
        b: x.b.clone().neg(),
        c: x.a.clone(),
    };
    normalize2(qf_new)
}

fn is_normal2<Z: z::Z>(x: &BQF<Z>) -> bool {
    x.b.less_than(&x.a) && !(x.b.less_than(&x.a.neg()))
}

fn is_reduced2<Z: z::Z + PartialEq>(x: &BQF<Z>) -> bool {
    //is_normal2(x) &&
    x.a.less_than(&x.c) && !(x.a.eq(&x.c) && x.b.less_than(&Z::zero()))
}

fn reduce2<Z: z::Z + Clone + std::cmp::PartialEq>(x: BQF<Z>) -> BQF<Z> {
    let mut h: BQF<Z>;
    let mut h_new = x.clone();
    if !is_normal2(&x) {
        h_new = normalize2(x);
    }
    h = h_new;
    while !is_reduced2(&h) {
        h = rho2(&h)
    }
    h
}

// TODO instantiate with BQF<Bignum4096> for a discriminant of 1827 bits
// security level of 128 bits
// since |b|<=|a|<= sqrt(|D|/3) and |c|<=|D| the coefficients of the form fit in a 4096-bit big num
// TODO check that the operations do not overflow!
