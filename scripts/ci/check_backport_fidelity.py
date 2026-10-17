#!/usr/bin/env python3
#
# SPDX-License-Identifier: MIT
# SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>
#
"""Check that a backport merge request reproduces its upstream commits verbatim.

Advisory: it never blocks a pipeline. Its purpose is to tell a reviewer which
commits of a backport are mechanical cherry-picks, and which diverged from
their upstream original and must actually be read.

Detection is driven by the merge request title, labels and target branch. The
source branch name is never used: it follows no usable convention here.

Output is a JUnit report plus a summary on standard output.
"""

import argparse
import os
import re
import sys
from xml.etree import ElementTree

from backport_fidelity import (
    DEFAULT_API,
    DEFAULT_PROJECT,
    DIFFERS,
    IDENTICAL,
    UNMATCHED,
    UNVERIFIABLE,
    Api,
    check_commits,
    collect_upstream_commits,
    count_of,
    is_backport,
    parse_source_mrs,
)

# Longest diff excerpt embedded in a JUnit failure, in characters.
MAX_DIFF_CHARS = 8000

UNMATCHED_EXPLANATION = (
    "No commit with this subject was found in any declared source merge "
    "request. Either the source merge request is not declared in the "
    "description, or the commit was reworded."
)

# XML 1.0 forbids most control characters outright; ElementTree emits them
# regardless, producing a report no parser can read.
INVALID_XML_CHARS = re.compile(
    "[^\u0009\u000a\u000d\u0020-\ud7ff\ue000-\ufffd\U00010000-\U0010ffff]"
)

REPLACEMENT_CHAR = "\ufffd"


def xml_safe(text):
    return INVALID_XML_CHARS.sub(REPLACEMENT_CHAR, text or "")


def write_junit(path, results, source_report, error=None):
    suite = ElementTree.Element("testsuite", name="backport-fidelity")
    if error is not None:
        case = ElementTree.SubElement(
            suite,
            "testcase",
            classname="backport-fidelity",
            name="check failed",
        )
        failure = ElementTree.SubElement(
            case, "failure", message="check errored"
        )
        failure.text = xml_safe(error)
    elif not results:
        case = ElementTree.SubElement(
            suite, "testcase", classname="backport-fidelity", name="no commits"
        )
        ElementTree.SubElement(case, "skipped", message="nothing to verify")
    for result in results:
        case = ElementTree.SubElement(
            suite,
            "testcase",
            classname="backport-fidelity",
            name=xml_safe(
                f"{result.commit['id'][:9]} {result.commit['title']}"
            ),
        )
        if result.verdict in (DIFFERS, UNMATCHED, UNVERIFIABLE):
            failure = ElementTree.SubElement(
                case, "failure", message=result.verdict
            )
            detail = result.detail
            if len(detail) > MAX_DIFF_CHARS:
                cut = len(detail) - MAX_DIFF_CHARS
                detail = (
                    detail[:MAX_DIFF_CHARS]
                    + f"\n… truncated, {cut} more characters"
                )
            failure.text = xml_safe(detail) or UNMATCHED_EXPLANATION
        if result.ambiguous:
            note = ElementTree.SubElement(case, "system-err")
            note.text = (
                "several upstream commits share this subject; compared "
                f"against {result.upstream_sha[:9]}, the first of them"
            )
    # Set after the placeholder cases so the attribute matches the count.
    cases = suite.findall("testcase")
    suite.set("tests", str(len(cases)))
    suite.set(
        "failures", str(sum(1 for c in cases if c.find("failure") is not None))
    )
    summary = ElementTree.SubElement(suite, "system-out")
    summary.text = xml_safe(
        "\n".join(
            f"!{iid}: {status} ({commits} commits)"
            for iid, status, commits in source_report
        )
    )
    os.makedirs(os.path.dirname(path) or ".", exist_ok=True)
    ElementTree.ElementTree(suite).write(
        path, encoding="utf-8", xml_declaration=True
    )


