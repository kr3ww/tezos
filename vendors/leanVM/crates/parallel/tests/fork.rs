//! A child of `fork` must be able to dispatch: it inherits no workers, so the
//! pool it inherited would spin on a completion count that never drains.

#[cfg(unix)]
#[test]
fn a_forked_child_can_dispatch() {
    // Build the pool and use it, so the child inherits a live one.
    parallel::init();
    let before: usize = parallel::map_reduce(64, || 0usize, |i| i, |a, b| a + b);
    assert_eq!(before, 64 * 63 / 2);

    // SAFETY: the child only dispatches and `_exit`s, touching no inherited lock.
    let pid = unsafe { libc::fork() };
    assert!(pid >= 0, "fork failed");
    if pid == 0 {
        // A hang here is the bug, so bound it rather than wedging the suite.
        unsafe { libc::alarm(20) };
        let sum: usize = parallel::map_reduce(64, || 0usize, |i| i, |a, b| a + b);
        unsafe { libc::_exit(i32::from(sum != 64 * 63 / 2)) };
    }
    let mut status = 0;
    unsafe { libc::waitpid(pid, &mut status, 0) };
    assert!(libc::WIFEXITED(status), "the child did not exit normally: {status}");
    assert_eq!(libc::WEXITSTATUS(status), 0, "the child's dispatch went wrong");

    // The parent's own pool still works after the fork.
    assert_eq!(parallel::map_reduce(64, || 0usize, |i| i, |a, b| a + b), 64 * 63 / 2);
}
