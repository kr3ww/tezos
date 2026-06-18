# gdoc_sync.py — two-way Markdown ↔ Google Doc sync

Keeps a local `.md` file and a Google Doc in sync, in both directions, using
the Drive API's native Markdown import/export. Pure Python stdlib; auth via
`gcloud`.

## How it works (the sync model)

For each synced file `FILE.md`, two sidecar files live next to it:

| file | role |
|---|---|
| `FILE.md.gdoc.json` | doc id + URL |
| `FILE.md.gdoc.base.md` | snapshot of the content at the last sync — the **merge base**. Never edit it. |

`sync` exports the Doc as markdown and does a 3-way merge
(`git merge-file`) between **local**, **base**, and **doc**:

- changed only locally → pushed to the Doc
- changed only in the Doc → pulled into the file
- changed on both sides, different regions → merged automatically and pushed
- changed on both sides, same region → conflict markers written into
  `FILE.md`; resolve them, then `push`

After every successful sync, the Doc is re-exported and that text becomes
both the new base **and** the new local content. This *canonicalization*
means your local file is rewritten to the round-tripped form (Google
normalizes list markers, spacing, etc. — the script undoes its
backslash-escaping noise). The upside: what's in git is exactly what the
Doc says, and the next sync sees no phantom diffs.

Commit the sidecars to git along with the file.

## One-time setup

Authenticate gcloud with the Drive scope (run with a `!` prefix in a Claude
Code session, or in any terminal):

```sh
gcloud auth application-default login \
  --scopes=https://www.googleapis.com/auth/drive,https://www.googleapis.com/auth/cloud-platform
```

This opens a browser; use your @nomadic-labs.com account (the Docs you sync
must be shared with it, with edit rights).

## Test drive

```sh
cd dal-pq-notes
printf '# Sync test\n\nHello from markdown.\n\n- item one\n- item two\n' > sync-test.md

# 1. create the doc
scripts/gdoc_sync.py create sync-test.md --title "gdoc-sync test"

# 2. open the printed URL, edit something in the Doc, then:
scripts/gdoc_sync.py status sync-test.md -v   # see what changed on each side
scripts/gdoc_sync.py sync sync-test.md        # pull the edit into sync-test.md

# 3. edit sync-test.md locally, then:
scripts/gdoc_sync.py sync sync-test.md        # push it to the Doc

# 4. edit BOTH the same paragraph, then sync again to see a conflict:
scripts/gdoc_sync.py sync sync-test.md
# ... resolve the <<<<<<< markers in sync-test.md ...
scripts/gdoc_sync.py push sync-test.md
```

## Commands

| command | what it does |
|---|---|
| `create FILE.md [--title T] [--parent FOLDER_ID]` | create a new Google Doc from the file |
| `link FILE.md DOC_ID_OR_URL` | attach the file to an existing Doc (base = current Doc content, so local differences then count as local edits) |
| `sync FILE.md` | **the main command** — 3-way merge, push/pull as needed |
| `status FILE.md [-v]` | show what changed on each side since the last sync (`-v` for full diffs) |
| `pull FILE.md` | force Doc → local, discarding local edits |
| `push FILE.md` | force local → Doc, discarding Doc edits (also publishes a conflict resolution) |

Global flag `--raw` (before the subcommand) skips the cleanup of Google's
backslash-escaping if it ever mangles something.

## Caveats

- **Comments/suggestions don't round-trip.** Pushing replaces the Doc body,
  so existing comments lose their text anchor (the threads survive in the
  comment sidebar). Workflow that works: let reviewers comment, *read* the
  comments in the Doc, apply changes in markdown, push. Reviewer *edits*
  (not comments) merge fine.
- **Lossy at the edges**: headings, lists, tables, links, bold/italic, code
  are fine; images, equations, and exotic formatting are not.
- After a conflict, `push` overwrites any Doc edits made *since the export
  that conflicted* — resolve promptly.
- The escape-cleanup unescapes `\*`, `\-`, etc. If a Doc genuinely contains
  literal markdown syntax as text, use `--raw`.
- Export is capped at 10 MB by the API — a non-issue for prose.

## Troubleshooting

| symptom | fix |
|---|---|
| `HTTP 403 ... SERVICE_DISABLED` | enable the Drive API on the ADC quota project: `gcloud services enable drive.googleapis.com` (and/or `gcloud auth application-default set-quota-project PROJECT`) |
| `HTTP 401` / `invalid_grant` | re-run the `gcloud auth application-default login` command above |
| `HTTP 403 insufficient scopes` | same — the login must include the `drive` scope |
| `HTTP 404` | wrong doc id, or the Doc isn't shared with the authenticated account |
| no gcloud at all | set `GDOC_SYNC_TOKEN` to an OAuth access token with the Drive scope (e.g. from the [OAuth playground](https://developers.google.com/oauthplayground)) |
