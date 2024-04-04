// SPDX-FileCopyrightText: 2024 TriliTech <contact@trili.tech>
//
// SPDX-License-Identifier: MIT

//! Time-travelling backend for the risc-v debugger

use std::{
    collections::LinkedList,
    marker::PhantomData,
    mem::{size_of, size_of_val, transmute},
    pin::Pin,
    slice::from_raw_parts, ops::{DerefMut, Deref}, cell::UnsafeCell, iter::repeat,
};

use im::Vector;
use risc_v_interpreter::state_backend::{
    AllocatedOf, Backend, BackendManagement, DynRegion, Elem, Layout, Location, Manager, PlacedOf,
    Region,
};

#[derive(Debug)]
pub struct TimeTravelRegion<'backend, E, const LEN: usize> {
    backing_storage: *const *mut Vector<u8>,
    offset: usize,
    phantom: PhantomData<&'backend E>,
}

impl<'backend, E: Elem, const LEN: usize> Region for TimeTravelRegion<'backend, E, LEN> {
    type Elem = E;

    const LEN: usize = LEN;

    fn read(&self, index: usize) -> Self::Elem {
        let mut bytes = vec![0; size_of::<Self::Elem>()].into_boxed_slice();

        let offset = self.offset + index * bytes.len();
        // eprintln!(
        //     "[TRACE]: {:?} {:?} {:?} | offset {:?}",
        //     self.offset,
        //     index,
        //     bytes.len(),
        //     offset
        // );

        let focus = unsafe { &**self.backing_storage }
            .focus()
            .narrow(offset..offset + bytes.len());

        for (i, b) in focus.into_iter().enumerate() {
            bytes[i] = *b;
        }

        if self.offset == 33296 {
            eprintln!("[PC]: read pc@{index}, bytes: {bytes:?}, {offset}");
        }

        let elem: &[Self::Elem] =
            unsafe { from_raw_parts(bytes.as_ref() as *const [u8] as *const Self::Elem, 1) };
        let mut elem = elem[0];

        elem.from_stored_in_place();

        eprintln!("[TRACE]: read {elem:?}@{index} in {self:?}",);

        elem
    }

    fn read_all(&self) -> Vec<Self::Elem> {
        eprintln!("[TRACE]: read_all in {self:?}");
        let mut bytes = vec![0; size_of::<Self::Elem>() * <Self as Region>::LEN].into_boxed_slice();

        let focus = unsafe { &**self.backing_storage }
            .focus()
            .narrow(self.offset..self.offset + bytes.len());

        for (i, b) in focus.into_iter().enumerate() {
            bytes[i] = *b;
        }

        let elems: &[Self::Elem] = unsafe {
            from_raw_parts(
                bytes.as_ref() as *const [u8] as *const Self::Elem,
                <Self as Region>::LEN,
            )
        };
        let mut elems = elems.to_vec();
        for e in elems.iter_mut() {
            e.from_stored_in_place();
        }

        elems
    }

    fn read_some(&self, offset: usize, buffer: &mut [Self::Elem]) {
        eprintln!("[TRACE]: read_some {offset} in {self:?}");
        let offset = self.offset + offset * size_of::<Self::Elem>();
        let mut bytes = vec![0; size_of::<Self::Elem>() * buffer.len()].into_boxed_slice();

        let focus = unsafe { &**self.backing_storage }
            .focus()
            .narrow(offset..offset + bytes.len());

        for (i, b) in focus.into_iter().enumerate() {
            bytes[i] = *b;
        }

        let elems: &[Self::Elem] = unsafe {
            from_raw_parts(
                bytes.as_ref() as *const [u8] as *const Self::Elem,
                buffer.len(),
            )
        };

        let mut elems = elems.to_vec();
        for (from, to) in elems.iter_mut().zip(buffer.iter_mut()) {
            from.from_stored_in_place();
            *to = *from;
        }
    }

