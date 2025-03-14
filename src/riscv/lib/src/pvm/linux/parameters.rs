// SPDX-FileCopyrightText: 2025 TriliTech <contact@trili.tech>
//
// SPDX-License-Identifier: MIT

use core::num::NonZeroU64;

use arbitrary_int::u7;

use super::MAIN_THREAD_ID;
use super::error::Error;
use crate::pvm::linux::MachineCoreState;
use crate::pvm::linux::MemoryConfig;
use crate::pvm::linux::registers;
use crate::state_backend::ManagerRead;
use crate::state_backend::ManagerWrite;

/// Size of the `sigset_t` type in bytes
///
/// As we're building a 64-bit system, the sigset should be 64-bit wide as well.
pub const SIGSET_SIZE: u64 = 8;

pub trait Wrap1<M>
where
    Error: From<<Self::Arg1 as TryFrom<u64>>::Error>,
{
    type Arg1: TryFrom<u64>;
    type R: Into<u64> + Copy;

    fn wrap1<F: FnOnce(Self::Arg1) -> Result<Self::R, Error>>(
        core: &mut MachineCoreState<impl MemoryConfig, M>,
        f: F,
    ) -> Result<Self::R, Error>
    where
        M: ManagerRead + ManagerWrite,
    {
        let arg = core.hart.xregisters.try_read::<Self::Arg1>(registers::a0)?;
        let result = f(arg)?;
        core.hart.xregisters.write(registers::a0, result.into());
        Ok(result)
    }
}

pub trait Wrap2<M>
where
    Error: From<<Self::Arg1 as TryFrom<u64>>::Error> + From<<Self::Arg2 as TryFrom<u64>>::Error>,
{
    type Arg1: TryFrom<u64>;
    type Arg2: TryFrom<u64>;
    type R: Into<u64> + Copy;

    fn wrap2<F: FnOnce(Self::Arg1, Self::Arg2) -> Result<Self::R, Error>>(
        core: &mut MachineCoreState<impl MemoryConfig, M>,
        f: F,
    ) -> Result<Self::R, Error>
    where
        M: ManagerRead + ManagerWrite,
    {
        let arg1 = core.hart.xregisters.try_read::<Self::Arg1>(registers::a0)?;
        let arg2 = core.hart.xregisters.try_read::<Self::Arg2>(registers::a1)?;
        let result = f(arg1, arg2)?;
        core.hart.xregisters.write(registers::a0, result.into());
        Ok(result)
    }
}

pub trait Wrap3<M>
where
    Error: From<<Self::Arg1 as TryFrom<u64>>::Error>
        + From<<Self::Arg2 as TryFrom<u64>>::Error>
        + From<<Self::Arg3 as TryFrom<u64>>::Error>,
{
    type Arg1: TryFrom<u64>;
    type Arg2: TryFrom<u64>;
    type Arg3: TryFrom<u64>;
    type R: Into<u64> + Copy;

    fn wrap3<F: FnOnce(Self::Arg1, Self::Arg2, Self::Arg3) -> Result<Self::R, Error>>(
        core: &mut MachineCoreState<impl MemoryConfig, M>,
        f: F,
    ) -> Result<Self::R, Error>
    where
        M: ManagerRead + ManagerWrite,
    {
        let arg1 = core.hart.xregisters.try_read::<Self::Arg1>(registers::a0)?;
        let arg2 = core.hart.xregisters.try_read::<Self::Arg2>(registers::a1)?;
        let arg3 = core.hart.xregisters.try_read::<Self::Arg3>(registers::a2)?;
        let result = f(arg1, arg2, arg3)?;
        core.hart.xregisters.write(registers::a0, result.into());
        Ok(result)
    }
}

pub trait Wrap4<M>
where
    Error: From<<Self::Arg1 as TryFrom<u64>>::Error>
        + From<<Self::Arg2 as TryFrom<u64>>::Error>
        + From<<Self::Arg3 as TryFrom<u64>>::Error>
        + From<<Self::Arg4 as TryFrom<u64>>::Error>,
{
    type Arg1: TryFrom<u64>;
    type Arg2: TryFrom<u64>;
    type Arg3: TryFrom<u64>;
    type Arg4: TryFrom<u64>;
    type R: Into<u64> + Copy;

    fn wrap4<F: FnOnce(Self::Arg1, Self::Arg2, Self::Arg3, Self::Arg4) -> Result<Self::R, Error>>(
        core: &mut MachineCoreState<impl MemoryConfig, M>,
        f: F,
    ) -> Result<Self::R, Error>
    where
        M: ManagerRead + ManagerWrite,
    {
        let arg1 = core.hart.xregisters.try_read::<Self::Arg1>(registers::a0)?;
        let arg2 = core.hart.xregisters.try_read::<Self::Arg2>(registers::a1)?;
        let arg3 = core.hart.xregisters.try_read::<Self::Arg3>(registers::a2)?;
        let arg4 = core.hart.xregisters.try_read::<Self::Arg4>(registers::a3)?;
        let result = f(arg1, arg2, arg3, arg4)?;
        core.hart.xregisters.write(registers::a0, result.into());
        Ok(result)
    }
}

