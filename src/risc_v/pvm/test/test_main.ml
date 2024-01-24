open Octez_risc_v_pvm

let tests = [("Main", [])]

let () = Alcotest.run ~__FILE__ "RISC-V interpreter" tests
