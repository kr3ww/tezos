ROCQ := rocq

.PHONY: all rocq clean

all: rocq

rocq: Makefile.coq
	$(MAKE) -f Makefile.coq

Makefile.coq: _CoqProject
	$(ROCQ) makefile -f _CoqProject -o Makefile.coq

clean:
	$(MAKE) -f Makefile.coq clean 2>/dev/null || true
	rm -f Makefile.coq Makefile.coq.conf
