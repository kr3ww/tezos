#!/bin/sh

RES=0
GOLDEN="src/bin_dal_node/script-inputs/dal_store_migrations"
CURRENT="$(mktemp)"

COMMAND="${1}"

find src/bin_dal_node/migrations/ -name "*.sql" -print |
  sort |
  xargs sha256sum \
    >> "${CURRENT}"

case "${COMMAND}" in
"check")
  diff -u "${GOLDEN}" "${CURRENT}"
  RES=$?
  rm "${CURRENT}"
  ;;
"promote")
  mv "${CURRENT}" "${GOLDEN}"
  ;;
*)
  echo "usage:"
  echo "  $0 check"
  echo "  $0 promote"
  ;;
esac

exit ${RES}
