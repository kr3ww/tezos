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

    let alloc = backend.allocate_ro(placed);
    let pvm = Pvm::bind_ro(alloc);

    // This call borrows `pvm` immutably. However, `backend` needs to be mutable in the first place.
    let status = pvm.status();
}
