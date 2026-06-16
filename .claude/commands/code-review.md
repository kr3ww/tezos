---
allowed-tools: Bash(glab mr view:*), Bash(glab mr diff:*), Bash(glab mr note:*), Bash(glab mr list:*), Bash(glab api:*), Bash(gh issue view:*), Bash(gh search:*), Bash(gh issue list:*), Bash(gh pr comment:*), Bash(gh pr diff:*), Bash(gh pr view:*), Bash(gh pr list:*), Bash(git log:*), Bash(git blame:*), Bash(git show:*), Bash(git diff:*)
description: Code review a GitLab MR or GitHub PR. Writes a local report file and optionally posts a comment.
disable-model-invocation: false
---

Provide a code review for the given merge request or pull request.

The argument is a GitLab MR URL (gitlab.com) or GitHub PR URL (github.com).

**Detect platform from the URL**: if the URL contains `gitlab.com`, use `glab` for all VCS operations and post with `glab mr note create`. If it contains `github.com`, use `gh` for all VCS operations and post with `gh pr comment`.

For GitLab MRs, extract the MR number and repo slug (e.g. `tezos/tezos`) from the URL.
For GitHub PRs, use the full URL with `gh`.

If the user said "write locally" or "write report locally", write the final review to a local file
named `review-mr-<id>.md` (or `review-pr-<id>.md` for GitHub) instead of posting a comment.
Otherwise, post as a comment on the MR/PR.

---

To do this, follow these steps precisely:

1. Use a Haiku agent to **report these four facts** about the MR/PR (the agent must NOT decide
   eligibility or skip the MR — it only gathers and returns the facts; YOU, the orchestrator, apply
   the rule below):
   - (a) Is it closed or merged? (yes/no)
   - (b) Is it a draft / marked WIP? (yes/no)
   - (c) Is it an automated MR (e.g. a bot-authored dependency bump) OR so trivial a review adds no
     value (e.g. a one-character typo fix)? (yes/no + one-line reason)
   - (d) Does it already have a note **posted by this bot** — i.e. a comment containing the
     "🤖 Generated with Claude Code" footer? (yes/no)
   Explicitly instruct the agent: **do NOT consider human reviews, approvals, assignees, discussion
   threads, or whether a human review makes a bot review "redundant"** — none of those affect any of
   the four facts. A human-reviewed or human-approved MR with no bot footer answers (d) = no.

   Then YOU decide: proceed only if (a)=no, (b)=no, (c)=no, and (d)=no. Otherwise stop.

2. Use a Haiku agent to:
   - List the files changed in the MR/PR
   - Return the paths of any CLAUDE.md files that apply to the changed files. For each changed
     file, check **every directory from the repo root down to the file's own directory** (the
     full ancestor chain) and include any CLAUDE.md found at any level — not just the file's
     immediate directory. Example: a change to `images/ci/e2etest/foo.sh` should pick up
     `CLAUDE.md`, `images/CLAUDE.md`, `images/ci/CLAUDE.md`, and `images/ci/e2etest/CLAUDE.md`
     if they exist. Check with ls/Read, do not guess.
   - Do NOT return CLAUDE.md contents, just paths

3. Use a Haiku agent to:
   - Fetch the full diff text of the MR/PR (`glab mr diff <id> --repo <slug>` or `gh pr diff <url>`)
   - Fetch the MR/PR description AND its **target branch** and **head SHA**
     (`glab mr view <id> --repo <slug>` exposes `target_branch`/`diff_refs`; `gh pr view <url>`
     exposes `baseRefName`/`headRefOid`)
   - Return a 3-5 sentence summary, the full raw diff text, the raw description text, the target
     branch name, and the head SHA.

   **Stacked-MR warning** (pass this to all review agents): the MR's base is its **target branch**,
   which is often NOT `master` — this repo uses stacked MRs (e.g. a chain all targeting each other).
   The local working tree is whatever branch happens to be checked out and does **not** reflect the
   MR's post-merge state. Therefore: trust the diff text as the source of truth; when an agent needs
   file context beyond the diff, read it at the MR head SHA (`git show <head-sha>:path`) or via
   `glab`/`gh`, **never** by `grep`/`cat` on the local working tree, and never `git blame` against
   the local checkout to decide whether a line is new — use the diff to determine what the MR
   actually changed.

