open Profiler

let profiler = unplugged ()

let activate ~make_profiler =
  Option.iter (plug profiler) (make_profiler ~name:"riscv")
