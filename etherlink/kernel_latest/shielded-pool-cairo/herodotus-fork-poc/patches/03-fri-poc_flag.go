package fri

import (
	"os"
	"strconv"
)

// PocMaxQueriesPerLayer reads the POC_MAX_QUERIES_PER_LAYER env var.
// Returns 0 if unset (use original Verify), >0 if set (use VerifyPadded).
func PocMaxQueriesPerLayer() int {
	v := os.Getenv("POC_MAX_QUERIES_PER_LAYER")
	if v == "" {
		return 0
	}
	n, err := strconv.Atoi(v)
	if err != nil || n <= 0 {
		return 0
	}
	return n
}

// PocLiftQueriesBranching reads POC_LIFT_QUERIES_BRANCHING.
// If "1", use VerifyPaddedMux which lifts QueriesBranching to frontend.Variable
// in addition to padding. Requires PocMaxQueriesPerLayer() > 0.
func PocLiftQueriesBranching() bool {
	return os.Getenv("POC_LIFT_QUERIES_BRANCHING") == "1"
}

// PocLiftFriFold reads POC_LIFT_FRI_FOLD.
// If "1", the FRI fold function (computeDecommitmentPositionsAndRebuildEvals)
// pads to maxQueriesPerLayer and lifts QueriesBranching to frontend.Variable
// via MUX gates for the QM31 left/right eval rebuilding.
func PocLiftFriFold() bool {
	return os.Getenv("POC_LIFT_FRI_FOLD") == "1"
}
