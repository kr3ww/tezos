# To be able to run Bshaml in minimal environments, we don't use dune to build, only make.

# List the modules from the lib/ directory, in order they should be linked.
# Use the actual filenames, not the module names (i.e. do not capitalize).
LIB_MODULES=base

OPAM_DIR=$(OPAM_SWITCH_PREFIX)

.PHONY: all
all: _build/bshaml _build/bshaml.cma

# We compile files in the _build directory.
# But we prepend them with an OCaml compiler directive that ensures
# error messages are localized in the source directory.
_build/%: %
	@mkdir -p $(dir $@)
	echo "# 1 \"$*\"" > $@
	cat $* >> $@

_build/bshaml: _build/bin/main.ml
	ocamlc -bin-annot -g -w @1..3@5..28@30..39@43@46..47@49..57@61..62 \
		$^ -o $@

_build/bshaml.cma: $(foreach module, $(LIB_MODULES), \
		_build/lib/$(module).mli _build/lib/$(module).ml)
	ocamlc -bin-annot -g -w @1..3@5..28@30..39@43@46..47@49..57@61..62 \
		-I _build/lib -a $^ -o $@

.PHONY: install-bin
install-bin: _build/bshaml
	cp $^ ../_opam/bin

.PHONY: install-lib
install-lib: _build/bshaml.cma $(foreach module, $(LIB_MODULES), \
		_build/lib/$(module).mli \
		_build/lib/$(module).ml \
		_build/lib/$(module).cmi \
		_build/lib/$(module).cmt \
		_build/lib/$(module).cmti \
	)
	mkdir -p ../_opam/lib/bshaml
	cp $^ ../_opam/lib/bshaml

.PHONY: uninstall-bin
uninstall-bin:
	rm -f _opam/bin/bshaml

.PHONY: uninstall-lib
uninstall-lib:
	rm -f $(foreach module, $(LIB_MODULES), \
		../_opam/lib/bshaml/$(module).mli \
		../_opam/lib/bshaml/$(module).ml \
		../_opam/lib/bshaml/$(module).cmi \
		../_opam/lib/bshaml/$(module).cmt \
		../_opam/lib/bshaml/$(module).cmti \
	)
	rmdir _opam/lib/bshaml

.PHONY: clean
clean:
	rm -rf _build

.PHONY: clean
dist-clean: clean
