---
allowed-tools: Bash(glab mr view:*), Bash(glab mr diff:*), Bash(glab mr note:*), Bash(glab mr list:*), Bash(glab api:*), Bash(gh issue view:*), Bash(gh search:*), Bash(gh issue list:*), Bash(gh pr comment:*), Bash(gh pr diff:*), Bash(gh pr view:*), Bash(gh pr list:*), Bash(git log:*), Bash(git blame:*), Bash(git show:*), Bash(git diff:*)
description: Code review a GitLab MR or GitHub PR. Writes a local report file and optionally posts a comment.
disable-model-invocation: false
---

Provide a code review for the given merge request or pull request.

The argument is a GitLab MR URL (gitlab.com) or GitHub PR URL (github.com).

**Detect platform from the URL**: if the URL contains `gitlab.com`, use `glab` for all VCS operations and post with `glab mr note`. If it contains `github.com`, use `gh` for all VCS operations and post with `gh pr comment`.

For GitLab MRs, extract the MR number and repo slug (e.g. `tezos/tezos`) from the URL.
For GitHub PRs, use the full URL with `gh`.

If the user said "write locally" or "write report locally", write the final review to a local file
named `review-mr-<id>.md` (or `review-pr-<id>.md` for GitHub) instead of posting a comment.
Otherwise, post as a comment on the MR/PR.

---

To do this, follow these steps precisely:

1. Use a Haiku agent to check if the MR/PR (a) is closed or merged, (b) is a draft, (c) does not
   need a code review (e.g. automated MR, trivially simple and obviously OK), or (d) already has
   a code review comment from Claude Code. If any of these are true, do not proceed.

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
   - Fetch the MR/PR description (`glab mr view <id> --repo <slug>` or `gh pr view <url>`)
   - Return BOTH a 3-5 sentence summary of the change AND the full raw diff text AND the raw
     description text
   (The diff text will be passed directly to review agents to avoid each agent re-fetching it.)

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
   the issue description, the diff text, and the list of CLAUDE.md paths (from step 2). The agent
   should read the relevant CLAUDE.md files and the relevant portion of the diff, then score the
   issue on a scale from 0-100. Give this rubric to the agent verbatim:

   a. 0: Not confident at all. This is a false positive that doesn't stand up to light scrutiny,
      or is a pre-existing issue.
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

   For issues from Agent #7 (CI-domain review patterns), treat the matched pattern like an explicit
   team rule (equivalent to a CLAUDE.md rule): if the diff clearly matches the pattern's **Check**,
   score it at least 75 even if it is a `non-blocking` nit — the catalog is the team's pre-vetted
   set of things worth raising. Only score below 75 if the pattern does not actually apply to the
   touched paths or the match is doubtful.

6. Filter out any issues with a score below 80. Collect the remaining issues. When recording each
   surviving issue, note its severity: a finding tied to a **blocking** Agent #7 pattern (or that
   directly breaks functionality / violates a CLAUDE.md rule) is a **BLOCKER**; a **non-blocking**
   pattern match or minor real issue is an **Issue** or **Question** (use **Question** when the
   right fix depends on author intent). Cite the pattern number for Agent #7 findings.

7. Use a Haiku agent to repeat the eligibility check from step 1, confirming the MR/PR is still
   open and not yet reviewed by Claude Code.

8. Write or post the final review:
   - If writing locally: write to `review-mr-<id>.md` (or `review-pr-<id>.md`)
   - If posting: use `glab mr note <id> --repo <slug> -m "..."` (GitLab) or
     `gh pr comment <url> -b "..."` (GitHub)

   Follow this format exactly. Match the team's review culture (see the
   "Code Review Guidelines" section of AGENTS.md): issues only, one issue per
   bullet, concise, no praise, no testing/CI reports. Prefix each issue with a
   severity tag — **BLOCKER** (must fix before merge), **Issue** (should fix),
   or **Question** (needs author clarification) — and order them
   BLOCKER → Issue → Question.

   **If issues were found** (example with 2 issues):

   ---
   ### Code review

   Found 2 issues:

   1. **BLOCKER** — <brief description> (Pattern 4.2 — Missing `set -euo pipefail`; see
   `ci/mr-review-patterns.md`)

   https://gitlab.com/tezos/tezos/-/blob/<full-sha>/scripts/ci/foo.sh#L1-L5

   2. **Issue** — <brief description> (bug due to <brief context>)

   https://gitlab.com/tezos/tezos/-/blob/<full-sha>/path/to/file.ml#L42-L46

   🤖 Generated with [Claude Code](https://claude.ai/code)

   <sub>If this review was useful, please thumbs up. Otherwise, thumbs down.</sub>

   ---

   **If no issues were found:**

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
