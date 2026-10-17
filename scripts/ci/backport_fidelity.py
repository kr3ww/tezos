#
# SPDX-License-Identifier: MIT
# SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>
#
"""Comparison logic for the backport fidelity check.

This module is the library half: the GitLab client, the parsing of what a
backport claims to reproduce, and the comparison itself. It renders nothing and
has no entry point. Presentation lives in ``check_backport_fidelity.py``.
Split for file size, not testability: the boundary is comparison against
presentation, and the tests import both.
"""

import json
import re
import sys
import time
import typing
import urllib.error
import urllib.parse
import urllib.request
from typing import NamedTuple

DEFAULT_API = "https://gitlab.com/api/v4"
DEFAULT_PROJECT = "tezos/tezos"

MAX_ATTEMPTS = 2
RETRY_DELAY_SECONDS = 5
REQUEST_TIMEOUT = 180
PER_PAGE = 100

# A paginating endpoint that ignored our page parameter would otherwise spin
# until the job times out, accumulating every page in memory.
MAX_PAGES = 50

# A backport description embeds the upstream description verbatim, which
# routinely carries unrelated !NNNNN references. Each one costs an API call.
MAX_SOURCE_MRS = 20

IDENTICAL = "IDENTICAL"
DIFFERS = "DIFFERS"
UNVERIFIABLE = "UNVERIFIABLE"
UNMATCHED = "UNMATCHED"

# A hunk header. Everything after the second "@@" is git's enclosing-function
# context, which identifies *where* the change lands without using a line
# number that drifts between branches.
HUNK_RE = re.compile(r"^@@ -\d+(?:,\d+)? \+\d+(?:,\d+)? @@")

# Stands in for a file whose change the diff endpoint does not express as
# hunks: a binary file comes back as "Binary files a/x and b/x differ", which
# is the same string whatever the content became. Two different binary changes
# would otherwise both reduce to "no changed lines" and compare equal.
OPAQUE_MARKER = "<non-textual change, not comparable from the diff API>"


class FileChange(NamedTuple):
    """One file's contribution to a normalised diff.

    The metadata matters: deleting a file and emptying it emit the same ``-``
    lines, and a mode change emits none at all.
    """

    path: str
    old_path: typing.Optional[str]
    new_file: bool
    deleted_file: bool
    renamed_file: bool
    a_mode: typing.Optional[str]
    b_mode: typing.Optional[str]
    lines: tuple


class Result(NamedTuple):
    """The verdict on one commit of the backport."""

    commit: dict
    verdict: str
    upstream_sha: typing.Optional[str]
    detail: str
    # More than one upstream commit shared this subject, so the comparison may
    # be against the wrong original.
    ambiguous: bool


class Api:
    """Minimal paginating GitLab API client (standard library only)."""

    def __init__(self, base_url, project):
        self.base_url = base_url.rstrip("/")
        self.project = urllib.parse.quote(str(project), safe="")

    def _request(self, path, params=None):
        url = f"{self.base_url}/projects/{self.project}{path}"
        if params:
            url = f"{url}?{urllib.parse.urlencode(params)}"
        body = self._send_with_retries(urllib.request.Request(url), path)
        return json.loads(body) if body else None

    def _send_with_retries(self, request, path):
        """Retry once: gitlab.com throttles unauthenticated traffic."""
        last_error = None
        for attempt in range(MAX_ATTEMPTS):
            try:
                with urllib.request.urlopen(
                    request, timeout=REQUEST_TIMEOUT
                ) as response:
                    return response.read()
            except urllib.error.HTTPError as error:
                if not (error.code == 429 or 500 <= error.code < 600):
                    raise
                last_error = error
            except (urllib.error.URLError, TimeoutError) as error:
                last_error = error
            if attempt + 1 < MAX_ATTEMPTS:
                print(f"  {path}: {last_error}, retrying", file=sys.stderr)
                time.sleep(RETRY_DELAY_SECONDS)
        raise last_error

    def get(self, path, params=None):
        return self._request(path, params=params)

    def get_all_checked(self, path):
        """Every page of a listing, plus whether it was clipped at MAX_PAGES.

        A clipped diff compared as if complete would hide a divergence past the
        last page behind an IDENTICAL verdict.
        """
        collected = []
        for page in range(1, MAX_PAGES + 1):
            batch = self._request(path, {"per_page": PER_PAGE, "page": page})
            if not batch:
                return collected, False
            collected.extend(batch)
            if len(batch) < PER_PAGE:
                return collected, False
        print(f"  {path}: stopped at {MAX_PAGES} pages", file=sys.stderr)
        return collected, True


# A release branch: anything merged here is a backport, said or not.
RELEASE_BRANCH_RE = re.compile(r"v\d+(?:\.\d+)*-release", re.IGNORECASE)


