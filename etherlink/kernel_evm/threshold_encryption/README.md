# Threshold encryption

## Misc

### Compiling `blst` on Mac

1. Install llvm via homebrew 
    ```
    brew install llvm
    export PATH="opt/homebrew/opt/llvm/bin/:$PATH"
    ```
2. Ensure clang and archiver point to the right binaries:
    ```sh
    export CC=/opt/homebrew/opt/llvm/bin/clang
    export AR=/opt/homebrew/opt/llvm/bin/llvm-ar
    ```
3. Check yourself (should have `wasm32` in the output)
    ```sh
    llc --version
    ```