4. Launch 7 parallel Sonnet agents to independently code review the change. Pass the diff text
   from step 3 directly to each agent — **do not have agents re-fetch the diff**. Each agent
   should return a list of issues with file paths and line numbers.

   a. Agent #1 — CLAUDE.md / AGENTS.md compliance: Audit the diff against the CLAUDE.md/AGENTS.md
      files (read them). Note: these are guidance for Claude when writing code; not all rules apply
      during review. In addition to the general guidance, explicitly check these high-value Octez
      conventions that are easy to miss (flag only when the diff actually violates one):
      - **Auto-generated files**: `dune`, `.opam`, `dune-project`, `.gitlab-ci.yml` files carry the
        header "This file was automatically generated, do not edit." If the diff edits one of these
        by hand instead of changing the source (`manifest/main.ml` for dune/opam, `ci/` for CI
        YAML) and regenerating, flag it. CI YAML is regenerated with `make -C ci`.
        Do **not** burn effort trying to manually re-derive *why* generated YAML looks the way it
        does (e.g. why two pipeline files have different `changes:`/`needs:` lists from one source
        function) — that logic lives in the OCaml and is verified by `make -C ci check`, which CI
        runs. Only flag: (a) a generated file edited without a corresponding source change, or
        (b) a generated file missing the header. Assume consistency otherwise.
      - **Frozen protocols**: changes under `src/proto_NNN_*/lib_protocol/` (any numbered, non-alpha
        protocol) are forbidden — the protocol hash depends on them. `proto_alpha` is fine.
      - **User-facing changes** (new features, bug fixes, breaking changes, deprecations) should add
        a `CHANGES.rst` entry — flag if missing.
      - **Forbidden / discouraged OCaml**: `Obj.magic`, mutable globals, incomplete pattern matches;
        `List.hd`/`List.tl`/`Option.get` over pattern matching; `List.length` comparisons,
        `List.concat (List.map …)`, manual monadic folds (use `_s`/`_e`/`_es` Lwtreslib variants) —
        these mirror the CI-enforced semgrep rules.
      - **New `.ml`/`.rs` files** must carry the SPDX license header; public modules should have a
        matching `.mli`.
      - **Migration code** mixed into a feature commit (should be a separate commit).

   b. Agent #2 — Shallow bug scan: Using the diff text provided, scan for obvious bugs in the
      changed lines only. Focus on large bugs; ignore nitpicks and likely false positives. Do not
      read extra file context beyond what is in the diff.

   c. Agent #3 — Git history context: Read the git blame and recent git log of the modified files
      to identify bugs in light of historical context. Use the diff to know which files/lines to
      examine.

   d. Agent #4 — Prior MR/PR comments: Find recent commits/MRs that touched the same files and
      check for review comments that may also apply to the current change.

   e. Agent #5 — Code comments compliance: Using the diff text provided, identify any comments,
      TODOs, or FIXMEs in the **changed sections of the diff** (not the entire file) that describe
      invariants or guidance the change might violate. Only read full file contents if you find a
      comment in the diff that requires broader context to evaluate. Do NOT read all modified files
      from disk and compare to the pre-MR state.

   f. Agent #6 — MR/PR description quality: Using the description text from step 3, check the MR/PR
      description against the project's default template at
      `.gitlab/merge_request_templates/default.md` (read it). Flag at most one issue, the most
      important of:
      - **Missing description**: the description is empty, or is just the untouched template with
        only HTML comments and no real content filled in.
      - **Missing required sections**: the default template's substantive headings (`# What`,
        `# Why`, `# How`, `# Manually testing the MR`) are absent or left empty. An MR may
        legitimately use a *different* template (e.g. `debian-packages.md`, `rpm-packages.md`,
        `riscv.md`, `evm-node.md`, `tezlink.md`) — if the description clearly follows one of the
        other templates in `.gitlab/merge_request_templates/`, do not flag it.
      - **Checklist not addressed**: for a user-facing change, the changelog checklist item
        (`CHANGES.rst` / `docs/protocols/alpha.rst`) is unchecked while the diff has no
        corresponding changelog entry.
      Be lenient: a concise but genuine description that conveys what/why/how is fine even if it
      doesn't reproduce the exact headings. The goal is to catch empty or template-only
      descriptions, not to enforce rigid formatting.

   g. Agent #7 — CI-domain review patterns: Read `ci/mr-review-patterns.md` — a catalog of review
      patterns the team has actually raised on platform-engineering MRs, organized into numbered
      sections (e.g. `4.2 — Missing 'set -euo pipefail'`), each labelled **blocking** or
      **non-blocking** and grounded in real example MRs. Apply only the patterns whose scope matches
      the touched paths (the catalog tells you which are path-specific): e.g. apply the shell rules
      (§4) only when `*.sh` files are touched; the Cacio/CI-library rules (§3) only when
      `ci/lib_cacio/**` or `ci/lib_tezos_ci_jobs/**` is touched; the changeset rules (§7) only when
      job definitions change; the image rules (§8) only when Dockerfiles/`images/**` change. For
      each match, return the issue, the **pattern number** (e.g. "Pattern 4.2"), and its
      **blocking / non-blocking** label. Flag at most one finding per pattern per file. Do not
      invent rules beyond the catalog.