def is_backport(merge_request):
    """A merge request is a backport if it says so, or if it targets a release.

    Never the source branch name: a survey of 60 backport merge requests found
    at least five mutually incompatible shapes.

    The target branch matters because the title and labels are written by the
    party being audited — "port !22524 to the release branch" opts out of the
    check entirely.
    """
    target = merge_request.get("target_branch") or ""
    if RELEASE_BRANCH_RE.fullmatch(target):
        return True
    if re.search(r"backport", merge_request.get("title") or "", re.IGNORECASE):
        return True
    for label in merge_request.get("labels") or []:
        # A label is a string on this endpoint, but an object on others.
        name = label.get("name", "") if isinstance(label, dict) else str(label)
        if re.search(r"backport", name, re.IGNORECASE):
            return True
    return False


def strip_code(text):
    """Remove fenced and inline code spans from a description.

    A merge request that documents this convention carries an example trailer;
    MR !22810's own description made the job treat a non-backport as a backport
    and report every commit as unmatched.
    """
    if not text:
        return ""
    without_fences = re.sub(r"```.*?```", " ", text, flags=re.DOTALL)
    without_fences = re.sub(
        r"^(?: {4}|\t).*$", " ", without_fences, flags=re.MULTILINE
    )
    return re.sub(r"`[^`\n]*`", " ", without_fences)


def parse_source_mrs(title, description):
    """Extract the upstream merge request iids a backport claims to reproduce.

    A ``Backport-Of:`` trailer is authoritative: when present it is used alone.

    Otherwise the title yields bare ``!NNNNN`` references — a backport title
    reliably names its source — while the description yields only explicit
    ``merge_requests/NNNNN`` links. A bare reference in running prose is
    discussion, not a declaration: !22810's own description mentions three
    merge requests in passing, and reading those as sources reported all five
    of its commits unmatched.
    """
    body = strip_code(description)
    text = f"{title}\n{body}"

    # Only the first trailer: backport_tz.sh embeds the upstream description
    # verbatim, so backporting a backport carries a second one.
    trailer = re.search(r"^Backport-Of:(.*)$", text, re.MULTILINE)
    if trailer:
        trailer_iids = [
            int(iid) for iid in re.findall(r"!(\d{3,6})\b", trailer.group(1))
        ]
        if trailer_iids:
            return _dedupe(trailer_iids)[:MAX_SOURCE_MRS]

    found = [int(iid) for iid in re.findall(r"!(\d{3,6})\b", title or "")]
    found += [
        int(iid) for iid in re.findall(r"merge_requests/(\d{3,6})\b", body)
    ]
    return _dedupe(found)[:MAX_SOURCE_MRS]


def _dedupe(values):
    # dict preserves insertion order and is O(n); list membership was quadratic,
    # and a merge request description is written by the party being audited.
    return list(dict.fromkeys(values))


def normalise_diff(diff_entries):
    """Reduce a commit's diff to the lines it actually changes.

    Context lines and blob hashes are dropped: they legitimately differ between
    a backport branch and master, and comparing them misreports roughly a third
    of a large backport's commits as divergent.

    File headers are skipped **positionally** — everything before the first
    ``@@`` of an entry — rather than by matching a ``---``/``+++`` prefix. A
    prefix test also eats changed content: an RST underline (``----``) or a YAML
    document separator (``---``) is a real line whose removal must be visible,
    and dropping it silently turns a divergence into IDENTICAL.

    An entry carrying no hunk at all is marked opaque rather than treated as
    empty, for the same reason: see OPAQUE_MARKER.
    """
    normalised = []
    for entry in diff_entries:
        lines = []
        in_hunk = False
        # split("\n"), never splitlines(): the latter also breaks on \v \f \r
        # \x1c \x1d \x1e \x85 \u2028 \u2029. A form feed is legal in an OCaml
        # source, and the tail of a line split there loses its +/- prefix and is
        # dropped as context — silently erasing whatever was appended after it.
        for line in (entry.get("diff") or "").split("\n"):
            header = HUNK_RE.match(line)
            if header:
                in_hunk = True
                # The hunk's enclosing-function context, never its line
                # numbers. Without it, removing a guard from a *different*
                # function compares equal. With line numbers instead, ordinary
                # release-branch drift flagged 9 of 33 mechanical cherry-picks
                # on !22804 as divergent.
                #
                # This names the enclosing definition, not the position within
                # it: two edits inside one function, or any edit in a file with
                # no column-0 anchor (JSON, indented YAML), share a key. Those
                # cases are position-blind by construction.
                lines.append("@@" + line[header.end() :].rstrip())
            elif in_hunk and line.startswith(("+", "-", "\\")):
                # "\\ No newline at end of file" is kept: a trailing-newline
                # difference is a real difference.
                lines.append(line)
        suppressed = any(
            entry.get(flag) for flag in ("too_large", "collapsed", "generated")
        )
        if not in_hunk or suppressed:
            # No hunks reached us. That is not "nothing changed" — the entry
            # only exists because the file did change. GitLab returns a fixed
            # "Binary files ... differ" string, or an empty diff for a file it
            # pruned or a mode-only change. Comparing those as empty would make
            # two different changes equal.
            lines = [OPAQUE_MARKER]
        normalised.append(
            FileChange(
                path=entry.get("new_path") or entry.get("old_path") or "",
                old_path=entry.get("old_path"),
                new_file=bool(entry.get("new_file")),
                deleted_file=bool(entry.get("deleted_file")),
                renamed_file=bool(entry.get("renamed_file")),
                a_mode=entry.get("a_mode"),
                b_mode=entry.get("b_mode"),
                lines=tuple(lines),
            )
        )
    normalised.sort(key=_sort_key)
    return tuple(normalised)


