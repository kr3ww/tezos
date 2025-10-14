#!/usr/bin/env bshaml

let () =
  Clap.description "Example script using Bshaml." ;
  let text =
    Clap.default_string
      ~placeholder:"TEXT"
      ~description:"Text to output."
      "hello"
  in
  Clap.close () ;

  echo "time is %f" (Unix.gettimeofday ()) ;
  echo "%s" text ;
  ()
