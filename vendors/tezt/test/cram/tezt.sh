#!/bin/sh

dune exec ./main.exe -- --no-log-timestamp "$@" 2>&1
