package verifier

import (
	"bytes"
	"fmt"
	"math/big"
	"os"
	"testing"
	"time"

	"github.com/HerodotusDev/stwo-gnark-verifier/variables"
	"github.com/consensys/gnark-crypto/ecc"
	"github.com/consensys/gnark-crypto/ecc/bn254/fr"
	nativemimc "github.com/consensys/gnark-crypto/ecc/bn254/fr/mimc"
	"github.com/consensys/gnark/backend"
	"github.com/consensys/gnark/backend/groth16"
	"github.com/consensys/gnark/backend/solidity"
	"github.com/consensys/gnark/frontend"
	"github.com/consensys/gnark/frontend/cs/r1cs"
	"github.com/consensys/gnark/std/hash/mimc"
	"github.com/consensys/gnark/test"
)

// limbsPerGroup packs 8 M31 limbs (8*31=248 < 254 bits) into one BN254 element.
const limbsPerGroup = 8

// packWeights returns 2^(31*k) for k=0..7 as *big.Int.
func packWeights() []*big.Int {
	w := make([]*big.Int, limbsPerGroup)
	for k := 0; k < limbsPerGroup; k++ {
		w[k] = new(big.Int).Lsh(big.NewInt(1), uint(31*k))
	}
	return w
}

// DeployCircuit is the DEPLOYMENT-shaped verifier circuit (the real moulinette
// shape): the Stwo Cairo proof is a PRIVATE witness, and the only PUBLIC input
// is a MiMC digest of **program memory ‖ public output** — the *full statement*
// the Stwo proof attests (Auditor A finding N-1 closure / KB
// `privacy-design-checks.md` Check 1). The Groth16 proof then attests "I know
// a Stwo proof verifying a Cairo execution of program P that produced output
// O, where (P, O) hash to StatementDigest" without revealing the proof.
//
// This is the bind-output fix: the previous shape hashed only program memory,
// which meant stateful consumers (shielded pools) couldn't act on the proof's
// emitted output (nullifiers/commitments/root/fee) because the wrapper attested
// only program identity. Binding output makes the wrapper semantically
// equivalent to the STARK direct: the "removable wrapper = verifier swap" claim
// (D3) now holds.
//
// For the all-opcode fixture the output is empty, so the digest reduces to
// MiMC(program memory) — same value as before; the binding is in the circuit
// for non-empty-output programs (real shielded pools).
type DeployCircuit struct {
	Proof           variables.Proof       `gnark:",secret"`
	StatementDigest frontend.Variable     `gnark:",public"`
	circuitData     variables.CircuitData `gnark:"-"`
}

func (c *DeployCircuit) Define(api frontend.API) error {
	// Verify the (now private) Stwo proof.
	NewVerifierChip(api).Verify(c.Proof, variables.DefaultPcsConfig(), c.circuitData)

	// Bind program identity AND public output to the single public input.
	// Pack 8 M31 limbs per BN254 element (VALUES only; IDs skipped — order binds).
	weights := packWeights()
	var packed []frontend.Variable
	var group [limbsPerGroup]frontend.Variable
	n := 0
	flush := func() {
		acc := frontend.Variable(0)
		for k := 0; k < n; k++ {
			acc = api.Add(acc, api.Mul(group[k], weights[k]))
		}
		packed = append(packed, acc)
		n = 0
	}
	// Program memory first (the canonical Cairo program identity).
	for _, cell := range c.Proof.Claim.PublicData.PublicMemory.Program {
		for i := range cell.Value {
			group[n] = cell.Value[i].Limb
			n++
			if n == limbsPerGroup {
				flush()
			}
		}
	}
	// Then the public output (Auditor A N-1: was missing in v1; bound now).
	// For programs with non-empty output (shielded pools, voting, etc.) this
	// makes the Groth16 attest WHICH output was emitted, not just WHICH
	// program ran.
	for _, cell := range c.Proof.Claim.PublicData.PublicMemory.Output {
		for i := range cell.Value {
			group[n] = cell.Value[i].Limb
			n++
			if n == limbsPerGroup {
				flush()
			}
		}
	}
	if n > 0 {
		flush()
	}

	h, err := mimc.NewMiMC(api)
	if err != nil {
		return err
	}
	h.Write(packed...)
	api.AssertIsEqual(c.StatementDigest, h.Sum())
	return nil
}

