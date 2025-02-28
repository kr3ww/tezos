// SPDX-FileCopyrightText: 2025 TriliTech <contact@trili.tech>
//
// SPDX-License-Identifier: MIT

use std::num::NonZeroU64;

use super::addr::VirtAddr;
use crate::{
    machine_state::memory::{PAGE_SIZE, Permissions},
    state_backend::{
        AllocatedOf, Atom, Cell, FnManager, ManagerBase, ManagerClone, ManagerRead, ManagerWrite,
        Ref,
    },
};

///
const OFFSET_MASK: u64 = PAGE_SIZE.get() - 1;

///
const PAGE_MASK: u64 = !OFFSET_MASK;

///
const ADDR_MIN: VirtAddr = VirtAddr::new(0x10000);

///
const BREAK_PAGES: u64 = 0x1000;

///
const BREAK_SIZE: u64 = PAGE_SIZE.get() * BREAK_PAGES;

///
const STACK_PAGES: u64 = 0x1000;

///
pub const STACK_SIZE: u64 = PAGE_SIZE.get() * STACK_PAGES;

///
#[derive(Debug, thiserror::Error)]
pub enum Error {
    ///
    #[error("Address is not aligned")]
    UnalignedAddress,

    ///
    #[error("Out of memory")]
    OutOfMemory,
}

impl From<Error> for super::error::Error {
    fn from(value: Error) -> Self {
        match value {
            Error::UnalignedAddress => super::error::Error::InvalidArgument,
            Error::OutOfMemory => super::error::Error::NoMemory,
        }
    }
}

pub type Result<T, E = Error> = std::result::Result<T, E>;

///
pub type MemoryMapperLayout = (
    Atom<VirtAddr>,
    Atom<VirtAddr>,
    Atom<VirtAddr>,
    Atom<VirtAddr>,
    Atom<VirtAddr>,
);

///
pub struct MemoryMapper<M: ManagerBase> {
    min_program_break: Cell<VirtAddr, M>,
    program_break: Cell<VirtAddr, M>,
    min_heap: Cell<VirtAddr, M>,
    heap_next_free: Cell<VirtAddr, M>,
    min_stack: Cell<VirtAddr, M>,
}

impl<M: ManagerBase> MemoryMapper<M> {
    ///
    pub fn bind(space: AllocatedOf<MemoryMapperLayout, M>) -> Self {
        Self {
            min_program_break: space.0,
            program_break: space.1,
            min_heap: space.2,
            heap_next_free: space.3,
            min_stack: space.4,
        }
    }

    ///
    pub fn struct_ref<'a, F: FnManager<Ref<'a, M>>>(
        &'a self,
    ) -> AllocatedOf<MemoryMapperLayout, F::Output> {
        (
            self.min_program_break.struct_ref::<F>(),
            self.program_break.struct_ref::<F>(),
            self.min_heap.struct_ref::<F>(),
            self.heap_next_free.struct_ref::<F>(),
            self.min_stack.struct_ref::<F>(),
        )
    }

    ///
    pub fn init_program_break(&mut self, address: VirtAddr)
    where
        M: ManagerWrite,
    {
        let Some(brk) = address.align_up(PAGE_SIZE) else {
            todo!()
        };

        self.min_program_break.write(brk);
        self.program_break.write(brk);

        let mmap = ADDR_MIN.max(brk + BREAK_SIZE);
        self.min_heap.write(mmap);
        self.heap_next_free.write(mmap);
    }

    ///
    pub fn init_stack_bottom(&mut self, memory_size: u64) -> (VirtAddr, VirtAddr)
    where
        M: ManagerWrite,
    {
        let max_stack = VirtAddr::from(memory_size);

        let min_stack = max_stack - STACK_SIZE;
        self.min_stack.write(min_stack);

        (min_stack, max_stack)
    }

    ///
    pub fn program_break(&self) -> VirtAddr
    where
        M: ManagerRead,
    {
        self.program_break.read()
    }

    ///
    pub fn set_program_break(&mut self, new: VirtAddr) -> Result<VirtAddr>
    where
        M: ManagerRead + ManagerWrite,
    {
        let min = self.min_program_break.read();
        let max = self.min_heap.read();
        let new = new.max(min).min(max);

        self.program_break.write(new);

        Ok(new)
    }

    ///
    pub fn map_fixed(&mut self, addr: VirtAddr, len: NonZeroU64) -> Result<VirtAddr>
    where
        M: ManagerRead + ManagerWrite,
    {
        if !addr.is_aligned(PAGE_SIZE) {
            return Err(Error::UnalignedAddress);
        };

        let len = (len.get() + OFFSET_MASK) & PAGE_MASK;

        let brk = self.program_break.read();
        let min_brk = self.min_program_break.read();
        let addr_after = addr + len;

        // We only allow fixed mappings in the break area
        if addr_after > brk || addr < min_brk {
            return Err(Error::OutOfMemory);
        }

        Ok(addr)
    }

    ///
    pub fn map(&mut self, _addr_hint: u64, len: NonZeroU64) -> Result<VirtAddr>
    where
        M: ManagerRead + ManagerWrite,
    {
        // Make a multiple of page size
        let len = (len.get() + OFFSET_MASK) & PAGE_MASK;

        let addr = self.heap_next_free.read();
        let new_next = addr + len;

        // Cannot allocate beyond the mmap area which terminates at the lowest stack address
        let max = self.min_stack.read();

        if new_next > max {
            return Err(Error::OutOfMemory);
        }

        self.heap_next_free.write(new_next);

        Ok(addr)
    }
}

impl<M: ManagerClone> Clone for MemoryMapper<M> {
    fn clone(&self) -> Self {
        Self {
            min_program_break: self.min_program_break.clone(),
            program_break: self.program_break.clone(),
            min_heap: self.min_heap.clone(),
            heap_next_free: self.heap_next_free.clone(),
            min_stack: self.min_stack.clone(),
        }
    }
}

///
const PROT_READ: u64 = 0b1;

///
const PROT_WRITE: u64 = 0b10;

///
const PROT_EXEC: u64 = 0b100;

impl Permissions {
    ///
    pub fn from_arg(value: u64) -> Option<Self> {
        const READ_WRITE: u64 = PROT_READ | PROT_WRITE;
        const READ_EXEC: u64 = PROT_READ | PROT_EXEC;
        const READ: u64 = PROT_READ;
        const WRITE: u64 = PROT_WRITE;
        const NONE: u64 = 0;

        match value {
            READ_WRITE => Some(Self::ReadWrite),
            READ_EXEC => Some(Self::ReadExec),
            READ => Some(Self::Read),
            WRITE => Some(Self::Write),
            NONE => Some(Self::None),

            // Unknown protections value
            _ => None,
        }
    }
}

///
const MAP_PRIVATE: u64 = 0x2;

///
const MAP_ANON: u64 = 0x20;

///
const MAP_FIXED: u64 = 0x10;

///
const MAP_PRIVATE_ANON: u64 = MAP_PRIVATE | MAP_ANON;

///
const MAP_PRIVATE_ANON_FIXED: u64 = MAP_PRIVATE | MAP_ANON | MAP_FIXED;

///
pub enum MemoryMapMode {
    PrivateAnon,
    PrivateAnonFixed,
}

impl MemoryMapMode {
    ///
    pub fn from_arg(flags: u64) -> Option<Self> {
        match flags {
            MAP_PRIVATE_ANON => Some(Self::PrivateAnon),
            MAP_PRIVATE_ANON_FIXED => Some(Self::PrivateAnonFixed),
            _ => None,
        }
    }
}
