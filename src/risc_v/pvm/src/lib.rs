mod state;

use risc_v_interpreter::{
    add,
    state_backend::{memory_backend::InMemoryBackend, Backend},
};
use state::{Pvm, PvmLayout};

#[no_mangle]
pub extern "C" fn octez_risc_v_add(left: usize, right: usize) -> usize {
    add(left, right)
}

pub fn demo_flaw() {
    let (backend, placed) = InMemoryBackend::<PvmLayout>::new();

    let alloc = backend.allocate_ro(placed.clone());

    // This will panic
    // Pvm::bind(alloc).reset();
    let pvm = &Pvm::bind(alloc);

    // This call borrows `pvm` immutably. However, `backend` needs to be mutable in the first place.
    let status = pvm.status();

    let mut backend = backend;
    let alloc = backend.allocate(placed);
    let mut pvm2 = Pvm::bind(alloc);

    pvm2.reset();

    // Uncomment to prevent mutable binding :)
    // let status = pvm.status();
}