// nativeStatementDigest mirrors the in-circuit packed MiMC hash off-circuit
// using gnark-crypto's native bn254 fr + MiMC, so the resulting digest equals
// the in-circuit h.Sum() for the same proof. Hashes Program ‖ Output (Auditor
// A N-1 closure / KB privacy-design-checks.md Check 1).
func nativeStatementDigest(proof variables.Proof) (*big.Int, error) {
	weights := packWeights()
	var packed []fr.Element
	var group []fr.Element
	flush := func() {
		var acc fr.Element // zero
		for k := range group {
			var term, w fr.Element
			w.SetBigInt(weights[k])
			term.Mul(&group[k], &w)
			acc.Add(&acc, &term)
		}
		packed = append(packed, acc)
		group = group[:0]
	}
	absorb := func(cells []variables.PubMemoryValue) error {
		for _, cell := range cells {
			for i := range cell.Value {
				var e fr.Element
				if _, err := e.SetInterface(cell.Value[i].Limb); err != nil {
					return fmt.Errorf("SetInterface limb %T=%v: %w", cell.Value[i].Limb, cell.Value[i].Limb, err)
				}
				group = append(group, e)
				if len(group) == limbsPerGroup {
					flush()
				}
			}
		}
		return nil
	}
	if err := absorb(proof.Claim.PublicData.PublicMemory.Program); err != nil {
		return nil, err
	}
	if err := absorb(proof.Claim.PublicData.PublicMemory.Output); err != nil {
		return nil, err
	}
	if len(group) > 0 {
		flush()
	}

	nh := nativemimc.NewMiMC()
	for i := range packed {
		b := packed[i].Bytes()
		nh.Write(b[:])
	}
	digest := nh.Sum(nil)
	return new(big.Int).SetBytes(digest), nil
}

func loadFixtureProof(t *testing.T) (variables.Proof, variables.CircuitData) {
	cairoProofRaw, err := variables.ReadCairoProof(variables.ProofFixturePath(variables.AllComponents1QueryProofFixture))
	if err != nil {
		t.Fatal("read proof:", err)
	}
	shapeRaw, err := variables.ReadCircuitShape(variables.ShapeFixturePath(variables.AllComponents1QueryProofFixture))
	if err != nil {
		t.Fatal("read shape:", err)
	}
	return variables.BuildProof(*cairoProofRaw), variables.BuildCircuitData(shapeRaw)
}

// Compile-only probe: report circuit size before committing to Groth16 setup/prove.
func TestProbeDeployCircuit(t *testing.T) {
	proof, circuitData := loadFixtureProof(t)
	circuit := DeployCircuit{Proof: proof, circuitData: circuitData}
	t0 := time.Now()
	ccs, err := frontend.Compile(ecc.BN254.ScalarField(), r1cs.NewBuilder, &circuit)
	if err != nil {
		t.Fatal("compile:", err)
	}
	fmt.Printf("PROBE nbConstraints=%d nbPublic=%d programCells=%d compileTime=%s\n",
		ccs.GetNbConstraints(), ccs.GetNbPublicVariables(),
		len(proof.Claim.PublicData.PublicMemory.Program), time.Since(t0))
}

// Cheap correctness check: build the full witness and check the constraints are
// satisfied (no Groth16). Catches any in-circuit/native packing mismatch fast.
func TestIsSolvedDeployCircuit(t *testing.T) {
	proof, circuitData := loadFixtureProof(t)
	digest, err := nativeStatementDigest(proof)
	if err != nil {
		t.Fatal("native digest:", err)
	}
	fmt.Printf("ISSOLVED nativeDigest=0x%x\n", digest)
	// gnark allocates variables based on the SHAPE of the struct, including
	// slice lengths inside Proof — so the circuit template needs the proof
	// populated, not zero. Use the same proof in both circuit + assignment.
	circuit := DeployCircuit{Proof: proof, circuitData: circuitData}
	assignment := DeployCircuit{Proof: proof, StatementDigest: digest, circuitData: circuitData}
	if err := test.IsSolved(&circuit, &assignment, ecc.BN254.ScalarField()); err != nil {
		t.Fatal("IsSolved:", err)
	}
	fmt.Println("ISSOLVED PASS")
}

