# Makefile — build a browsable HTML site from this tree of Markdown notes.
#
#   make                 # build $(OUT)/  (default _site/)
#   make clean           # remove $(OUT)/
#   make serve           # build, then serve on http://localhost:$(PORT)
#   make serve PORT=8001 # ... on another port  (PORT=0: OS picks a free one)
#
# Self-contained: only needs pandoc, bash, and GNU find/sed.
# Handles a nested source tree — the sidebar is a collapsible directory
# tree, output mirrors the source layout, and a small inline script lifts
# the current page's TOC into its sidebar entry as an accordion.
#
# Helpers shipped alongside this Makefile:
#   gen-nav.sh        — builds the recursive sidebar <nav>
#   link-rewriter.lua — pandoc filter, .md->.html and cross-tree fixups
#   style.css         — site stylesheet

# --- Site config -----------------------------------------------------------
SITE_TITLE := DAL → PQ notes
# Top-level reading order. Anything not listed is appended alphabetically.
SRCS_ORDER := README.md zoda-primer.md current-dal.md zoda-vs-current-dal.md design.md new-dal-parameters.md
# Basenames to skip (matches any depth).
EXCLUDE    := my_comments.md

# --- Engine ----------------------------------------------------------------
# This block is generic; tweak SITE_TITLE / SRCS_ORDER / EXCLUDE above and
# the engine handles the rest.

PANDOC ?= pandoc
OUT    ?= _site
PORT   ?= 8000

# Locate this Makefile's directory so helpers are found regardless of cwd.
MK_DIR := $(patsubst %/,%,$(dir $(lastword $(MAKEFILE_LIST))))
FILTER := $(MK_DIR)/link-rewriter.lua
GENNAV := $(MK_DIR)/gen-nav.sh
CSSSRC := $(MK_DIR)/style.css

# Discover Markdown sources: whole tree, minus build dir / VCS / Emacs junk /
# empties / EXCLUDE'd basenames.
_EXCL_FIND := $(foreach f,$(EXCLUDE),! -name '$(f)')
SRCS := $(shell find . \
          -path './$(OUT)/*' -prune -o \
          -path './.git/*'   -prune -o \
          -type f -name '*.md' \
          ! -name '.\#*' ! -name '\#*' ! -empty $(_EXCL_FIND) \
          -printf '%P\n' | sort)
HTMLS := $(SRCS:.md=.html)

# Landing page: prefer ./index.md; otherwise copy README.html -> index.html.
ROOT_INDEX := $(if $(filter index.md,$(SRCS)),index.md,README.md)

# Per-depth before-body fragments. The sidebar HTML is generated once with
# literal "@ROOT@" href placeholders; per-depth copies substitute the right
# "../" prefix so the same sidebar resolves from pages at any depth.
MAXDEPTH := $(if $(HTMLS),$(shell printf '%s\n' $(HTMLS) | awk -F/ '{print NF-1}' | sort -rn | head -1),0)
DEPTHS   := $(shell seq 0 $(MAXDEPTH))
NAV      := $(OUT)/_nav.html
BEFORE   := $(foreach d,$(DEPTHS),$(OUT)/_before-$(d).html)
AFTER    := $(OUT)/_after.html

TARGETS := $(addprefix $(OUT)/,$(HTMLS)) $(OUT)/style.css

PANDOC_FLAGS := \
    --from=gfm --to=html5 --standalone \
    --toc --toc-depth=3 --section-divs \
    --lua-filter=$(FILTER)

.PHONY: all clean serve
all: $(TARGETS) $(OUT)/index.html

# --- Per-page build --------------------------------------------------------
# Stem ($*) may contain subdirs (e.g. foo/bar/baz); depth = number of
# slashes; the matching _before-<depth>.html and a "../"*depth CSS path
# keep relative refs correct.
$(OUT)/%.html: %.md $(FILTER) $(BEFORE) $(AFTER)
	@mkdir -p $(dir $@); \
	depth=$$(printf '%s' '$*' | awk -F/ '{print NF-1}'); \
	prefix=; i=0; while [ $$i -lt $$depth ]; do prefix=$$prefix../; i=$$((i+1)); done; \
	title=$$(grep -m1 '^# ' $< | sed -e 's/^# //'); \
	echo "  PANDOC  $< -> $@"; \
	$(PANDOC) $(PANDOC_FLAGS) \
	    --css=$${prefix}style.css \
	    --include-before-body=$(OUT)/_before-$$depth.html \
	    --include-after-body=$(AFTER) \
	    --metadata pagetitle="$$title" -o $@ $<

