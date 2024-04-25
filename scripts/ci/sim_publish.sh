#!/usr/bin/env bash

set -e

cd "${CI_PROJECT_DIR}" || exit 1

cd contrib/ai-simulator/ || exit 1

npm install
make css
make build

if [ "${CI_COMMIT_REF_NAME}" == "master" ]; then
  git clone git@gitlab.com:tezos/ai-simulator.git ai-simulator-git
  rsync --recursive --links --perms --delete site/ ai-simulator-git/public/
  cd ai-simulator-git || exit 2

  if [ -z "$(git status -s)" ]; then
    echo "Nothing to commit!"
  else
    git add public
    git commit -m "Publish simulator ${CI_COMMIT_SHA}"
    git push origin master
  fi
else
  echo "Skip pushing simulator. Only pushing for real master"
fi