5. For each issue found in step 4, launch a parallel Haiku agent. Give each agent: the MR/PR URL,
   the issue description, the diff text, the head SHA, and the list of CLAUDE.md paths (from step 2).
   The agent should read the relevant CLAUDE.md files and the relevant portion of the diff, then
   score the issue on a scale from 0-100. Like the review agents, the scorer must **base its verdict
   on the diff text and files read at the head SHA** (`git show <head-sha>:path`) — it must NOT read
   unrelated files from the local working tree (the repo root may contain scratch files such as
   `mr-<id>-*.md` or `review-mr-<id>*.md` that are NOT part of the MR and must be ignored). Give this
   rubric to the agent verbatim:

   a. 0: Not confident at all. This is a false positive that doesn't stand up to light scrutiny,
      or is a **pre-existing issue on a line the MR did not introduce or modify** (verify against
      the diff: if the flagged line is not in a `+` hunk, it is pre-existing → score 0).
   b. 25: Somewhat confident. This might be a real issue, but may also be a false positive. The
      agent wasn't able to verify it's real. If stylistic, it is not explicitly called out in
      CLAUDE.md.
   c. 50: Moderately confident. The agent verified this is a real issue, but it's a nitpick or
      rare in practice. Relative to the rest of the MR/PR, it's not very important.
   d. 75: Highly confident. The agent double-checked and verified it is very likely a real issue
      that will be hit in practice. The existing approach is insufficient. The issue directly
      impacts functionality, or is explicitly mentioned in CLAUDE.md.
   e. 100: Absolutely certain. The agent double-checked and confirmed it is definitely a real
      issue, occurring frequently in practice. Evidence directly confirms this.

   For issues from Agent #7 (CI-domain review patterns), the matched pattern counts as an explicit
   team rule (like a CLAUDE.md rule), but the floor below applies **only after two gates pass**:
   (1) the matched line is **introduced or modified by this MR** (in a `+` hunk — pre-existing
   lines score 0, per rule (a)), and (2) on inspection the pattern's **Check genuinely applies**
   (not just superficially). When both gates pass, score the match at least 75 even if it is a
   `non-blocking` nit. If either gate fails — the line is pre-existing, or your own analysis
   concludes the pattern does not really apply / is a false positive — **score it normally**
   (0 or 25); the numeric floor never overrides a "doesn't actually apply" verdict.

6. Sort the scored issues into two tiers:

   **Tier 1 — Gating findings (score ≥ 80).** These are reported as the headline issues. Assign
   each a severity by this order:
   - **BLOCKER** — a confirmed functional bug (data loss, silently-swallowed failure, broken/half
     publish, wrong output), a violation of a CLAUDE.md rule, or a match to a **blocking** Agent #7
     pattern. A high-confidence functional bug is a BLOCKER **even if it matches no pattern and no
     CLAUDE.md rule** — severity follows real impact, not whether a rule names it.
   - **Issue** — a real but lower-impact problem (minor robustness, maintainability), or a
     **non-blocking** Agent #7 pattern match that scored ≥ 80.

   **Tier 2 — Questions / nits (non-gating).** A **hard floor of 50 applies to everything here** —
   a score below 50 means "could not verify it's real", so it is dropped regardless of category.
   Among findings scored **50–79**, collect (but do NOT gate on):
   - verified-real but minor problems;
   - findings whose fix **depends on author intent** (a genuine question rather than a defect); and
   - **non-blocking Agent #7 pattern matches** that passed both step-5 gates (line is new + pattern
     genuinely applies) — these are pre-vetted by the team and worth raising once.
   ("Regardless of score" in the rules above means *below the 80 gate*, never below the 50 floor.)
   Drop everything scored below 50, including pre-existing-line findings (score 0).

   Cite the pattern number for any Agent #7 finding in either tier. Keep Tier 2 short (cap ~5);
   if it would be longer, keep the highest-scored.

