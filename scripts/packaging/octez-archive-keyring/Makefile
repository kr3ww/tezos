ACTIVE_KEYS = $(wildcard active-keys/*.asc)

all: octez-archive-keyring.gpg

# Build the combined keyring from all active keys.
# Uses an isolated GNUPGHOME to avoid polluting the user's keyring.
octez-archive-keyring.gpg: $(ACTIVE_KEYS)
	@test -n "$(ACTIVE_KEYS)" || { echo "No .asc files in active-keys/"; exit 1; }
	rm -f $@
	tmpdir=$$(mktemp -d) && \
	GNUPGHOME=$$tmpdir gpg --batch --no-default-keyring \
	  --keyring $$tmpdir/tmp-active.gpg --import $(ACTIVE_KEYS) && \
	mv $$tmpdir/tmp-active.gpg $@ && \
	rm -rf $$tmpdir

clean:
	rm -f *.gpg

.PHONY: all clean
