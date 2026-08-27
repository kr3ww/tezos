#!/bin/sh
# Test stub for the aws CLI (see test_version_manager.ml): makes
# "aws s3 ls s3://<key>" succeed iff <key> is a line of the file
# named by AWS_STUB_EXISTING.
grep -qxF "${3#s3://}" "${AWS_STUB_EXISTING}"
