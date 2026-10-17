#!/usr/bin/env python3
#
# SPDX-License-Identifier: MIT
# SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>
#
"""Unit tests for the backport fidelity check.

Run directly (``./scripts/ci/test_backport_fidelity.py``) or under unittest;
no third-party dependency, so it works in any image carrying python3.
"""

import os
import sys
import tempfile
import unittest
import urllib.error
from xml.etree import ElementTree

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))

# pylint: disable=wrong-import-position
import backport_fidelity as bf
import check_backport_fidelity as cli


def hunk(*lines):
    """One diff entry whose hunk contains the given raw diff lines."""
    return [
        {"new_path": "f.txt", "diff": "@@ -1,3 +1,3 @@\n" + "\n".join(lines)}
    ]


def lines_of(normalised):
    """The changed lines per path, ignoring file metadata."""
    return tuple((change.path, change.lines) for change in normalised)


class DetectionTest(unittest.TestCase):
    def test_title_marks_a_backport(self):
        self.assertTrue(bf.is_backport({"title": "v25: Backport !22524"}))

    def test_ordinary_merge_request_is_not_a_backport(self):
        self.assertFalse(
            bf.is_backport({"title": "Changelog: Reword security wording"})
        )


class SourceParsingTest(unittest.TestCase):
    def test_trailer_is_authoritative_and_suppresses_the_loose_scan(self):
        # The embedded upstream description carries an unrelated !99999; a
        # trailer must not let it through.
        got = bf.parse_source_mrs(
            "v25: Backport", "Backport-Of: !22781, !22782\n\nsee also !99999"
        )
        self.assertEqual(got, [22781, 22782])

    def test_a_reference_in_prose_is_discussion_not_a_declaration(self):
        """!22810's own description mentioned three merge requests in passing;
        reading them as sources reported all five of its commits unmatched."""
        described = (
            "## Example - !22804 (33 commits)\n\n"
            "the two UNMATCHED come from !21896 and !21954."
        )
        self.assertEqual(
            bf.parse_source_mrs(
                "CI: check that backports reproduce", described
            ),
            [],
        )

    def test_bare_reference_and_url(self):
        self.assertEqual(
            bf.parse_source_mrs("v25: Backport !22524", ""), [22524]
        )
        self.assertEqual(
            bf.parse_source_mrs("v25 backport", "…/merge_requests/22125"),
            [22125],
        )

    def test_a_title_range_still_yields_its_endpoints(self):
        self.assertEqual(
            bf.parse_source_mrs("v25.2: Backport !22781 ~ !22788", ""),
            [22781, 22788],
        )

    def test_reference_count_is_capped(self):
        many = " ".join(f"…/merge_requests/{20000 + i}" for i in range(50))
        self.assertEqual(
            len(bf.parse_source_mrs("backport", many)), bf.MAX_SOURCE_MRS
        )

    def test_no_reference_yields_nothing(self):
        self.assertEqual(bf.parse_source_mrs("v25 backport", "no refs"), [])


class NormalisationTest(unittest.TestCase):
    def test_context_lines_are_dropped(self):
        got = lines_of(bf.normalise_diff(hunk(" context", "+added")))
        self.assertEqual(got, (("f.txt", ("@@", "+added")),))

    def test_plus_prefixed_content_is_kept(self):
        got = lines_of(bf.normalise_diff(hunk("+++added")))
        self.assertEqual(got, (("f.txt", ("@@", "+++added")),))

    def test_file_headers_before_the_first_hunk_are_dropped(self):
        entry = [
            {
                "new_path": "f.txt",
                "diff": "--- a/f.txt\n+++ b/f.txt\n@@ -1 +1 @@\n-old\n+new\n",
            }
        ]
        self.assertEqual(
            lines_of(bf.normalise_diff(entry)),
            (("f.txt", ("@@", "-old", "+new")),),
        )

    def test_no_newline_marker_is_kept(self):
        got = bf.normalise_diff(hunk("-old", "\\ No newline at end of file"))
        self.assertIn("\\ No newline at end of file", got[0].lines)


