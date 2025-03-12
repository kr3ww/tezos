#! /bin/bash

## This script generates a graph of Gitlab merge requests belonging to
## some tezos/tezos milestones given as argument.

## Usage: ./mr_graph.sh 'title-of-milestone' 'title-of-other-milestone' ...

## Dependencies:
##  - bash
##  - sed
##  - jq
##  - graphviz
##  - poetry
##  - the python-gitlab package: https://python-gitlab.readthedocs.io/en/stable/index.html
##

tmpfile="/tmp/graph"
rm -f "$tmpfile"
i=0

echo 'digraph g {' > "$tmpfile"

for milestone in "$@"; do
  echo "Fetching MRs in milestone $milestone"
  poetry run gitlab -o json -f 'iid,source_branch,target_branch,has_conflicts,reference,web_url,detailed_merge_status,assignee' project-merge-request list --project-id 3836952 --milestone "$milestone" --state opened | jq 'map("\"" + .source_branch + "\" -> \"" + .target_branch + "\" [URL=\""+.web_url+"\",label=\"" + .reference + "(" + .detailed_merge_status + " -> " + .assignee.username + ")\", color=" + (if .has_conflicts == true then "red" else "blue" end) + ", style=" + if .assignee.username == "rafoo_" then "dotted" else "solid" end + "]; ")|reduce .[] as $item (""; . + $item)' | sed 's/\\"/"/g' | sed "s/\"\(.*\)\"/subgraph cluster_$i { color=black; label=\"$milestone\"; \1}/" >> "$tmpfile"
  i=$((i + 1))
done

echo '}' >> "$tmpfile"

dot -Tx11 < "$tmpfile"
