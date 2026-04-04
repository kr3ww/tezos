# Makefile for the OpCmp formal spec.
# Requires: opam switch with Rocq 9.x installed.
#
# Usage:
#   opam exec --switch rocq -- make          # compile all theories
#   opam exec --switch rocq -- make clean    # remove build artefacts

COQMAKEFILE ?= $(shell opam exec --switch rocq -- which coq_makefile 2>/dev/null)

all: Makefile.coq
	$(MAKE) -f Makefile.coq all

Makefile.coq: _CoqProject
	$(COQMAKEFILE) -f _CoqProject -o Makefile.coq

clean: Makefile.coq
	$(MAKE) -f Makefile.coq clean
	rm -f Makefile.coq Makefile.coq.conf .Makefile.coq.d

.PHONY: all clean