class ClassificationTest(unittest.TestCase):
    def test_identical(self):
        left = bf.normalise_diff(hunk("+a"))
        self.assertEqual(
            bf.classify(left, bf.normalise_diff(hunk("+a"))), bf.IDENTICAL
        )

    def test_real_change_differs(self):
        left = bf.normalise_diff(hunk("+a"))
        right = bf.normalise_diff(hunk("+b"))
        self.assertEqual(bf.classify(left, right), bf.DIFFERS)

    def test_underline_change_is_not_mistaken_for_identical(self):
        left = bf.normalise_diff(hunk("----", "+===="))
        right = bf.normalise_diff(hunk("+===="))
        self.assertEqual(bf.classify(left, right), bf.DIFFERS)


class OpaqueDiffTest(unittest.TestCase):
    """A binary change carries no hunks; it must never read as 'no change'."""

    BINARY = [
        {
            "new_path": "k.wasm",
            "diff": "Binary files a/k.wasm and b/k.wasm differ",
        }
    ]

    def test_two_binary_changes_are_never_identical(self):
        left = bf.normalise_diff(self.BINARY)
        right = bf.normalise_diff(self.BINARY)
        # Byte-equal marker strings, but the underlying content is unknown.
        self.assertEqual(bf.classify(left, right), bf.UNVERIFIABLE)

    def test_a_pruned_diff_is_opaque_not_empty(self):
        """GitLab returns an empty diff for a file it pruned or a mode change.

        Treating that as 'no changed lines' made two different changes to the
        same path compare IDENTICAL.
        """
        entry = [{"new_path": "k.bin", "diff": "", "too_large": True}]
        got = bf.normalise_diff(entry)
        self.assertEqual(got[0].lines, (bf.OPAQUE_MARKER,))
        self.assertEqual(bf.classify(got, got), bf.UNVERIFIABLE)

    def test_deletion_is_distinguished_from_emptying(self):
        deleted = [
            {
                "new_path": "f.txt",
                "diff": "@@ -1 +0,0 @@\n-x",
                "deleted_file": True,
            }
        ]
        emptied = [{"new_path": "f.txt", "diff": "@@ -1 +0,0 @@\n-x"}]
        self.assertEqual(
            bf.classify(bf.normalise_diff(deleted), bf.normalise_diff(emptied)),
            bf.DIFFERS,
        )


class JunitTest(unittest.TestCase):
    def _write(self, results, source_report=(), error=None):
        path = os.path.join(tempfile.mkdtemp(), "r.xml")
        cli.write_junit(path, list(results), list(source_report), error=error)
        with open(path, encoding="utf-8") as handle:
            return handle.read()

    def test_control_characters_still_produce_parseable_xml(self):
        result = bf.Result(
            {"id": "a" * 40, "title": "fix \x01 thing"},
            bf.IDENTICAL,
            "b" * 40,
            "",
            False,
        )
        ElementTree.fromstring(self._write([result]))  # must not raise

    def test_a_failed_check_is_reported_not_swallowed(self):
        root = ElementTree.fromstring(self._write([], error="HTTP 403"))
        self.assertEqual(root.get("failures"), "1")


class DeclaredSourceTest(unittest.TestCase):
    """A declared source is only believed if it is merged.

    Otherwise an author can open a scratch merge request carrying the divergent
    commit, cite it, and have the tool compare the commit against itself. No
    condition on its target branch: a backport may come from a release branch
    feeding an older one, or one product branch feeding another.
    """

    class Api:  # pylint: disable=unused-argument
        """Canned merge request metadata and one upstream commit."""

        def __init__(self, mr):
            self.mr = mr

        def get(self, path, params=None):
            return self.mr

        def get_all_checked(self, path):
            return [{"id": "b" * 40, "title": "t"}], False

    def _report_for(self, mr):
        report = []
        got = bf.collect_upstream_commits(self.Api(mr), [999], report)
        return got, report

    def test_a_merged_upstream_is_believed(self):
        got, report = self._report_for(
            {"state": "merged", "target_branch": "master"}
        )
        self.assertEqual(got, {"t": ["b" * 40]})
        self.assertEqual(report[0][1], "resolved")

    def test_an_open_scratch_merge_request_is_rejected(self):
        got, report = self._report_for(
            {"state": "opened", "target_branch": "master"}
        )
        self.assertEqual(got, {})
        self.assertIn("not merged", report[0][1])

    def test_a_source_on_another_branch_is_still_believed(self):
        """A backport may come from a branch other than the default one."""
        got, _ = self._report_for(
            {"state": "merged", "target_branch": "etherlink-ganesha"}
        )
        self.assertEqual(got, {"t": ["b" * 40]})


