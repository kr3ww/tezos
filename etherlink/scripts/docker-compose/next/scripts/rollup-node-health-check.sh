#!/bin/sh

[ "$(curl -sf http://rollup-node:8932/health | jq '.healthy')" = false ]