# Landing page: copy README.html -> index.html (skip if index.md exists,
# in which case the pattern rule already produced $(OUT)/index.html).
ifeq ($(ROOT_INDEX),README.md)
$(OUT)/index.html: $(OUT)/README.html
	cp $< $@
endif

$(OUT)/style.css: $(CSSSRC) | $(OUT)
	cp $< $@

# Sidebar nav tree (master, with @ROOT@ placeholders for hrefs).
$(NAV): $(GENNAV) $(SRCS) | $(OUT)
	@echo "  GEN     $@"
	@{ \
	  printf '%s\n' '<div class="layout">'; \
	  printf '%s\n' '<aside class="sidebar">'; \
	  printf '%s\n' '<div class="sidebar-title"><a href="@ROOT@index.html">$(SITE_TITLE)</a></div>'; \
	  EXCLUDE='$(EXCLUDE)' SRCS_ORDER='$(SRCS_ORDER)' OUT='$(OUT)' bash $(GENNAV) . ; \
	  printf '%s\n' '</aside>'; \
	  printf '%s\n' '<main class="content">'; \
	} > $@

# Per-depth before-body: substitute "../"*depth for @ROOT@.
$(OUT)/_before-%.html: $(NAV) | $(OUT)
	@prefix=; i=0; while [ $$i -lt $* ]; do prefix=$$prefix../; i=$$((i+1)); done; \
	sed "s|@ROOT@|$$prefix|g" $(NAV) > $@

# After-body: closes the layout wrappers, then a script that marks the
# current page, opens the tree down to it, and lifts the page's #TOC into
# the sidebar entry.
$(AFTER): $(MK_DIR)/Makefile | $(OUT)
	@echo "  GEN     $@"
	@{ \
	  printf '%s\n' '</main>'; \
	  printf '%s\n' '</div>'; \
	  printf '%s\n' '<script>'; \
	  printf '%s\n' '(function () {'; \
	  printf '%s\n' '  var here = location.pathname.replace(/^\/+/, "");'; \
	  printf '%s\n' '  if (here === "" || here.charAt(here.length - 1) === "/") here += "index.html";'; \
	  printf '%s\n' '  var el = document.querySelector(".site-nav [data-page=\"" + here + "\"]");'; \
	  printf '%s\n' '  if (!el) return;'; \
	  printf '%s\n' '  el.classList.add("current");'; \
	  printf '%s\n' '  for (var p = el; p; p = p.parentElement) { if (p.tagName === "DETAILS") p.open = true; }'; \
	  printf '%s\n' '  var toc = document.getElementById("TOC");'; \
	  printf '%s\n' '  if (!toc) return;'; \
	  printf '%s\n' '  var det = el.querySelector(":scope > details");'; \
	  printf '%s\n' '  if (det) {'; \
	  printf '%s\n' '    det.open = true;'; \
	  printf '%s\n' '    det.insertBefore(toc, det.querySelector(":scope > ul"));'; \
	  printf '%s\n' '  } else {'; \
	  printf '%s\n' '    var link = el.querySelector("a");'; \
	  printf '%s\n' '    if (!link) return;'; \
	  printf '%s\n' '    var d = document.createElement("details"); d.open = true;'; \
	  printf '%s\n' '    var s = document.createElement("summary"); s.appendChild(link.cloneNode(true));'; \
	  printf '%s\n' '    d.appendChild(s); d.appendChild(toc);'; \
	  printf '%s\n' '    el.replaceChild(d, link);'; \
	  printf '%s\n' '  }'; \
	  printf '%s\n' '})();'; \
	  printf '%s\n' '</script>'; \
	} > $@

$(OUT):
	@mkdir -p $@

clean:
	rm -rf $(OUT)

# PORT=0 binds an ephemeral free port; python prints the one it chose.
serve: all
	cd $(OUT) && python3 -m http.server $(PORT)