    fn write(&mut self, index: usize, value: Self::Elem) {
        eprintln!("[TRACE]: write {value:?}@{index} in {self:?}",);

        let mut value = vec![value].into_boxed_slice();
        value[0].to_stored_in_place();

        let bytes: &[Self::Elem] = value.as_ref();

        let bytes: &[u8] = unsafe {
            from_raw_parts(
                bytes as *const [Self::Elem] as *const u8,
                size_of::<Self::Elem>(),
            )
        };

        let offset = self.offset + index * bytes.len();
        let mut focus = unsafe { &mut **self.backing_storage }
            .focus_mut()
            .narrow(offset..offset + bytes.len());

        for (i, b) in bytes.iter().enumerate() {
            focus.set(i, *b).unwrap();
        }

        if self.offset == 33296 {
            eprintln!("[PC]: wrote pc@{index}, bytes: {bytes:?}, {offset}");
        }
    }

    fn write_all(&mut self, value: &[E]) {
        for (idx, v) in value.iter().enumerate() {
            Region::write(self, idx, *v);
        }
    }

    fn write_some(&mut self, index: usize, buffer: &[E]) {
        for (idx, v) in buffer.iter().enumerate() {
            Region::write(self, index + idx, *v);
        }
    }

    fn replace(&mut self, index: usize, value: Self::Elem) -> Self::Elem {
        let got = Region::read(self, index);
        Region::write(self, index, value);
        got
    }
}

pub struct TimeTravelRegionRO<'backend, E: Elem, const LEN: usize> {
    backing_storage: &'backend Vector<u8>,
    offset: usize,
    phantom: PhantomData<E>,
}

impl<'backend, E: Elem, const LEN: usize> Region for TimeTravelRegionRO<'backend, E, LEN> {
    type Elem = E;

    const LEN: usize = LEN;

    fn read(&self, index: usize) -> Self::Elem {
        let mut bytes = vec![0; size_of::<Self::Elem>()].into_boxed_slice();

        let offset = self.offset + index * bytes.len();

        let focus = self.backing_storage.focus().narrow(offset..bytes.len());

        for (i, b) in focus.into_iter().enumerate() {
            bytes[i] = *b;
        }

        let elem: Box<[Self::Elem]> = unsafe { transmute(bytes) };
        let mut elem = elem[0];

        elem.from_stored_in_place();
        elem
    }

    fn read_all(&self) -> Vec<Self::Elem> {
        let mut bytes = vec![0; size_of::<Self::Elem>() * Self::LEN].into_boxed_slice();

        let focus = self
            .backing_storage
            .focus()
            .narrow(self.offset..bytes.len());

        for (i, b) in focus.into_iter().enumerate() {
            bytes[i] = *b;
        }

        let elems: Box<[Self::Elem]> = unsafe { transmute(bytes) };
        let mut elems = elems.to_vec();
        for e in elems.iter_mut() {
            e.from_stored_in_place();
        }

        elems
    }

    fn read_some(&self, offset: usize, buffer: &mut [Self::Elem]) {
        let offset = self.offset + offset * size_of::<Self::Elem>();
        let mut bytes = vec![0; size_of::<Self::Elem>() * buffer.len()].into_boxed_slice();

        let focus = self.backing_storage.focus().narrow(offset..bytes.len());

        for (i, b) in focus.into_iter().enumerate() {
            bytes[i] = *b;
        }

        let elems: Box<[Self::Elem]> = unsafe { transmute(bytes) };
        let mut elems = elems.to_vec();
        for (from, to) in elems.iter_mut().zip(buffer.iter_mut()) {
            from.from_stored_in_place();
            *to = *from;
        }
    }

    #[allow(unused)]
    fn write(&mut self, index: usize, value: Self::Elem) {
        panic!("RO");
    }

    #[allow(unused)]
    fn write_all(&mut self, value: &[E]) {
        panic!("RO");
    }

    #[allow(unused)]
    fn write_some(&mut self, index: usize, buffer: &[E]) {
        panic!("RO");
    }

    #[allow(unused)]
    fn replace(&mut self, index: usize, value: Self::Elem) -> Self::Elem {
        panic!("RO");
    }
}

impl<'backend, const LEN: usize> DynRegion for TimeTravelRegion<'backend, u8, LEN> {
    const LEN: usize = LEN;

