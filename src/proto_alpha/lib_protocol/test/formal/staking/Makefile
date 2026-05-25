ROCQ := rocq
all: rocq
rocq: Makefile.coq
	$(MAKE) -f Makefile.coq
Makefile.coq: _CoqProject
	$(ROCQ) makefile -f _CoqProject -o Makefile.coq
clean:
	$(MAKE) -f Makefile.coq clean 2>/dev/null || true
	rm -f Makefile.coq Makefile.coq.conf

# S3 — Level B nightly bake-off runner.
# bam (MIT, primary) + Monolith-random (regression signal), serial,
# S2-T3 tier budget (1800 s / 100 steps per tool, ~2 h total).  Exits
# non-zero on any divergence; writes per-tool + summary JSON to
# /tmp/staking_nightly_<YYYYMMDD> by default.  Override budget with:
#   make nightly BUDGET_S=900 STEP_BUDGET=50 OUTPUT_DIR=/tmp/my_run
BUDGET_S    ?= 1800
STEP_BUDGET ?= 100
OUTPUT_DIR  ?= /tmp/staking_nightly_$(shell date +%Y%m%d)

.PHONY: nightly
nightly:
	test/bakeoff/nightly.sh $(BUDGET_S) $(STEP_BUDGET) $(OUTPUT_DIR)