class SelectionTest(unittest.TestCase):
    def test_a_sibling_match_is_not_reported_identical(self):
        """A commit that diverged from its true original must not pass because
        it happens to match another upstream commit sharing the subject."""
        diffs = {
            "a" * 40: [{"new_path": "f", "diff": "@@ -1 +1 @@\n+evil"}],
            "A" * 40: [{"new_path": "f", "diff": "@@ -1 +1 @@\n+good"}],
            "B" * 40: [{"new_path": "f", "diff": "@@ -1 +1 @@\n+evil"}],
        }

        class Api:
            def get_all_checked(self, path):
                return diffs[path.split("/")[3]], False

        got = bf.check_commits(
            Api(),
            [{"id": "a" * 40, "title": "Manifest: regenerate"}],
            {"Manifest: regenerate": ["A" * 40, "B" * 40]},
        )
        self.assertEqual(got[0].verdict, bf.DIFFERS)
        self.assertTrue(got[0].ambiguous)


class AdversarialTest(unittest.TestCase):
    """Each case here reported IDENTICAL, or voided the run, before its fix."""

    def test_code_appended_after_a_line_separator_is_not_erased(self):
        """splitlines() breaks on \\v \\f \\r \\x1c-\\x1e \\x85 \\u2028 \\u2029.

        The tail of a line split there loses its +/- prefix and was dropped as
        context, silently erasing whatever followed.
        """
        clean = bf.normalise_diff(hunk("+  let fee = compute_fee ctxt op in"))
        for sep in "\v\f\r\x1c\x1d\x1e\x85\u2028\u2029":
            injected = bf.normalise_diff(
                hunk(
                    f"+  let fee = compute_fee ctxt op in{sep}  credit attacker"
                )
            )
            self.assertEqual(
                bf.classify(injected, clean), bf.DIFFERS, f"separator {sep!r}"
            )

    def test_regrouping_hunks_is_visible(self):
        one = [{"new_path": "a.ml", "diff": "@@ -1,2 +1,3 @@\n+x\n+y"}]
        two = [
            {
                "new_path": "a.ml",
                "diff": "@@ -1,1 +1,2 @@\n+x\n@@ -50,1 +51,2 @@\n+y",
            }
        ]
        self.assertEqual(
            bf.classify(bf.normalise_diff(one), bf.normalise_diff(two)),
            bf.DIFFERS,
        )

    def test_the_same_change_in_a_different_function_is_visible(self):
        """Hunk context, not line numbers.

        Removing a guard from a different function emits an identical changed
        line; without the enclosing-function context it compared equal.
        """
        upstream = [
            {
                "new_path": "apply.ml",
                "diff": "@@ -204,7 +204,6 @@ let apply_transfer ctxt src =\n"
                "-  assert (Tez.(amount > zero)) ;",
            }
        ]
        elsewhere = [
            {
                "new_path": "apply.ml",
                "diff": "@@ -917,7 +917,6 @@ let apply_delegation ctxt src =\n"
                "-  assert (Tez.(amount > zero)) ;",
            }
        ]
        self.assertEqual(
            bf.classify(
                bf.normalise_diff(elsewhere), bf.normalise_diff(upstream)
            ),
            bf.DIFFERS,
        )

    def test_the_same_change_drifted_in_the_same_function_is_tolerated(self):
        """The cost of the above must not be a false alarm on branch drift."""
        near = [
            {
                "new_path": "apply.ml",
                "diff": "@@ -204,7 +204,6 @@ let apply_transfer ctxt =\n"
                "-  assert x ;",
            }
        ]
        drifted = [
            {
                "new_path": "apply.ml",
                "diff": "@@ -399,7 +399,6 @@ let apply_transfer ctxt =\n"
                "-  assert x ;",
            }
        ]
        self.assertEqual(
            bf.classify(bf.normalise_diff(near), bf.normalise_diff(drifted)),
            bf.IDENTICAL,
        )

    def test_a_none_in_an_optional_field_does_not_raise(self):
        """A TypeError here escaped to main and voided every other verdict."""
        entries = [
            {"new_path": "a", "old_path": "x", "diff": "@@ -1 +1 @@\n+x"},
            {"new_path": "a", "old_path": None, "diff": "@@ -1 +1 @@\n+y"},
        ]
        self.assertEqual(len(bf.normalise_diff(entries)), 2)

    def test_an_example_trailer_in_a_code_block_is_not_a_declaration(self):
        described = "See:\n\n```\nBackport-Of: !22781\n```\n"
        self.assertEqual(
            bf.parse_source_mrs("CI: document backports", described), []
        )

    def test_an_indented_example_is_not_a_declaration(self):
        self.assertEqual(
            bf.parse_source_mrs("backport", "\n    Backport-Of: !9\n"), []
        )

    def test_targeting_a_release_branch_is_a_backport_whatever_the_title_says(
        self,
    ):
        self.assertTrue(
            bf.is_backport(
                {
                    "title": "port !22524 to the release branch",
                    "target_branch": "v25-release",
                }
            )
        )

    def test_only_the_authors_own_trailer_counts(self):
        """backport_tz.sh embeds the upstream description verbatim, so a
        chained backport carries a second trailer that must not be read."""
        described = (
            "Backport-Of: !22524\n\n"
            "# Original MR description\n\n"
            "Backport-Of: !11111\n"
        )
        self.assertEqual(
            bf.parse_source_mrs("v25: Backport", described), [22524]
        )

    def test_a_branch_merely_prefixed_like_a_release_is_not_one(self):
        self.assertFalse(
            bf.is_backport(
                {"title": "x", "target_branch": "v25-release-images"}
            )
        )
        self.assertTrue(
            bf.is_backport({"title": "x", "target_branch": "v25-release"})
        )

    def test_an_empty_response_body_does_not_void_the_run(self):
        """_request returns None on an empty body; that reached .get()."""

        class Api:  # pylint: disable=unused-argument
            """Returns None for the source metadata, as a 204 would."""

            def get(self, path, params=None):
                return None

            def get_all_checked(self, path):
                return [], False

        report = []
        self.assertEqual(bf.collect_upstream_commits(Api(), [1], report), {})
        self.assertIn("unreadable", report[0][1])

    def test_a_label_object_does_not_crash_detection(self):
        self.assertTrue(
            bf.is_backport({"title": "x", "labels": [{"name": "backport"}]})
        )


