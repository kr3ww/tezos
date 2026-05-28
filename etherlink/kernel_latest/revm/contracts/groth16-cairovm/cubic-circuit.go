package main

import (
	"bytes"
	"math/big"
	"os"
	"testing"

	"github.com/consensys/gnark-crypto/ecc"
	"github.com/consensys/gnark/backend/groth16"
	"github.com/consensys/gnark/frontend"
	"github.com/consensys/gnark/frontend/cs/r1cs"
)

// Deployment-shaped circuit: the witness X is PRIVATE; only the statement Y is a
// PUBLIC input. (The real moulinette circuit makes the whole Stwo proof the private
// witness and exposes a single statement digest Y = Hash(program_hash, output, cfg);
// the *on-chain verification shape* — small public input, constant Groth16 proof — is
// identical, which is what this exercises against the Tezos X EVM.)
//
// Relation: X^3 + X + 5 == Y  (the classic gnark cubic; X secret, Y public).
type Circuit struct {
	X frontend.Variable `gnark:",secret"`
	Y frontend.Variable `gnark:",public"`
}

func (c *Circuit) Define(api frontend.API) error {
	x3 := api.Mul(c.X, c.X, c.X)
	api.AssertIsEqual(api.Add(x3, c.X, 5), c.Y)
	return nil
}

func TestExport(t *testing.T) {
	var circuit Circuit
	ccs, err := frontend.Compile(ecc.BN254.ScalarField(), r1cs.NewBuilder, &circuit)
	if err != nil {
		t.Fatal("compile:", err)
	}
	pk, vk, err := groth16.Setup(ccs)
	if err != nil {
		t.Fatal("setup:", err)
	}

	// Witness: X=3 (private) ⇒ Y = 27+3+5 = 35 (public statement).
	assignment := Circuit{X: 3, Y: 35}
	w, err := frontend.NewWitness(&assignment, ecc.BN254.ScalarField())
	if err != nil {
		t.Fatal("witness:", err)
	}
	proof, err := groth16.Prove(ccs, pk, w)
	if err != nil {
		t.Fatal("prove:", err)
	}
	pubw, _ := w.Public()
	if err := groth16.Verify(proof, vk, pubw); err != nil {
		t.Fatal("native verify:", err)
	}

	// (1) Export the Solidity Groth16 verifier.
	f, err := os.Create("Verifier.sol")
	if err != nil {
		t.Fatal(err)
	}
	if err := vk.ExportSolidity(f); err != nil {
		t.Fatal("export solidity:", err)
	}
	f.Close()

	// (2) Proof as the 8 uint256 the Solidity verifyProof expects.
	var buf bytes.Buffer
	if _, err := proof.WriteRawTo(&buf); err != nil {
		t.Fatal(err)
	}
	pb := buf.Bytes()
	const fp = 32
	var hexlines bytes.Buffer
	for i := 0; i < 8; i++ {
		v := new(big.Int).SetBytes(pb[i*fp : (i+1)*fp])
		hexlines.WriteString(v.Text(16))
		hexlines.WriteByte('\n')
	}
	os.WriteFile("proof_words.txt", hexlines.Bytes(), 0644) // 8 lines, hex, no 0x
	os.WriteFile("proof_raw.bin", pb, 0644)

	// (3) Public input(s).
	os.WriteFile("pub.txt", []byte("35\n"), 0644)

	t.Logf("exported: Verifier.sol, proof_words.txt (%d proof bytes), pub=35", len(pb))
}
