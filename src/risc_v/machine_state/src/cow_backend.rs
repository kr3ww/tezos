// SPDX-FileCopyrightText: 2023 TriliTech <contact@trili.tech>
//
// SPDX-License-Identifier: MIT

#[cfg(test)]
mod tests {
    use std::{collections::hash_map::RandomState, error::Error, hash::BuildHasher};

    struct Rng {
        state: RandomState,
        acc: u64,
    }

    impl Rng {
        fn new(seed: u64) -> Self {
            Self {
                state: RandomState::new(),
                acc: seed,
            }
        }

        fn next(&mut self) -> u64 {
            let acc = self.state.hash_one(self.acc);
            self.acc = acc;
            acc
        }
    }

    macro_rules! time {
        ($name:expr, $code:block) => {{
            let t = std::time::SystemTime::now();
            let r = { $code };
            eprintln!("> '{}' took {:?}", $name, t.elapsed().unwrap());
            r
        }};
    }

    unsafe fn foo() -> Result<(), Box<dyn Error>> {
        let mut rng = Rng::new(1337);

        const SIZE: usize = 4 * 1024 * 1024 * 1024;

        let mut region = vec![0u8; SIZE];

        time!("fill region", {
            for ptr in
                std::slice::from_raw_parts_mut(region.as_mut_ptr().cast::<u64>(), region.len() / 8)
            {
                *ptr = rng.next();
            }
        });

        let cloned = time!("clone region", { region.clone() });

        time!("verify clone", {
            for (l, r) in std::iter::zip(region.iter(), cloned.iter()) {
                assert_eq!(l, r);
            }
        });

        Ok(())
    }

    #[test]
    fn test_foo() {
        unsafe { foo().expect("Works") }
    }
}