pub trait Wrap5<M>
where
    Error: From<<Self::Arg1 as TryFrom<u64>>::Error>
        + From<<Self::Arg2 as TryFrom<u64>>::Error>
        + From<<Self::Arg3 as TryFrom<u64>>::Error>
        + From<<Self::Arg4 as TryFrom<u64>>::Error>
        + From<<Self::Arg5 as TryFrom<u64>>::Error>,
{
    type Arg1: TryFrom<u64>;
    type Arg2: TryFrom<u64>;
    type Arg3: TryFrom<u64>;
    type Arg4: TryFrom<u64>;
    type Arg5: TryFrom<u64>;
    type R: Into<u64> + Copy;

    fn wrap5<
        F: FnOnce(
            Self::Arg1,
            Self::Arg2,
            Self::Arg3,
            Self::Arg4,
            Self::Arg5,
        ) -> Result<Self::R, Error>,
    >(
        core: &mut MachineCoreState<impl MemoryConfig, M>,
        f: F,
    ) -> Result<Self::R, Error>
    where
        M: ManagerRead + ManagerWrite,
    {
        let arg1 = core.hart.xregisters.try_read::<Self::Arg1>(registers::a0)?;
        let arg2 = core.hart.xregisters.try_read::<Self::Arg2>(registers::a1)?;
        let arg3 = core.hart.xregisters.try_read::<Self::Arg3>(registers::a2)?;
        let arg4 = core.hart.xregisters.try_read::<Self::Arg4>(registers::a3)?;
        let arg5 = core.hart.xregisters.try_read::<Self::Arg5>(registers::a4)?;
        let result = f(arg1, arg2, arg3, arg4, arg5)?;
        core.hart.xregisters.write(registers::a0, result.into());
        Ok(result)
    }
}

pub trait Wrap6<M>
where
    Error: From<<Self::Arg1 as TryFrom<u64>>::Error>
        + From<<Self::Arg2 as TryFrom<u64>>::Error>
        + From<<Self::Arg3 as TryFrom<u64>>::Error>
        + From<<Self::Arg4 as TryFrom<u64>>::Error>
        + From<<Self::Arg5 as TryFrom<u64>>::Error>
        + From<<Self::Arg6 as TryFrom<u64>>::Error>,
{
    type Arg1: TryFrom<u64>;
    type Arg2: TryFrom<u64>;
    type Arg3: TryFrom<u64>;
    type Arg4: TryFrom<u64>;
    type Arg5: TryFrom<u64>;
    type Arg6: TryFrom<u64>;
    type R: Into<u64> + Copy;

    fn wrap6<
        F: FnOnce(
            Self::Arg1,
            Self::Arg2,
            Self::Arg3,
            Self::Arg4,
            Self::Arg5,
            Self::Arg6,
        ) -> Result<Self::R, Error>,
    >(
        core: &mut MachineCoreState<impl MemoryConfig, M>,
        f: F,
    ) -> Result<Self::R, Error>
    where
        M: ManagerRead + ManagerWrite,
    {
        let arg1 = core.hart.xregisters.try_read::<Self::Arg1>(registers::a0)?;
        let arg2 = core.hart.xregisters.try_read::<Self::Arg2>(registers::a1)?;
        let arg3 = core.hart.xregisters.try_read::<Self::Arg3>(registers::a2)?;
        let arg4 = core.hart.xregisters.try_read::<Self::Arg4>(registers::a3)?;
        let arg5 = core.hart.xregisters.try_read::<Self::Arg5>(registers::a4)?;
        let arg6 = core.hart.xregisters.try_read::<Self::Arg6>(registers::a5)?;
        let result = f(arg1, arg2, arg3, arg4, arg5, arg6)?;
        core.hart.xregisters.write(registers::a0, result.into());
        Ok(result)
    }
}

