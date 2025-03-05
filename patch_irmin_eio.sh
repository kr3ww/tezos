#!/bin/sh

git clone git@github.com:patricoferris/irmin.git irmin_eio
cd irmin_eio
git filter-repo --invert-paths --paths-from-file ./remove_irmin_files_for_tezos --force
git filter-repo --path-rename test/irmin:test/brassaia
git filter-repo --path-rename test/irmin-mem:test/brassaia-mem
git filter-repo --path-rename test/irmin-pack:test/brassaia-pack
git filter-repo --path-rename test/irmin-tezos:test/brassaia-tezos
git filter-repo --path-rename src/irmin:lib_brassaia
git filter-repo --path-rename src/irmin-pack:lib_brassaia_pack
git filter-repo --path-rename src/irmin-tezos:lib_brassaia_tezos
git filter-repo --path-rename src/ppx_irmin:lib_ppx_brassaia
git filter-repo --path-rename src/irmin-test:test/helpers
