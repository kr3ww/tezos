#What Modify the dummy kernel to run an ERC20 contract on revm (ethereum virtual
machine implementation)

#Progress An ERC20 contract GLDTOken is deployed, Alice gets some coins minted,
and then we query her balance

#Build/Run from the riscv folder

`make build-dummy-linux-musl`
`cargo run --release --features supervisor -- run -m supervisor --input assets/riscv-dummy-linux-musl.elf --inbox-file assets/dummy-kernel-inbox.json --preimages-dir assets/preimages/`

#TODO

- Cryptographic verification of transactions coming from L1
- profiling
- Include the solidity contract generation as nix flake?
- Show some debug messages of revm executing (I've already traced through and
  made sure it actually works)
