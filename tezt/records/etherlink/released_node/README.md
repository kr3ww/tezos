Records for the `etherlink.tezt-released_node` job, fetched by
`scripts/ci/update_records/update.exe` after a pipeline has run.

This directory must exist even while it is empty: Tezt reads
`--from-record tezt/records/etherlink/released_node` at startup and fails
outright when the path does not exist, so the first run of the job would
otherwise crash before selecting a single test. Only files named
`<n>.json` are read as records, and only those are pruned when records are
updated, so this file is inert.