    fn read<E: Elem>(&self, address: usize) -> E {
        assert!(address + size_of::<E>() <= <Self as DynRegion>::LEN);

        let mut bytes = vec![0; size_of::<E>()];

        Region::read_some(self, self.offset + address, bytes.as_mut_slice());

        let elem: &[E] = unsafe { from_raw_parts(bytes.as_slice() as *const [u8] as *const E, 1) };

        let mut elem = elem[0];
        elem.from_stored_in_place();

        elem
    }

    fn write<E: Elem>(&mut self, address: usize, value: E) {
        assert!(address + size_of::<E>() <= <Self as DynRegion>::LEN);

        let mut value = vec![value];
        value[0].to_stored_in_place();

        let bytes: &[u8] = unsafe {
            from_raw_parts(
                value.as_slice() as *const [E] as *const u8,
                size_of::<E>(),
            )
        };

        self.write_some(self.offset + address, &bytes);
    }

    fn write_all<E: Elem>(&mut self, address: usize, values: &[E]) {
        assert!(address + size_of_val(values) <= <Self as DynRegion>::LEN);

        for (i, v) in values.iter().enumerate() {
            DynRegion::write(self, address + i * size_of::<E>(), *v);
        }
    }
}

impl<'backend, const LEN: usize> DynRegion for TimeTravelRegionRO<'backend, u8, LEN> {
    const LEN: usize = LEN;

    fn read<E: Elem>(&self, address: usize) -> E {
        assert!(address + size_of::<E>() <= <Self as DynRegion>::LEN);

        let mut bytes = vec![0; size_of::<E>()];

        Region::read_some(self, self.offset + address, bytes.as_mut_slice());

        let elem: Box<[E]> = unsafe { transmute(bytes.into_boxed_slice()) };

        let mut elem = elem[0];
        elem.from_stored_in_place();

        elem
    }

    #[allow(unused)]
    fn write<E: Elem>(&mut self, address: usize, value: E) {
        panic!("RO");
    }

    #[allow(unused)]
    fn write_all<E: Elem>(&mut self, address: usize, values: &[E]) {
        panic!("RO");
    }
}

/// Manager for time-travel storage
#[derive(Debug)]
pub struct TimeTravelManager<'backend> {
    backing_storage: &'backend *mut Vector<u8>,
}

impl<'backend> TimeTravelManager<'backend> {
    pub fn new(backing_storage: &'backend *mut Vector<u8>) -> Self {
        Self { backing_storage }
    }
}

impl<'backend> Manager for TimeTravelManager<'backend> {
    type Region<E: Elem, const LEN: usize> = TimeTravelRegion<'backend, E, LEN>;

    fn allocate_region<E: Elem, const LEN: usize>(
        &mut self,
        loc: Location<[E; LEN]>,
    ) -> Self::Region<E, LEN> {
        let v = TimeTravelRegion {
            offset: loc.offset(),
            phantom: PhantomData,
            backing_storage: self.backing_storage,
        };

        // eprintln!(
        //     "[TRACE]: allocating {loc:?} ref {:?} -> {:?} (len: {:?})",
        //     (&self.backing_storage) as *const &'backend mut Vector<u8>,
        //     self.backing_storage as *const Vector<u8>,
        //     unsafe { &*v.backing_storage }.len()
        // );

        v
    }

    type DynRegion<const LEN: usize> = TimeTravelRegion<'backend, u8, LEN>;

    fn allocate_dyn_region<const LEN: usize>(
        &mut self,
        loc: Location<[u8; LEN]>,
    ) -> Self::DynRegion<LEN> {
        self.allocate_region::<u8, LEN>(loc)
    }
}

pub struct TimeTravelManagerRO<'backend> {
    backing_storage: &'backend Vector<u8>,
    _lifetime: PhantomData<&'backend [u8]>,
}

impl<'backend> TimeTravelManagerRO<'backend> {
    pub fn new(backing_storage: &'backend Vector<u8>) -> Self {
        Self {
            backing_storage,
            _lifetime: PhantomData,
        }
    }
}