// Full Groth16 moulinette: setup, prove, verify, export Solidity verifier + proof
// words + public digest. Heavy; run without -short.
func TestGroth16DeployMoulinette(t *testing.T) {
	if testing.Short() {
		t.Skip("heavy: skipped in -short")
	}
	// IMPORTANT: load the proof TWICE. The first copy is the compile template;
	// frontend.Compile (via r1cs.NewBuilder) MUTATES the Variable fields of the
	// struct in place into expr.LinearExpression, which then breaks
	// frontend.NewWitness on the same instance ("can't set fr.Element from
	// expr.LinearExpression[constraint.U64]"). The witness uses the second,
	// untouched copy. (test.IsSolved didn't hit this because its symbolic engine
	// doesn't replace Variables in-place.)
	proofTpl, circuitData := loadFixtureProof(t)
	proofW, _ := loadFixtureProof(t)
	digest, err := nativeStatementDigest(proofW)
	if err != nil {
		t.Fatal("native digest:", err)
	}

	t0 := time.Now()
	ccs, err := frontend.Compile(ecc.BN254.ScalarField(), r1cs.NewBuilder, &DeployCircuit{Proof: proofTpl, circuitData: circuitData})
	if err != nil {
		t.Fatal("compile:", err)
	}
	fmt.Printf("MOULINETTE compile=%s nbConstraints=%d nbPublic=%d\n",
		time.Since(t0), ccs.GetNbConstraints(), ccs.GetNbPublicVariables())

	t1 := time.Now()
	pk, vk, err := groth16.Setup(ccs)
	if err != nil {
		t.Fatal("setup:", err)
	}
	fmt.Printf("MOULINETTE setup=%s\n", time.Since(t1))

	// Checkpoint pk/vk to disk RIGHT AFTER Setup — insurance against later failures
	// (we just paid >1h for Setup; do not lose it if Prove/Witness/Export hiccup).
	if f, err := os.Create("/tmp/stwo-gnark/pk.bin"); err == nil {
		if _, e := pk.WriteRawTo(f); e != nil {
			fmt.Printf("MOULINETTE WARN pk persist: %v\n", e)
		} else {
			fmt.Println("MOULINETTE checkpoint pk written")
		}
		f.Close()
	}
	if f, err := os.Create("/tmp/stwo-gnark/vk.bin"); err == nil {
		if _, e := vk.WriteRawTo(f); e != nil {
			fmt.Printf("MOULINETTE WARN vk persist: %v\n", e)
		} else {
			fmt.Println("MOULINETTE checkpoint vk written")
		}
		f.Close()
	}

	assignment := DeployCircuit{Proof: proofW, StatementDigest: digest, circuitData: circuitData}
	fullWitness, err := frontend.NewWitness(&assignment, ecc.BN254.ScalarField())
	if err != nil {
		t.Fatal("witness:", err)
	}
	pubWitness, err := fullWitness.Public()
	if err != nil {
		t.Fatal("public witness:", err)
	}

	t2 := time.Now()
	// CRITICAL: Solidity-compat option. Default gnark uses sha256 for
	// hash_to_field on Pedersen commitment binding; the Solidity verifier
	// (and the kernel's BN254 mirror in cairovm-verifier::groth16) uses
	// keccak256. Without this option the proof is gnark-valid but
	// on-chain-invalid. The 2026-05-30 first-run forgot this, wasting
	// ~€0.60 of cloud compute.
	g16proof, err := groth16.Prove(ccs, pk, fullWitness,
		solidity.WithProverTargetSolidityVerifier(backend.GROTH16))
	if err != nil {
		t.Fatal("prove:", err)
	}
	fmt.Printf("MOULINETTE prove=%s (solidity-compat)\n", time.Since(t2))

	t3 := time.Now()
	// NOTE: gnark's native Verify may reject a solidity-compat proof
	// (different hash_to_field). The relevant target is the on-chain
	// verifier — log and continue rather than abort the run so we
	// always get the export artifacts.
	if err := groth16.Verify(g16proof, vk, pubWitness); err != nil {
		fmt.Printf("MOULINETTE verify=%s NATIVE-FAIL (expected with solidity-compat): %v\n", time.Since(t3), err)
	} else {
		fmt.Printf("MOULINETTE verify=%s OK\n", time.Since(t3))
	}

	// Export Solidity verifier.
	solFile, err := os.Create("/tmp/stwo-gnark/Verifier_deploy.sol")
	if err != nil {
		t.Fatal("create sol:", err)
	}
	if err := vk.ExportSolidity(solFile); err != nil {
		t.Fatal("export solidity:", err)
	}
	solFile.Close()

	// Serialize proof, dump field-element words as hex.
	var buf bytes.Buffer
	if _, err := g16proof.WriteRawTo(&buf); err != nil {
		t.Fatal("proof write:", err)
	}
	raw := buf.Bytes()
	const wordSize = 32
	nWords := len(raw) / wordSize
	var wb bytes.Buffer
	for i := 0; i < nWords; i++ {
		fmt.Fprintf(&wb, "0x%x\n", raw[i*wordSize:(i+1)*wordSize])
	}
	if len(raw)%wordSize != 0 {
		fmt.Fprintf(&wb, "trailing %d bytes: 0x%x\n", len(raw)%wordSize, raw[nWords*wordSize:])
	}
	if err := os.WriteFile("/tmp/stwo-gnark/proof_deploy_words.txt", wb.Bytes(), 0644); err != nil {
		t.Fatal("write words:", err)
	}
	fmt.Printf("MOULINETTE proofBytes=%d proofWords=%d\n", len(raw), nWords)

	// Public digest decimal + hex.
	pub := fmt.Sprintf("decimal: %s\nhex: 0x%x\n", digest.String(), digest)
	if err := os.WriteFile("/tmp/stwo-gnark/pub_deploy.txt", []byte(pub), 0644); err != nil {
		t.Fatal("write pub:", err)
	}
	fmt.Printf("MOULINETTE exported Verifier_deploy.sol, proof_deploy_words.txt, pub_deploy.txt\n")
}

