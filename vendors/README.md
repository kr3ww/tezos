# Vendored libraries

## http/af fork

Http/af is vendored from the fork https://github.com/anmonteiro/httpaf which
supports TLS (contrary to the original) but is not published on opam.

### Original vendoring process

```sh
git subtree add --prefix vendors/httpaf git@github.com:anmonteiro/httpaf.git fork --squash
git filter-branch --commit-filter 'git commit-tree -S "$@";' origin/master..HEAD # resign commits
```

### Update

```sh
git subtree pull --prefix vendors/httpaf git@github.com:anmonteiro/httpaf.git fork --squash
```