def render_summary(results, source_report):
    """A human-readable summary for the job log."""
    identical = count_of(results, IDENTICAL)
    differs = count_of(results, DIFFERS)
    unmatched = count_of(results, UNMATCHED)
    unverifiable = count_of(results, UNVERIFIABLE)

    if not source_report:
        headline = (
            "No upstream merge request was declared, so nothing was verified."
        )
    elif differs or unmatched or unverifiable:
        headline = (
            f"{differs + unmatched + unverifiable} of {len(results)} commits "
            f"need a "
            f"closer look; "
            f"{identical} reproduce their upstream original exactly."
        )
    else:
        headline = (
            f"All {len(results)} commits reproduce their upstream originals."
        )

    lines = [
        "",
        "Backport fidelity",
        "=================",
        "",
        headline,
        "",
        f"{identical} identical, {differs} differ, "
        f"{unmatched} unmatched, {unverifiable} unverifiable",
        "",
        "Source merge requests:",
    ]
    lines += [
        f"  !{iid}: {status} ({commits} commits)"
        for iid, status, commits in source_report
    ] or ["  (none declared)"]

    # An ambiguous IDENTICAL is listed too: several upstream commits shared the
    # subject, so the comparison may be against the wrong original.
    interesting = [r for r in results if r.verdict != IDENTICAL or r.ambiguous]
    if interesting:
        lines += ["", "Commits to review:"]
        for result in interesting:
            upstream = result.upstream_sha[:9] if result.upstream_sha else "-"
            flag = " [ambiguous subject]" if result.ambiguous else ""
            lines.append(
                f"  {result.commit['id'][:9]}  {result.verdict:<15}  "
                f"{result.commit['title']}  "
                f"(upstream {upstream})"
                f"{flag}"
            )
    lines += [
        "",
        "Advisory only: a difference is often a legitimate adaptation to the "
        "target branch. Per-commit diffs are in the JUnit report.",
    ]
    return "\n".join(lines)


def run(args):
    api = Api(args.api, args.project)
    merge_request = api.get(f"/merge_requests/{args.mr}")

    if not is_backport(merge_request):
        print(f"!{args.mr} is not a backport (title and labels do not say so).")
        return None, None

    declared = re.search(
        r"backport", f"{merge_request.get('title') or ''}", re.IGNORECASE
    )
    source_iids = [
        iid
        for iid in parse_source_mrs(
            merge_request.get("title"), merge_request.get("description")
        )
        # A merge request may not cite itself as its own upstream: the author
        # writes the description, and self-comparison reports every commit
        # IDENTICAL.
        if str(iid) != str(args.mr)
    ]
    print(f"Declared source merge requests: {source_iids or 'none'}")
    if not source_iids and not declared:
        # Detection came only from the target branch, and nothing was declared:
        # this is release-only work, not a backport with a missing declaration.
        print("No upstream source declared; nothing to verify.")
        return None, None

    own, _ = api.get_all_checked(f"/merge_requests/{args.mr}/commits")
    commits = list(reversed(own))
    source_report = []
    upstream = collect_upstream_commits(api, source_iids, source_report)

    return check_commits(api, commits, upstream), source_report


def parse_args(argv):
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument(
        "--mr",
        default=os.environ.get("CI_MERGE_REQUEST_IID"),
        help="merge request iid (default: $CI_MERGE_REQUEST_IID)",
    )
    parser.add_argument(
        "--project",
        default=(
            os.environ.get("CI_MERGE_REQUEST_PROJECT_ID")
            or os.environ.get("CI_PROJECT_ID")
            or DEFAULT_PROJECT
        ),
        help="project id or path (default: $CI_MERGE_REQUEST_PROJECT_ID)",
    )
    parser.add_argument(
        "--api",
        default=os.environ.get("CI_API_V4_URL") or DEFAULT_API,
        help="GitLab API root (default: $CI_API_V4_URL)",
    )
    parser.add_argument(
        "--junit",
        default=os.environ.get(
            "JUNIT_PATH", "test_results/backport_fidelity.xml"
        ),
        help="where to write the JUnit report",
    )
    return parser.parse_args(argv)


def main(argv=None):
    args = parse_args(argv)
    if not args.mr:
        print("No merge request iid; nothing to check.")
        return 0

    try:
        results, source_report = run(args)
    except Exception as error:  # pylint: disable=broad-except
        # The check is advisory: a GitLab outage, an auth problem or a schema
        # change must not paint a failed job on an unrelated merge request. It
        # must still be visible, so it is reported rather than swallowed.
        print(f"backport fidelity check failed: {error}", file=sys.stderr)
        write_junit(args.junit, [], [], error=str(error))
        return 0

    if results is None:
        write_junit(args.junit, [], [])
        return 0

    for result in results:
        flag = "  [ambiguous subject]" if result.ambiguous else ""
        print(
            f"{result.commit['id'][:9]}  {result.verdict:<15}  "
            f"{result.commit['title']}{flag}"
        )
    write_junit(args.junit, results, source_report)
    print(render_summary(results, source_report))
    print(f"\nWrote {args.junit}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