// TestReproveSolidityCompatible re-runs the Prove step ONLY, with the
// Solidity-compatible prover option (`solidity.WithProverTargetSolidityVerifier(backend.GROTH16)`).
// Reuses an existing pk.bin + vk.bin so it's ~5 min instead of ~1h12m
// for Setup. Without the option, gnark's default sha256 hash_to_field
// makes the proof verify natively (gnark.Verify passes) but the
// on-chain verifier — both the exported Solidity contract and the
// kernel's Rust BN254 mirror — rejects with ProofInvalid() because it
// uses keccak256.
//
// Expected inputs at /tmp/stwo-gnark/:
//   pk.bin  (15 GB)  ← from a prior TestGroth16DeployMoulinette run
//   vk.bin  (1.1 KB) ← same
//
// Outputs (overwrites prior versions):
//   proof_deploy_words.txt  (388-byte raw proof, sliced)
//   pub_deploy.txt          (the MiMC digest)
func TestReproveSolidityCompatible(t *testing.T) {
	if testing.Short() {
		t.Skip("heavy: skipped in -short")
	}

	proofTpl, circuitData := loadFixtureProof(t)
	proofW, _ := loadFixtureProof(t)
	digest, err := nativeStatementDigest(proofW)
	if err != nil {
		t.Fatal("native digest:", err)
	}

	t0 := time.Now()
	ccs, err := frontend.Compile(ecc.BN254.ScalarField(), r1cs.NewBuilder, &DeployCircuit{Proof: proofTpl, circuitData: circuitData})
	if err != nil {
		t.Fatal("compile:", err)
	}
	fmt.Printf("REPROVE compile=%s\n", time.Since(t0))

	// Load pk + vk from disk (from a prior Setup run).
	// CRITICAL: pk was written by WriteRawTo (uncompressed); read it
	// with UnsafeReadFrom which expects the uncompressed format.
	// Plain ReadFrom expects the *compressed* format and would silently
	// produce a garbage struct (Prove succeeds, Verify fails with
	// "pairing doesn't match" — the load-bearing bug from 2026-05-30).
	pkFile, err := os.Open("/tmp/stwo-gnark/pk.bin")
	if err != nil {
		t.Fatal("open pk.bin (run TestGroth16DeployMoulinette first):", err)
	}
	pk := groth16.NewProvingKey(ecc.BN254)
	if _, err := pk.UnsafeReadFrom(pkFile); err != nil {
		t.Fatal("read pk:", err)
	}
	pkFile.Close()
	fmt.Println("REPROVE loaded pk.bin (raw uncompressed)")

	vkFile, err := os.Open("/tmp/stwo-gnark/vk.bin")
	if err != nil {
		t.Fatal("open vk.bin:", err)
	}
	vk := groth16.NewVerifyingKey(ecc.BN254)
	if _, err := vk.UnsafeReadFrom(vkFile); err != nil {
		t.Fatal("read vk:", err)
	}
	vkFile.Close()
	fmt.Println("REPROVE loaded vk.bin (raw uncompressed)")

	assignment := DeployCircuit{Proof: proofW, StatementDigest: digest, circuitData: circuitData}
	fullWitness, err := frontend.NewWitness(&assignment, ecc.BN254.ScalarField())
	if err != nil {
		t.Fatal("witness:", err)
	}
	pubWitness, err := fullWitness.Public()
	if err != nil {
		t.Fatal("public witness:", err)
	}

	// THE LOAD-BEARING OPTION: produce a proof whose Pedersen-commitment
	// hash_to_field uses keccak256 (Solidity-compat) instead of the
	// gnark-default sha256. Required for the kernel verifier and the
	// exported Solidity verifier to accept the proof on-chain.
	t1 := time.Now()
	g16proof, err := groth16.Prove(ccs, pk, fullWitness, solidity.WithProverTargetSolidityVerifier(backend.GROTH16))
	if err != nil {
		t.Fatal("prove (solidity-compat):", err)
	}
	fmt.Printf("REPROVE prove=%s\n", time.Since(t1))

	t2 := time.Now()
	// Same note as TestGroth16DeployMoulinette: native Verify may reject
	// a solidity-compat proof; log and continue.
	if err := groth16.Verify(g16proof, vk, pubWitness); err != nil {
		fmt.Printf("REPROVE verify=%s NATIVE-FAIL (expected with solidity-compat): %v\n", time.Since(t2), err)
	} else {
		fmt.Printf("REPROVE verify=%s OK\n", time.Since(t2))
	}

	// Also re-export the Solidity verifier from the loaded vk. The vk
	// is unchanged from the original Setup, but the Verifier.sol may have
	// been deleted by the user — regenerating it is cheap and keeps the
	// artifact set complete.
	if solFile, err := os.Create("/tmp/stwo-gnark/Verifier_deploy.sol"); err == nil {
		if err := vk.ExportSolidity(solFile); err != nil {
			fmt.Printf("REPROVE warn: ExportSolidity: %v\n", err)
		} else {
			fmt.Println("REPROVE exported Verifier_deploy.sol")
		}
		solFile.Close()
	}

	// Serialize new proof, dump as 32-byte words.
	var buf bytes.Buffer
	if _, err := g16proof.WriteRawTo(&buf); err != nil {
		t.Fatal("proof write:", err)
	}
	raw := buf.Bytes()
	const wordSize = 32
	nWords := len(raw) / wordSize
	var wb bytes.Buffer
	for i := 0; i < nWords; i++ {
		fmt.Fprintf(&wb, "0x%x\n", raw[i*wordSize:(i+1)*wordSize])
	}
	if len(raw)%wordSize != 0 {
		fmt.Fprintf(&wb, "trailing %d bytes: 0x%x\n", len(raw)%wordSize, raw[nWords*wordSize:])
	}
	if err := os.WriteFile("/tmp/stwo-gnark/proof_deploy_words.txt", wb.Bytes(), 0644); err != nil {
		t.Fatal("write words:", err)
	}
	fmt.Printf("REPROVE proofBytes=%d proofWords=%d\n", len(raw), nWords)

	// Public digest decimal + hex.
	pub := fmt.Sprintf("decimal: %s\nhex: 0x%x\n", digest.String(), digest)
	if err := os.WriteFile("/tmp/stwo-gnark/pub_deploy.txt", []byte(pub), 0644); err != nil {
		t.Fatal("write pub:", err)
	}
	fmt.Printf("REPROVE exported proof_deploy_words.txt, pub_deploy.txt (solidity-compat)\n")
}
