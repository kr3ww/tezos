# Backports

## Creating a backport

`backport_tz.sh` cherry-picks the commits of a merge request onto a release
branch and opens a pre-filled merge request for the result:

```sh
./devtools/backports/backport_tz.sh --version v25 --mr 22524
```

It writes a description containing a `Backport-Of:` trailer and the list of
upstream commit SHAs it picked.

## Declaring the source merge requests

A backport merge request should say which upstream merge requests it
reproduces, in one of these forms — most explicit first:

```
Backport-Of: !22781, !22782
```

Failing that, a `!NNNNN` reference in the **title**, or a merge request **link**
in the description, is picked up. A bare `!NNNNN` in the description's prose is
treated as discussion, not a declaration.

Declaring the sources is what lets CI tell a reviewer which commits are
mechanical cherry-picks. It is not enforced: an undeclared backport simply
gets no report.

## The `backport_fidelity` CI job

Runs on every merge request whose **title** or **labels** mention a backport,
and on every merge request targeting a release branch. Never on source branch
names, which follow no usable convention here. For each commit
it finds the upstream original and compares the two patches, ignoring context
lines and blob hashes, which legitimately differ between branches.

Each commit is reported as:

| Verdict | Meaning |
| --- | --- |
| `IDENTICAL` | reproduces its upstream original exactly |
| `DIFFERS` | the patch was adapted |
| `UNVERIFIABLE` | the diff could not be compared (binary, mode-only, pruned, or unreadable) |
| `UNMATCHED` | no upstream commit with this subject was found |

Results appear as a JUnit report in the merge request widget, and as a summary
in the job log.

Two limits worth knowing. A hunk is keyed on its enclosing definition, not its
position inside it, so two edits within one function — or any edit to a file
with no column-0 anchor, such as JSON — compare equal. And the upstream side is
whatever the description declares, checked only to be a merged merge request.

**The job is advisory and never blocks a pipeline.** A `DIFFERS` verdict is
frequently correct: adapting a patch to a release branch that lacks some
prerequisite is normal, and so is an image-tag bump whose starting value
differs per branch. The job says where to look, not what is wrong.

The check reads only and holds no API token. A merge request pipeline runs code
from the merge request's own branch, so a token placed in that environment
would be readable by anyone able to open a merge request; posting a comment is
not worth that exposure.

Run it by hand against any merge request:

```sh
./scripts/ci/check_backport_fidelity.py --mr 22804
```

Its unit tests need no dependency beyond python3:

```sh
./scripts/ci/test_backport_fidelity.py
```
