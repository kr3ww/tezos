make sure to remove and unpin polynomial, polynomial-sig and plonk, then opam should install all the necessary dependencies.
```
opam install .
```

Otherwise you can manually pin:
```
opam pin add polynomial-sig.dev git+https://gitlab.com/dannywillems/ocaml-polynomial.git#61639af77c2737c117c837bd77d3a54f20627bd6
opam pin add polynomial.dev git+https://gitlab.com/dannywillems/ocaml-polynomial.git#61639af77c2737c117c837bd77d3a54f20627bd6
```

## Running seeded tests

The `runtest` and `runtest_slow_with_regression` aliases use fixed
`RANDOM_SEED` and `QCHECK_SEED` values of 42. PLONK, aPlonk, Plompiler and
Epoxy compare `test.output` with their tracked `test-quick.expected` or
`test-slow.expected` files. A missing expected file fails the alias.

Distribution runs seeded property tests and has no regression transcript.
Its aliases run those assertions without an output comparison. It retains
the `runtest_slow_with_regression` alias name for compatibility.

## Using real parameters for slow tests

The `runtest_slow_with_regression` alias loads the Filecoin and Zcash SRS
for all five suites.
Set `SRS_DIR` to the absolute path of a directory containing
`srs_filecoin_g1_21`, `srs_filecoin_g2_1`, `srs_zcash_g1_1` and
`srs_zcash_g2_10`. The test helper verifies each file's hash.

```sh
SRS_DIR=/absolute/path/to/plonk-srs dune build @src/lib_plonk/test/runtest_slow_with_regression
```

With `SRS_DIR` unset, this alias looks for `plonk-srs/` in the suite's
directory. The quick regression aliases always use their generated SRS,
independent of the inherited `SRS_DIR`. Direct runner invocations and
`runtest_slow` use a generated SRS when `SRS_DIR` is unset or empty, and
load the real parameters when it is nonempty.
