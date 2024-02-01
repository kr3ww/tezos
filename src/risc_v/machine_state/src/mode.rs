// SPDX-FileCopyrightText: 2023 TriliTech <contact@trili.tech>
//
// SPDX-License-Identifier: MIT

use crate::{
    backend::{self, Cell},
    csregisters::Privilege,
};

/// Modes the hardware state can be in when running code
#[derive(Debug, PartialEq, PartialOrd, Eq, Copy, Clone)]
#[repr(u8)]
pub enum Mode {
    User = 0b000,
    Supervisor = 0b001,
    Machine = 0b011,
    Debug = 0b100,
}

impl Mode {
    /// Obtain the corresponding [`Privilege`] for [`Mode`].
    pub fn privilege(&self) -> Privilege {
        match self {
            Mode::User => Privilege::Unprivileged,
            Mode::Supervisor => Privilege::Supervisor,
            Mode::Machine => Privilege::Machine,
            Mode::Debug => Privilege::Machine,
        }
    }
}

impl TryFrom<u8> for Mode {
    type Error = String;

    fn try_from(value: u8) -> Result<Self, Self::Error> {
        let x = match value {
            0 => Mode::User,
            1 => Mode::Supervisor,
            3 => Mode::Machine,
            4 => Mode::Debug,
            _ => return Err(format!("Invalid value for Mode: {}", value)),
        };

        Ok(x)
    }
}

/// Hart mode
pub struct ModeCell<M: backend::Manager> {
    cell: Cell<u8, M>,
}

impl<M: backend::Manager> ModeCell<M> {
    #[inline(always)]
    pub fn write(&mut self, mode: Mode) {
        self.cell.write(mode as u8)
    }

    #[inline(always)]
    pub fn read(&self) -> Mode {
        let data = self.cell.read();
        Mode::try_from(data).unwrap()
    }
}

/// Layout for [Mode]
pub type ModeLayout = backend::Atom<u8>;

impl<M: backend::Manager> ModeCell<M> {
    /// Bind the mode cell to the given allocated space.
    pub fn bind(space: backend::AllocatedOf<ModeLayout, M>) -> Self {
        Self { cell: space }
    }

    /// Reset the given space to its initial state.
    pub fn reset(&mut self, mode: Mode) {
        self.write(mode);
    }
}

#[cfg(test)]
pub mod tests {
    use crate::{
        backend::{
            tests::{randomise_backend, read_backend, TestBackendFactory},
            Backend, Layout,
        },
        mode::{Mode, ModeCell, ModeLayout},
    };
    use std::cell::RefCell;

    pub fn test_mode(factory: &mut impl TestBackendFactory) {
        test_mode_read_write(factory);
        test_mode_reset(factory);
    }

    fn test_mode_reset<B: TestBackendFactory>(factory: &mut B) {
        let test = RefCell::new(|mode: Mode| {
            let mut backend1 = factory.make::<ModeLayout>();
            randomise_backend(&mut backend1);
            let data1 = read_backend(&backend1);

            let mut backend2 = factory.make::<ModeLayout>();
            while data1 == read_backend(&backend2) {
                randomise_backend(&mut backend2);
            }

            {
                let mut mode1 =
                    ModeCell::bind(backend1.allocate(ModeLayout::placed().into_location()));
                mode1.reset(mode);
            }

            {
                let mut mode2 =
                    ModeCell::bind(backend2.allocate(ModeLayout::placed().into_location()));
                mode2.reset(mode);
            }

            assert_eq!(read_backend(&backend1), read_backend(&backend2));
        });

        let strat = proptest::prop_oneof![
            proptest::strategy::Just(Mode::Debug),
            proptest::strategy::Just(Mode::Machine),
            proptest::strategy::Just(Mode::Supervisor),
            proptest::strategy::Just(Mode::User)
        ];

        proptest::proptest!(|(mode in strat)| test.borrow_mut()(mode));
    }

    fn test_mode_read_write(factory: &mut impl TestBackendFactory) {
        let mut backend = factory.make::<ModeLayout>();

        let test_mode = |mode| {
            let first_value = mode;
            let offset = {
                let loc = ModeLayout::placed().into_location();
                let offset = loc.offset();
                let mut inst = ModeCell::bind(backend.allocate(loc));

                inst.write(first_value);
                assert_eq!(inst.read(), first_value);

                offset
            };

            let first_value_read = &mut [72u8];
            backend.read(offset, first_value_read);
            let value_read = first_value_read[0];
            assert_eq!(Mode::try_from(value_read), Ok(first_value));
        };

        [Mode::Debug, Mode::Machine, Mode::Supervisor, Mode::User].map(test_mode);

        assert!(Mode::try_from(42).is_err());
    }
}