pub trait Wrap7<M>
where
    Error: From<<Self::Arg1 as TryFrom<u64>>::Error>
        + From<<Self::Arg2 as TryFrom<u64>>::Error>
        + From<<Self::Arg3 as TryFrom<u64>>::Error>
        + From<<Self::Arg4 as TryFrom<u64>>::Error>
        + From<<Self::Arg5 as TryFrom<u64>>::Error>
        + From<<Self::Arg6 as TryFrom<u64>>::Error>
        + From<<Self::Arg7 as TryFrom<u64>>::Error>,
{
    type Arg1: TryFrom<u64>;
    type Arg2: TryFrom<u64>;
    type Arg3: TryFrom<u64>;
    type Arg4: TryFrom<u64>;
    type Arg5: TryFrom<u64>;
    type Arg6: TryFrom<u64>;
    type Arg7: TryFrom<u64>;
    type R: Into<u64> + Copy;

    fn wrap7<
        F: FnOnce(
            Self::Arg1,
            Self::Arg2,
            Self::Arg3,
            Self::Arg4,
            Self::Arg5,
            Self::Arg6,
            Self::Arg7,
        ) -> Result<Self::R, Error>,
    >(
        core: &mut MachineCoreState<impl MemoryConfig, M>,
        f: F,
    ) -> Result<Self::R, Error>
    where
        M: ManagerRead + ManagerWrite,
    {
        let arg1 = core.hart.xregisters.try_read::<Self::Arg1>(registers::a0)?;
        let arg2 = core.hart.xregisters.try_read::<Self::Arg2>(registers::a1)?;
        let arg3 = core.hart.xregisters.try_read::<Self::Arg3>(registers::a2)?;
        let arg4 = core.hart.xregisters.try_read::<Self::Arg4>(registers::a3)?;
        let arg5 = core.hart.xregisters.try_read::<Self::Arg5>(registers::a4)?;
        let arg6 = core.hart.xregisters.try_read::<Self::Arg6>(registers::a5)?;
        let arg7 = core.hart.xregisters.try_read::<Self::Arg7>(registers::a6)?;
        let result = f(arg1, arg2, arg3, arg4, arg5, arg6, arg7)?;
        core.hart.xregisters.write(registers::a0, result.into());
        Ok(result)
    }
}

macro_rules! wrap1 {
    ($Syscall:ty, $M:ty, $core:expr, $f:expr) => {
        <$Syscall as parameters::Wrap1<$M>>::wrap1($core, $f)
    };
}
pub(crate) use wrap1;

macro_rules! wrap2 {
    ($Syscall:ty, $M:ty, $core:expr, $f:expr) => {
        <$Syscall as parameters::Wrap2<$M>>::wrap2($core, $f)
    };
}
pub(crate) use wrap2;

macro_rules! wrap3 {
    ($Syscall:ty, $M:ty, $core:expr, $f:expr) => {
        <$Syscall as parameters::Wrap3<$M>>::wrap3($core, $f)
    };
}
pub(crate) use wrap3;

macro_rules! wrap4 {
    ($Syscall:ty, $M:ty, $core:expr, $f:expr) => {
        <$Syscall as parameters::Wrap4<$M>>::wrap4($core, $f)
    };
}
pub(crate) use wrap4;

macro_rules! wrap5 {
    ($Syscall:ty, $M:ty, $core:expr, $f:expr) => {
        <$Syscall as parameters::Wrap5<$M>>::wrap5($core, $f)
    };
}
pub(crate) use wrap5;

macro_rules! wrap6 {
    ($Syscall:ty, $M:ty, $core:expr, $f:expr) => {
        <$Syscall as parameters::Wrap6<$M>>::wrap6($core, $f)
    };
}
pub(crate) use wrap6;

macro_rules! wrap7 {
    ($Syscall:ty, $M:ty, $core:expr, $f:expr) => {
        <$Syscall as parameters::Wrap7<$M>>::wrap7($core, $f)
    };
}
pub(crate) use wrap7;

pub struct SetTidAddress;

impl<M: ManagerRead + ManagerWrite> Wrap1<M> for SetTidAddress {
    type Arg1 = u64;
    type R = u64;
}

/// The status of the program upon exit. While the C standard specifies that this should be equal
/// to EXIT_SUCCESS or EXIT_FAILURE, this is rarely enforeced, and can be any int - where `0`
/// indicates success
pub struct ExitStatus(u64);

impl TryFrom<u64> for ExitStatus {
    type Error = Error;

    fn try_from(value: u64) -> Result<Self, Self::Error> {
        Ok(ExitStatus(value))
    }
}

