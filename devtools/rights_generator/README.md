# rights computation tool

The purpose of this tool is to generate a bunch of rights and assess the noise in the rights distribution.

The tool can be run using dune:

```shell
dune exec devtools/rights_generator/baking_rights.exe
```

It will generate a lot of rights (during approx 3 min on a mid-end machine.

then
```shell
dune exec devtools/rights_generator/baking_rights.exe -- crunch
```

Will analyse the data and produce a few png files
