#[link(wasm_import_module = "smart_rollup_core")]
extern "C" {
    pub fn ec_pairing_check_bls12_381(
        point1_path: *const u8,
        point2_path: *const u8,
        point3_path: *const u8,
        point4_path: *const u8,
    ) -> i32;
}