impl ExitStatus {
    /// Extract the exit code from the status stored in this type
    pub fn exit_code(&self) -> u64 {
        self.0
    }
}

pub struct Exit;

impl<M: ManagerRead + ManagerWrite> Wrap1<M> for Exit {
    type Arg1 = ExitStatus;
    type R = u64;
}

/// Known to be a valid thread ID. As we currently only support single-thread execution, this will
/// be the main thread.
pub struct MainThreadId;

impl TryFrom<u64> for MainThreadId {
    type Error = Error;

    fn try_from(value: u64) -> Result<Self, Self::Error> {
        // We only support exiting the main thread
        if value != MAIN_THREAD_ID {
            return Err(Error::Search);
        }
        Ok(MainThreadId)
    }
}

/// A signal passed to a thread, see `tkill(2)`
pub struct Signal(u7);

impl TryFrom<u64> for Signal {
    type Error = Error;

    fn try_from(value: u64) -> Result<Self, Self::Error> {
        Ok(Signal(u7::try_new(value.try_into()?)?))
    }
}

impl Signal {
    /// Extract the exit code from the signal stored in this type
    pub fn exit_code(&self) -> u64 {
        // Setting bit 2^7 of the exit code indicates that the process was killed by a signal
        const EXIT_BY_SIGNAL: u8 = 1 << 7;

        (EXIT_BY_SIGNAL | self.0.value()) as u64
    }
}

pub struct Tkill;

impl<M: ManagerRead + ManagerWrite> Wrap2<M> for Tkill {
    type Arg1 = MainThreadId;
    type Arg2 = Signal;
    type R = u64;
}

/// An address of a signal action in the VM memory
pub struct SignalAction(pub NonZeroU64);

impl TryFrom<u64> for SignalAction {
    type Error = Error;

    fn try_from(value: u64) -> Result<Self, Self::Error> {
        match NonZeroU64::new(value) {
            Some(old_action) => Ok(SignalAction(old_action)),
            _ => Err(Error::InvalidArgument),
        }
    }
}

impl SignalAction {
    /// Extract the address of the signal action in the VM memory
    pub fn address(&self) -> u64 {
        self.0.get()
    }
}

/// A valid size of `sigset_t`
pub struct SigsetTSizeEightBytes;

impl TryFrom<u64> for SigsetTSizeEightBytes {
    type Error = Error;

    fn try_from(value: u64) -> Result<Self, Self::Error> {
        // As we're implementing a 64-bit system, the size of `sigset_t` must be 8 bytes.
        // This is an assumption which is used in the remainder of the function body.
        match value {
            SIGSET_SIZE => Ok(SigsetTSizeEightBytes),
            _ => Err(Error::InvalidArgument),
        }
    }
}

/// A valid file descriptor, see write(2)
pub enum FileDescriptorWriteable {
    StandardOutput,
    StandardError,
}

impl TryFrom<u64> for FileDescriptorWriteable {
    type Error = Error;

    fn try_from(value: u64) -> Result<Self, Self::Error> {
        // Check if the file descriptor is valid and can be written to.
        // In our case, it's just standard output (1) and standard error (2).
        match value {
            1 => Ok(FileDescriptorWriteable::StandardOutput),
            2 => Ok(FileDescriptorWriteable::StandardError),
            _ => Err(Error::BadFileDescriptor),
        }
    }
}

/// The number (count) of file descriptors
pub struct FileDescriptorCount(u64);

/// Hard limit on the number of file descriptors that a system call can work with
///
/// We also use this constant to implictly limit how much memory can be associated with a system
/// call. For example, `ppoll` takes a pointer to an array of `struct pollfd`. If we don't limit
/// the length of that array, then we might read an arbitrary amount of memory. This impacts the
/// proof size dramatically as everything read would also be in the proof.
const RLIMIT_NOFILE: u64 = 512;

impl TryFrom<u64> for FileDescriptorCount {
    type Error = Error;

    fn try_from(value: u64) -> Result<Self, Self::Error> {
        // Enforce a limit on the number of file descriptors to prevent proof-size explosion.
        // This is akin to enforcing RLIMIT_NOFILE in a real system.
        if value > RLIMIT_NOFILE {
            return Err(Error::InvalidArgument);
        }
        Ok(FileDescriptorCount(value))
    }
}

impl FileDescriptorCount {
    /// Extract the file descriptor count as a [`u64`].
    pub fn count(&self) -> u64 {
        self.0
    }
}