impl<'backend> Manager for TimeTravelManagerRO<'backend> {
    type Region<E: Elem, const LEN: usize> = TimeTravelRegionRO<'backend, E, LEN>;

    fn allocate_region<E: Elem, const LEN: usize>(
        &mut self,
        loc: Location<[E; LEN]>,
    ) -> Self::Region<E, LEN> {
        TimeTravelRegionRO {
            offset: loc.offset(),
            phantom: PhantomData,
            backing_storage: self.backing_storage,
        }
    }

    type DynRegion<const LEN: usize> = TimeTravelRegionRO<'backend, u8, LEN>;

    fn allocate_dyn_region<const LEN: usize>(
        &mut self,
        loc: Location<[u8; LEN]>,
    ) -> Self::DynRegion<LEN> {
        self.allocate_region::<u8, LEN>(loc)
    }
}

pub struct TimeTravelBackend<L> {
    current: UnsafeCell<Vector<u8>>,
    curr: *mut Vector<u8>,
    past_history: UnsafeCell<LinkedList<Vector<u8>>>,
    pd: PhantomData<L>,
}

#[allow(clippy::should_implement_trait)]
impl<L: Layout> TimeTravelBackend<L> {
    pub fn current(&self) -> &*mut Vector<u8> {
        &self.curr
    }

    pub fn current_ro(&self) -> &Vector<u8> {
        unsafe {&*self.current.get()}
    }
}

pub fn snapshot<L: Layout>(b: &Pin<Box<TimeTravelBackend<L>>>) {
    let c = b.current_ro().clone();

    unsafe {&mut *b.past_history.get()}.push_front(c);
}

pub fn step_back<L>(b: &Pin<Box<TimeTravelBackend<L>>>) {
    if let Some(c) = unsafe {&mut *b.past_history.get()}.pop_front() {
        unsafe { std::ptr::write(b.current.get(), c) }
    }
}

impl<L: Layout> BackendManagement for Pin<Box<TimeTravelBackend<L>>> {
    type Manager<'backend> = TimeTravelManager<'backend>;

    type ManagerRO<'backend> = TimeTravelManagerRO<'backend>;
}

impl<L: Layout> Backend for Pin<Box<TimeTravelBackend<L>>> {
    type Layout = L;

    fn new() -> (Self, L::Placed) {
        let placed = L::placed();

        // 1 GB
        let backing_storage = Vector::from_iter(repeat(0).take(1024 * 1024 * 1024));

        let mut backend = Box::new(TimeTravelBackend {
            current: UnsafeCell::new(backing_storage),
            curr: 0 as *mut _,
            past_history: LinkedList::new().into(),
            pd: PhantomData,
        });

        backend.curr = backend.current.get();

        (Box::into_pin(backend), placed.into_location())
    }

    fn allocate(
        &mut self,
        placed: PlacedOf<Self::Layout>,
    ) -> AllocatedOf<Self::Layout, Self::Manager<'_>> {
        let mut manager = TimeTravelManager::new(self.current());
        let res = L::allocate(&mut manager, placed);
        std::mem::forget(manager);
        res
    }

    fn allocate_ro(
        &self,
        placed: PlacedOf<Self::Layout>,
    ) -> AllocatedOf<Self::Layout, Self::ManagerRO<'_>> {
        let mut manager = TimeTravelManagerRO::new(self.current_ro());
        L::allocate(&mut manager, placed)
    }

    fn read(&self, index: usize, buffer: &mut [u8]) {
        let len = buffer.len();
        assert!(index <= self.current_ro().len() - len);

        self.current_ro()
            .focus()
            .narrow(index..index + len)
            .into_iter()
            .enumerate()
            .for_each(|(i, b)| buffer[i] = *b);
    }

    fn write(&mut self, index: usize, buffer: &[u8]) {
        let len = buffer.len();
        assert!(index <= self.current_ro().len() - len);

        unsafe { &mut *self.curr }
            .focus_mut()
            .narrow(index..index + len)
            .into_iter()
            .enumerate()
            .for_each(|(i, b)| *b = buffer[i]);
    }
}