7. Use a Haiku agent to repeat the eligibility check from step 1, confirming the MR/PR is still
   open and not yet reviewed by Claude Code.

8. Write or post the final review:
   - If writing locally: write to `review-mr-<id>.md` (or `review-pr-<id>.md`)
   - If posting: use `glab mr note create <id> --repo <slug> -m "..." --resolvable=false` (GitLab)
     or `gh pr comment <url> -b "..."` (GitHub). (`glab mr note -m` is deprecated; use the
     `note create` subcommand. `--resolvable=false` posts a non-resolvable status note so an
     automated review doesn't block merging on projects that require all threads to be resolved.)

   Follow this format exactly. Match the team's review culture (see the
   "Code Review Guidelines" section of AGENTS.md): issues only, one issue per
   bullet, concise, no praise, no testing/CI reports. Prefix each gating issue with a
   severity tag — **BLOCKER** (must fix before merge) or **Issue** (should fix) —
   ordered BLOCKER → Issue. Tier-2 items go in a separate non-gating section as plain
   bullets (no severity prefix).

   **If gating issues were found** (Tier 1, example with 2 issues + a Tier-2 section):

   ---
   ### Code review

   Found 2 issues:

   1. **BLOCKER** — <brief description> (Pattern 4.2 — Missing `set -euo pipefail`; see
   `ci/mr-review-patterns.md`)

   https://gitlab.com/tezos/tezos/-/blob/<full-sha>/scripts/ci/foo.sh#L1-L5

   2. **Issue** — <brief description> (bug due to <brief context>)

   https://gitlab.com/tezos/tezos/-/blob/<full-sha>/path/to/file.ml#L42-L46

   <details>
   <summary>Questions / nits (non-gating)</summary>

   - <brief question or nit> (Pattern 6.2 — see `ci/mr-review-patterns.md`)
   https://gitlab.com/tezos/tezos/-/blob/<full-sha>/path/to/file.ml#L20-L24
   - <brief question or nit>
   </details>

   🤖 Generated with [Claude Code](https://claude.ai/code)

   <sub>If this review was useful, please thumbs up. Otherwise, thumbs down.</sub>

   ---

   Omit the `<details>` block entirely when Tier 2 is empty. When there are **no Tier-1
   gating issues but Tier-2 items exist**, open with "No blocking issues found." followed
   by the same `<details>` block (do not claim "No issues found" if Tier 2 is non-empty).

   **If no issues were found in either tier:**

   ---
   ### Code review

   No issues found. Checked for bugs and CLAUDE.md compliance.

   🤖 Generated with [Claude Code](https://claude.ai/code)

   ---

   When linking to code:
   - Use the full commit SHA (not HEAD or a branch name — these won't render in Markdown)
   - For GitLab: `https://gitlab.com/<namespace>/<repo>/-/blob/<sha>/<path>#L<start>-L<end>`
   - For GitHub: `https://github.com/<owner>/<repo>/blob/<sha>/<path>#L<start>-L<end>`
   - Include at least 1 line of context before and after the flagged line(s)
   - Keep output brief; avoid emojis except in the feedback line

---

Examples of false positives (for steps 4 and 5):

- Pre-existing issues not introduced by this MR/PR
- Something that looks like a bug but isn't
- Pedantic nitpicks a senior engineer wouldn't call out
- Issues a linter, typechecker, or compiler would catch (type errors, formatting, imports) — CI
  handles these separately
- General quality issues (test coverage, security, documentation) unless required in CLAUDE.md
- Issues called out in CLAUDE.md but explicitly silenced in the code (e.g. lint-ignore comment)
- Intentional functionality changes directly related to the broader change
- Real issues on lines the author did not modify
- **Unverified shell-portability claims.** Do not assert a construct "isn't POSIX" / "breaks on
  dash" without checking. Common valid POSIX that agents wrongly flag: `for f do ... done` and
  `for f; do ... done` (both fine), `"${var:-default}"`, command substitution `$(...)`. A fresh
  `sh -c '...'` not inheriting the outer `set -e` IS a real concern; `local`, `[[ ]]`, and arrays
  in a `#!/bin/sh` script ARE real concerns. When unsure, treat as a false positive.
