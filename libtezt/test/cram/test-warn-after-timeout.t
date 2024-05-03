Test --warn-after-timeout:

  $ ./tezt.sh --title 'sleep one second' --warn-after-timeout 0.75 -j 2
  [warn] Test is still running: "sleep one second"
  [SUCCESS] (1/1) sleep one second

Warnings repeat until the test ends:

  $ ./tezt.sh --title 'sleep one second' --warn-after-timeout 0.4 -j 2
  [warn] Test is still running: "sleep one second"
  [warn] Test is still running: "sleep one second"
  [SUCCESS] (1/1) sleep one second

Without -j, this has no effect for now:

  $ ./tezt.sh --title 'sleep one second' --warn-after-timeout 0.75
  [SUCCESS] (1/1) sleep one second

A null value disables the warning:

  $ ./tezt.sh --title 'sleep one second' --warn-after-timeout 0 -j 2
  [SUCCESS] (1/1) sleep one second

Negative values disable the warning:

  $ ./tezt.sh --title 'sleep one second' --warn-after-timeout '\-0.75' -j 2
  [SUCCESS] (1/1) sleep one second

Example with two concurrent tests:

  $ ./tezt.sh --title 'sleep one second' --title 'sleep half a second' --warn-after-timeout 0.4 -j 2
  [warn] Test is still running: "sleep one second"
  [warn] Test is still running: "sleep half a second"
  [SUCCESS] (2/2) sleep half a second
  [warn] Test is still running: "sleep one second"
  [SUCCESS] (1/2) sleep one second