def _sort_key(change):
    """Total order over FileChange, tolerating None in any optional field."""
    return tuple(
        "" if value is None else str(value) for value in change[:-1]
    ) + (change.lines,)


def render_diff(normalised):
    chunks = []
    for change in normalised:
        chunks.append(change.path)
        chunks.extend(change.lines)
    return "\n".join(chunks)


def has_opaque(normalised):
    return any(OPAQUE_MARKER in change.lines for change in normalised)


def classify(backport_diff, upstream_diff):
    if has_opaque(backport_diff) or has_opaque(upstream_diff):
        # Equal marker strings prove nothing about equal content.
        return UNVERIFIABLE
    if backport_diff == upstream_diff:
        return IDENTICAL
    return DIFFERS


def collect_upstream_commits(api, source_iids, report):
    """Map upstream commit subject -> [sha], over every declared source MR.

    Every candidate is kept: two upstream commits can share a subject, and
    silently taking the first risks comparing against the wrong original.

    A declared source is believed only if it is merged. The description is
    written by the party being audited, so without this an author can open a
    scratch merge request holding the divergent commit, cite it, and have the
    commit compare IDENTICAL against itself.

    Deliberately no condition on the source's target branch: a backport may
    legitimately come from a branch other than the default one — a release
    branch feeding an older one, or one product branch feeding another.

    A source merge request that cannot be read is recorded in the report and
    skipped; it never aborts the run.
    """
    by_subject = {}
    for iid in source_iids:
        try:
            source = api.get(f"/merge_requests/{iid}")
            state = source.get("state")
            if state != "merged":
                report.append((iid, f"rejected (not merged: {state})", 0))
                continue
            commits, _ = api.get_all_checked(f"/merge_requests/{iid}/commits")
        except urllib.error.HTTPError as error:
            report.append((iid, f"unreadable (HTTP {error.code})", 0))
            continue
        except Exception as error:  # pylint: disable=broad-except
            # Includes an empty response body, which _request returns as None.
            report.append((iid, f"unreadable ({error})", 0))
            continue
        for commit in commits:
            by_subject.setdefault(commit["title"], []).append(commit["id"])
        report.append((iid, "resolved", len(commits)))
    return by_subject


def diff_of(api, sha):
    """Normalised diff of one commit; opaque if the listing was clipped."""
    entries, truncated = api.get_all_checked(f"/repository/commits/{sha}/diff")
    if not entries:
        # An empty listing is "we learned nothing", not "nothing changed";
        # comparing two of them yields IDENTICAL.
        return (_opaque("<no diff returned>"),)
    diff = normalise_diff(entries)
    if truncated:
        diff += (_opaque(f"<listing truncated at {MAX_PAGES} pages>"),)
    return diff


def _opaque(path):
    """A stand-in entry for something the diff endpoint could not express."""
    return FileChange(
        path=path,
        old_path=None,
        new_file=False,
        deleted_file=False,
        renamed_file=False,
        a_mode=None,
        b_mode=None,
        lines=(OPAQUE_MARKER,),
    )


def check_commits(api, backport_commits, upstream_by_subject):
    """Classify every commit of the backport against its upstream original.

    When several upstream commits share the subject, the first is used and the
    result is flagged ambiguous.
    """
    results = []
    for commit in backport_commits:
        candidates = upstream_by_subject.get(commit["title"], [])
        if not candidates:
            results.append(Result(commit, UNMATCHED, None, "", False))
            continue
        try:
            backport_diff = diff_of(api, commit["id"])
            # The first candidate, never the best-matching one. Picking the
            # most benign verdict across candidates sharing a subject reports
            # IDENTICAL when a commit diverged from its true original but
            # happens to match a sibling — a false IDENTICAL with no attacker
            # involved. Comparing against the wrong sibling instead yields a
            # false DIFFERS, which is the safe direction to be wrong in.
            upstream_sha = candidates[0]
            upstream_diff = diff_of(api, upstream_sha)
            verdict = classify(backport_diff, upstream_diff)
        except Exception as error:  # pylint: disable=broad-except
            # One unreadable or malformed commit must not discard every verdict
            # already computed for the others. Deliberately broad: a schema
            # surprise from the API is exactly what must not void the report.
            results.append(
                Result(
                    commit,
                    UNVERIFIABLE,
                    None,
                    f"diff unavailable: {error}",
                    False,
                )
            )
            continue
        detail = ""
        if verdict != IDENTICAL:
            detail = (
                f"backport {commit['id'][:9]}:\n"
                f"{render_diff(backport_diff)}\n\n"
                f"upstream {upstream_sha[:9]}:\n{render_diff(upstream_diff)}"
            )
        results.append(
            Result(commit, verdict, upstream_sha, detail, len(candidates) > 1)
        )
    return results


def count_of(results, verdict):
    return sum(1 for result in results if result.verdict == verdict)