class StubApi:
    """Canned API responses, so check_commits can be exercised offline."""

    def __init__(self, diffs, fail=()):
        self.diffs = diffs
        self.fail = set(fail)

    def get_all_checked(self, path):
        sha = path.split("/")[3]
        if sha in self.fail:
            raise urllib.error.HTTPError(path, 500, "boom", None, None)
        return self.diffs[sha], False


class CheckCommitsTest(unittest.TestCase):
    TEXT = [{"new_path": "f.txt", "diff": "@@ -1 +1 @@\n+a"}]
    OTHER = [{"new_path": "f.txt", "diff": "@@ -1 +1 @@\n+b"}]
    BINARY = [{"new_path": "k.wasm", "diff": "Binary files a/k and b/k differ"}]

    def _commit(self, sha, title="t"):
        return {"id": sha, "title": title}

    def test_an_opaque_commit_is_reported_unverifiable(self):
        """Regression: a seeded DIFFERS verdict made UNVERIFIABLE unreachable,
        so an opaque commit was mislabelled."""
        api = StubApi({"a" * 40: self.BINARY, "b" * 40: self.BINARY})
        got = bf.check_commits(api, [self._commit("a" * 40)], {"t": ["b" * 40]})
        self.assertEqual(got[0].verdict, bf.UNVERIFIABLE)

    def test_one_unreadable_diff_does_not_abort_the_run(self):
        api = StubApi(
            {"a" * 40: self.TEXT, "b" * 40: self.TEXT, "d" * 40: self.TEXT},
            fail=["a" * 40],
        )
        got = bf.check_commits(
            api,
            [self._commit("a" * 40), self._commit("d" * 40, "u")],
            {"t": ["b" * 40], "u": ["d" * 40]},
        )
        self.assertEqual(got[0].verdict, bf.UNVERIFIABLE)
        self.assertEqual(len(got), 2)

    def test_unmatched_when_no_candidate_shares_the_subject(self):
        api = StubApi({"a" * 40: self.TEXT})
        got = bf.check_commits(api, [self._commit("a" * 40)], {})
        self.assertEqual(got[0].verdict, bf.UNMATCHED)


if __name__ == "__main__":
    unittest.main(verbosity=2)
