//! A process that cannot spawn the pool's workers must still dispatch, with the
//! same results: failing to start a thread depends on the machine, not on the
//! input, so it must not surface as a panic an embedder could mistake for a
//! verdict on the input.

#[cfg(target_os = "linux")]
#[test]
fn dispatch_survives_a_worker_spawn_failure() {
    // Root ignores RLIMIT_NPROC, so the limit below would not bite.
    if unsafe { libc::geteuid() } == 0 {
        eprintln!("skipped: RLIMIT_NPROC does not apply to root");
        return;
    }
    // SAFETY: the child only sets a limit, dispatches and `_exit`s.
    let pid = unsafe { libc::fork() };
    assert!(pid >= 0, "fork failed");
    if pid == 0 {
        unsafe { libc::alarm(20) };
        // Ask for several workers, so the pool has some to fail to spawn, and
        // forbid any new thread: every spawn then fails with EAGAIN.
        // SAFETY: single-threaded child, before the first read of the variable.
        unsafe { std::env::set_var("LEANVM_NUM_THREADS", "4") };
        let limit = libc::rlimit {
            rlim_cur: 0,
            rlim_max: 0,
        };
        if unsafe { libc::setrlimit(libc::RLIMIT_NPROC, &limit) } != 0 {
            unsafe { libc::_exit(2) };
        }
        // Catch a panic here: the forked child runs on the harness's test
        // thread, whose own catch would otherwise let the child exit 0.
        let ok = std::panic::catch_unwind(|| {
            let sum: usize = parallel::map_reduce(64, || 0usize, |i| i, |a, b| a + b);
            let again: usize = parallel::map_reduce(64, || 0usize, |i| i, |a, b| a + b);
            sum == 64 * 63 / 2 && again == sum
        });
        let code = match ok {
            Ok(true) => 0,
            Ok(false) => 1,
            Err(_) => 3,
        };
        unsafe { libc::_exit(code) };
    }
    let mut status = 0;
    unsafe { libc::waitpid(pid, &mut status, 0) };
    assert!(libc::WIFEXITED(status), "the child did not exit normally: {status}");
    assert_ne!(libc::WEXITSTATUS(status), 2, "setrlimit failed in the child");
    assert_eq!(
        libc::WEXITSTATUS(status),
        0,
        "dispatch without workers went wrong (1) or panicked (3): exit status {}",
        libc::WEXITSTATUS(status)
    );
}
