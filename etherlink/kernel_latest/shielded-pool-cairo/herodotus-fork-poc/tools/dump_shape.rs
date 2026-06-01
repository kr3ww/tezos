// Dump structural shape descriptor of a CairoProof.
// Uses each component's `log_sizes()` method (all Claims expose it via TreeVec).

use std::fs::File;
use std::path::PathBuf;

use cairo_air::utils::binary_deserialize_from_file;
use cairo_air::CairoProof;
use clap::Parser;
use stwo::core::vcs_lifted::blake2_merkle::Blake2sM31MerkleHasher;

#[derive(Parser, Debug)]
struct Args {
    #[arg(long)]
    proof: PathBuf,
}

macro_rules! dump {
    ($claim:expr, $name:literal, $vec:ident) => {
        if let Some(c) = &$claim {
            let ls = c.log_sizes();
            // TreeVec: vec[0]=preprocessed sizes, vec[1]=trace, vec[2]=interaction
            // We capture all three for full structural fingerprint.
            let trees: Vec<Vec<u32>> = ls.iter().map(|v| v.clone()).collect();
            $vec.push(($name, trees));
        }
    };
}

fn main() -> anyhow::Result<()> {
    let args = Args::parse();
    let f = File::open(&args.proof)?;
    let proof: CairoProof<Blake2sM31MerkleHasher> = binary_deserialize_from_file(&f)?;

    let mut enabled: Vec<(&str, Vec<Vec<u32>>)> = Vec::new();
    let c = &proof.claim;
    dump!(c.add_opcode, "add_opcode", enabled);
    dump!(c.add_opcode_small, "add_opcode_small", enabled);
    dump!(c.add_ap_opcode, "add_ap_opcode", enabled);
    dump!(c.assert_eq_opcode, "assert_eq_opcode", enabled);
    dump!(c.assert_eq_opcode_imm, "assert_eq_opcode_imm", enabled);
    dump!(c.assert_eq_opcode_double_deref, "assert_eq_opcode_double_deref", enabled);
    dump!(c.blake_compress_opcode, "blake_compress_opcode", enabled);
    dump!(c.call_opcode_abs, "call_opcode_abs", enabled);
    dump!(c.call_opcode_rel_imm, "call_opcode_rel_imm", enabled);
    dump!(c.generic_opcode, "generic_opcode", enabled);
    dump!(c.jnz_opcode_non_taken, "jnz_opcode_non_taken", enabled);
    dump!(c.jnz_opcode_taken, "jnz_opcode_taken", enabled);
    dump!(c.jump_opcode_abs, "jump_opcode_abs", enabled);
    dump!(c.jump_opcode_double_deref, "jump_opcode_double_deref", enabled);
    dump!(c.jump_opcode_rel, "jump_opcode_rel", enabled);
    dump!(c.jump_opcode_rel_imm, "jump_opcode_rel_imm", enabled);
    dump!(c.mul_opcode, "mul_opcode", enabled);
    dump!(c.mul_opcode_small, "mul_opcode_small", enabled);
    dump!(c.qm_31_add_mul_opcode, "qm_31_add_mul_opcode", enabled);
    dump!(c.ret_opcode, "ret_opcode", enabled);
    dump!(c.verify_instruction, "verify_instruction", enabled);
    dump!(c.blake_round, "blake_round", enabled);
    dump!(c.blake_g, "blake_g", enabled);
    dump!(c.blake_round_sigma, "blake_round_sigma", enabled);
    dump!(c.triple_xor_32, "triple_xor_32", enabled);
    dump!(c.verify_bitwise_xor_12, "verify_bitwise_xor_12", enabled);
    dump!(c.add_mod_builtin, "add_mod_builtin", enabled);
    dump!(c.bitwise_builtin, "bitwise_builtin", enabled);
    dump!(c.mul_mod_builtin, "mul_mod_builtin", enabled);
    dump!(c.pedersen_builtin, "pedersen_builtin", enabled);
    dump!(c.pedersen_builtin_narrow_windows, "pedersen_builtin_narrow_windows", enabled);
    dump!(c.poseidon_builtin, "poseidon_builtin", enabled);
    dump!(c.range_check96_builtin, "range_check96_builtin", enabled);
    dump!(c.range_check_builtin, "range_check_builtin", enabled);
    dump!(c.pedersen_aggregator_window_bits_18, "pedersen_aggregator_window_bits_18", enabled);
    dump!(c.partial_ec_mul_window_bits_18, "partial_ec_mul_window_bits_18", enabled);
    dump!(c.pedersen_points_table_window_bits_18, "pedersen_points_table_window_bits_18", enabled);
    dump!(c.pedersen_aggregator_window_bits_9, "pedersen_aggregator_window_bits_9", enabled);
    dump!(c.partial_ec_mul_window_bits_9, "partial_ec_mul_window_bits_9", enabled);
    dump!(c.pedersen_points_table_window_bits_9, "pedersen_points_table_window_bits_9", enabled);
    dump!(c.poseidon_aggregator, "poseidon_aggregator", enabled);
    dump!(c.poseidon_3_partial_rounds_chain, "poseidon_3_partial_rounds_chain", enabled);
    dump!(c.poseidon_full_round_chain, "poseidon_full_round_chain", enabled);
    dump!(c.cube_252, "cube_252", enabled);
    dump!(c.poseidon_round_keys, "poseidon_round_keys", enabled);
    dump!(c.range_check_252_width_27, "range_check_252_width_27", enabled);
    dump!(c.memory_address_to_id, "memory_address_to_id", enabled);
    dump!(c.memory_id_to_big, "memory_id_to_big", enabled);
    dump!(c.memory_id_to_small, "memory_id_to_small", enabled);
    dump!(c.range_check_6, "range_check_6", enabled);
    dump!(c.range_check_8, "range_check_8", enabled);
    dump!(c.range_check_11, "range_check_11", enabled);
    dump!(c.range_check_12, "range_check_12", enabled);
    dump!(c.range_check_18, "range_check_18", enabled);
    dump!(c.range_check_20, "range_check_20", enabled);
    dump!(c.range_check_4_3, "range_check_4_3", enabled);
    dump!(c.range_check_4_4, "range_check_4_4", enabled);
    dump!(c.range_check_9_9, "range_check_9_9", enabled);
    dump!(c.range_check_7_2_5, "range_check_7_2_5", enabled);
    dump!(c.range_check_3_6_6_3, "range_check_3_6_6_3", enabled);
    dump!(c.range_check_4_4_4_4, "range_check_4_4_4_4", enabled);
    dump!(c.range_check_3_3_3_3_3, "range_check_3_3_3_3_3", enabled);
    dump!(c.verify_bitwise_xor_4, "verify_bitwise_xor_4", enabled);
    dump!(c.verify_bitwise_xor_7, "verify_bitwise_xor_7", enabled);
    dump!(c.verify_bitwise_xor_8, "verify_bitwise_xor_8", enabled);
    dump!(c.verify_bitwise_xor_9, "verify_bitwise_xor_9", enabled);

    enabled.sort_by_key(|(n, _)| *n);

    println!("STRUCTURAL_SHAPE_V1");
    println!("channel_salt={}", proof.channel_salt);
    println!("preprocessed_trace_variant={:?}", proof.preprocessed_trace_variant);
    println!("n_enabled_components={}", enabled.len());
    for (name, trees) in &enabled {
        // trees[0] = preprocessed sizes, trees[1] = trace, trees[2] = interaction
        // Flatten to a single canonical string.
        let s = trees
            .iter()
            .map(|v| {
                v.iter()
                    .map(|x| x.to_string())
                    .collect::<Vec<_>>()
                    .join(",")
            })
            .collect::<Vec<_>>()
            .join("|");
        println!("COMP {}: {}", name, s);
    }

    let extended = &proof.extended_stark_proof;
    let n_inner_layers = extended.proof.fri_proof.inner_layers.len();
    println!("fri.inner_layers={}", n_inner_layers);
    println!("fri.last_layer_poly.len={}", extended.proof.fri_proof.last_layer_poly.len());

    let queries = &extended.aux.unsorted_query_locations;
    use std::collections::BTreeSet;
    let distinct: BTreeSet<_> = queries.iter().copied().collect();
    println!("queries.n={}", queries.len());
    println!("queries.distinct={}", distinct.len());
    println!("commitments_count={}", extended.proof.commitments.0.len());

    // ====== FS-dependent shape data that Herodotus bakes at gnark setup. ======
    // For each FRI layer (first + inner), extract:
    //   - the SET of revealed positions (queriesBranching shape)
    //   - the deduped query count (dedupedQueriesShape)
    // Two proofs share the moulinette's queriesBranching pattern iff these match.
    println!("FRI_LAYER_BRANCHING (FS-dep):");
    let first_layer_positions: BTreeSet<usize> = extended
        .aux
        .fri
        .first_layer
        .decommitment
        .all_node_values
        .iter()
        .flat_map(|hm| hm.keys().copied())
        .collect();
    println!(
        "  first_layer: n_revealed_positions={} sample={:?}",
        first_layer_positions.len(),
        first_layer_positions.iter().take(8).collect::<Vec<_>>()
    );
    for (li, layer) in extended.aux.fri.inner_layers.iter().enumerate() {
        let positions: BTreeSet<usize> = layer
            .decommitment
            .all_node_values
            .iter()
            .flat_map(|hm| hm.keys().copied())
            .collect();
        println!(
            "  inner_layer[{:>2}]: n_revealed_positions={}",
            li,
            positions.len()
        );
    }

    // Deduped query count per evaluation-domain bit, computed from
    // (query >> L) over all FS-sampled queries.
    println!("DEDUPED_QUERIES_SHAPE:");
    let max_layer = 32; // hardcoded probe range
    let mut deduped: Vec<usize> = Vec::new();
    for shift in 0..max_layer {
        let s: BTreeSet<usize> = queries.iter().map(|q| q >> shift).collect();
        deduped.push(s.len());
    }
    println!("  per_shift_distinct_counts={:?}", deduped);

    Ok(())
}
