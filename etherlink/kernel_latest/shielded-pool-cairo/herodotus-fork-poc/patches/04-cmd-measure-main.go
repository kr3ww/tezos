// Measure compile-time R1CS constraint count and wall-clock for the
// existing Herodotus verifier circuit at the all_components_one_query
// fixture. Used as the baseline for the PoC that lifts
// DedupedQueriesShape to a frontend.Variable.

package main

import (
	"bytes"
	"flag"
	"fmt"
	"os"
	"runtime"
	"time"

	"github.com/HerodotusDev/stwo-gnark-verifier/variables"
	"github.com/HerodotusDev/stwo-gnark-verifier/verifier"
	"github.com/consensys/gnark-crypto/ecc"
	"github.com/consensys/gnark/backend/groth16"
	"github.com/consensys/gnark/frontend"
	"github.com/consensys/gnark/frontend/cs/r1cs"
)

type VerifierCircuit struct {
	Proof       variables.Proof       `gnark:",public"`
	circuitData variables.CircuitData `gnark:"-"`
}

func (c *VerifierCircuit) Define(api frontend.API) error {
	verifierChip := verifier.NewVerifierChip(api)
	verifierChip.Verify(c.Proof, variables.DefaultPcsConfig(), c.circuitData)
	return nil
}

func main() {
	label := flag.String("label", "baseline", "label for the measurement")
	doSetup := flag.Bool("setup", false, "also run groth16.Setup after Compile")
	doProve := flag.Bool("prove", false, "also run groth16.Prove after Setup")
	savePkPath := flag.String("save-pk", "", "if set, save pk to this path after Setup")
	saveVkPath := flag.String("save-vk", "", "if set, save vk to this path after Setup")
	saveR1csPath := flag.String("save-r1cs", "", "if set, save R1CS to this path after Compile")
	flag.Parse()

	fmt.Printf("=== Herodotus verifier circuit constraint measurement (%s) ===\n", *label)
	fmt.Printf("go runtime: %s, GOMAXPROCS=%d\n", runtime.Version(), runtime.GOMAXPROCS(0))

	cairoProofRaw, err := variables.ReadCairoProof(variables.ProofFixturePath(variables.AllComponents1QueryProofFixture))
	if err != nil {
		fmt.Println("Error in reading proof:", err)
		os.Exit(1)
	}
	shapeRaw, err := variables.ReadCircuitShape(variables.ShapeFixturePath(variables.AllComponents1QueryProofFixture))
	if err != nil {
		fmt.Println("Error in reading circuit shape:", err)
		os.Exit(1)
	}

	circuitProof := variables.BuildProof(*cairoProofRaw)
	circuitData := variables.BuildCircuitData(shapeRaw)

	circuit := VerifierCircuit{
		Proof:       circuitProof,
		circuitData: circuitData,
	}

	fmt.Println("Starting frontend.Compile...")
	t0 := time.Now()
	ccs, err := frontend.Compile(ecc.BN254.ScalarField(), r1cs.NewBuilder, &circuit)
	compileDur := time.Since(t0)
	if err != nil {
		fmt.Println("Compile failed:", err)
		os.Exit(1)
	}

	nbConstraints := ccs.GetNbConstraints()
	nbSecret := ccs.GetNbSecretVariables()
	nbPublic := ccs.GetNbPublicVariables()
	nbInternal := ccs.GetNbInternalVariables()

	fmt.Printf("\n=== RESULT (%s) ===\n", *label)
	fmt.Printf("constraints:           %d\n", nbConstraints)
	fmt.Printf("secret variables:      %d\n", nbSecret)
	fmt.Printf("public variables:      %d\n", nbPublic)
	fmt.Printf("internal variables:    %d\n", nbInternal)
	fmt.Printf("compile wall-clock:    %s\n", compileDur)
	fmt.Printf("log2(constraints):     %.2f\n", logf(nbConstraints))

	if *doSetup {
		fmt.Println("\nStarting groth16.Setup...")
		t1 := time.Now()
		pk, vk, err := groth16.Setup(ccs)
		setupDur := time.Since(t1)
		if err != nil {
			fmt.Println("Setup failed:", err)
			os.Exit(1)
		}

		var pkBuf, vkBuf bytes.Buffer
		_, _ = pk.WriteRawTo(&pkBuf)
		_, _ = vk.WriteRawTo(&vkBuf)

		fmt.Printf("\n=== SETUP RESULT (%s) ===\n", *label)
		fmt.Printf("setup wall-clock:      %s\n", setupDur)
		fmt.Printf("pk size (raw):         %d bytes (%.2f MB)\n", pkBuf.Len(), float64(pkBuf.Len())/1024/1024)
		fmt.Printf("vk size (raw):         %d bytes (%.2f KB)\n", vkBuf.Len(), float64(vkBuf.Len())/1024)

		// Save pk to disk to allow separate Prove process.
		if *savePkPath != "" {
			pkFile, err := os.Create(*savePkPath)
			if err != nil {
				fmt.Println("Save pk failed:", err)
				os.Exit(1)
			}
			ts := time.Now()
			_, _ = pk.WriteRawTo(pkFile)
			pkFile.Close()
			fmt.Printf("pk saved to %s in %s\n", *savePkPath, time.Since(ts))
		}
		if *saveVkPath != "" {
			vkFile, err := os.Create(*saveVkPath)
			if err != nil {
				fmt.Println("Save vk failed:", err)
				os.Exit(1)
			}
			_, _ = vk.WriteRawTo(vkFile)
			vkFile.Close()
			fmt.Printf("vk saved to %s\n", *saveVkPath)
		}
		_ = saveR1csPath

		var ms runtime.MemStats
		runtime.ReadMemStats(&ms)
		fmt.Printf("heap alloc:            %.2f GB\n", float64(ms.HeapAlloc)/1024/1024/1024)
		fmt.Printf("heap sys:              %.2f GB\n", float64(ms.HeapSys)/1024/1024/1024)

		if *doProve {
			// Build the witness assignment now. Held only during witness gen,
			// then dropped before Prove proper (the witness object keeps what's
			// needed; the raw `cairoProofRaw` and `shapeRaw` can be GC'd).
			witnessProof := variables.BuildProof(*cairoProofRaw)
			assignment := VerifierCircuit{
				Proof:       witnessProof,
				circuitData: circuitData,
			}
			fmt.Println("\nStarting witness generation...")
			tw := time.Now()
			witness, err := frontend.NewWitness(&assignment, ecc.BN254.ScalarField())
			if err != nil {
				fmt.Println("Witness gen failed:", err)
				os.Exit(1)
			}
			publicWitness, err := witness.Public()
			if err != nil {
				fmt.Println("Public witness extraction failed:", err)
				os.Exit(1)
			}
			witnessDur := time.Since(tw)
			fmt.Printf("witness wall-clock:    %s\n", witnessDur)

			fmt.Println("\nStarting groth16.Prove...")
			tp := time.Now()
			proof, err := groth16.Prove(ccs, pk, witness)
			proveDur := time.Since(tp)
			if err != nil {
				fmt.Println("Prove failed:", err)
				os.Exit(1)
			}

			var proofBuf bytes.Buffer
			_, _ = proof.WriteRawTo(&proofBuf)

			fmt.Println("\nStarting groth16.Verify...")
			tv := time.Now()
			err = groth16.Verify(proof, vk, publicWitness)
			verifyDur := time.Since(tv)
			if err != nil {
				fmt.Println("Verify failed:", err)
				os.Exit(1)
			}

			fmt.Printf("\n=== PROVE RESULT (%s) ===\n", *label)
			fmt.Printf("prove wall-clock:      %s\n", proveDur)
			fmt.Printf("verify wall-clock:     %s\n", verifyDur)
			fmt.Printf("proof size (raw):      %d bytes\n", proofBuf.Len())

			runtime.ReadMemStats(&ms)
			fmt.Printf("post-prove heap alloc: %.2f GB\n", float64(ms.HeapAlloc)/1024/1024/1024)
			fmt.Printf("post-prove heap sys:   %.2f GB\n", float64(ms.HeapSys)/1024/1024/1024)
		}
	}
}

func logf(n int) float64 {
	x := 0.0
	v := float64(n)
	for v > 1 {
		v /= 2
		x++
	}
	return x
}
