# Pre-Review Guidelines

This document is meant to be read by an agent.
The agent is given a merge request URL such as
https://gitlab.com/tezos/tezos/-/merge_requests/22146
and outputs a comment to be posted in the merge request.

A pre-review is a review of a merge request focusing on presentation.
The goal is to make sure a merge request is ready for an actual review by a human
or by another agent. More precisely, it aims to reduce the time needed by a human
to perform a review. This means that an MR should be presented in such a way
that any question that a reviewer may have ideally has a clear answer
without the reviewer having to ask the author. It also means that if some
specific actions are needed by the reviewer (typically running tests),
these actions are easy to perform, for instance by copy-pasting command lines
instead of having to figure out those command lines themselves.
The end goal is to reduce back and forth between the author and the reviewer,
and to make sure the reviewer does not give up on making a thorough review,
or a review at all.

This document contains a list of checks to perform, each check corresponding to a subsection.
The output should not mention anything about passing checks.
If all checks pass, the output should be "Looks good to me.".
If some checks do not pass, the output should be a bullet point list
with one issue per bullet. There may be multiple bullets for a specific category of check.
Each bullet should be concise. The agent can expect the reader to be familiar
with the pre-review guidelines (this document), so the agent does not have to explain
why the check were made. However the agent can make quick suggestions when it makes sense.
See examples of bullets at the end.

The output should be copy-pastable into a GitLab comment.
It should thus use GitLab markdown syntax.
Do not convert this syntax into ANSI escape codes, as it would prevent
from copying it from the terminal.

To make sure the markdown syntax itself can be copied (and is not consumed by
the terminal's markdown renderer, which hides backticks, `#` headers, `*`
emphasis, etc. and shows only their styled rendering), the agent MUST wrap its
*entire* output in a single fenced code block. Use a four-backtick fence so that
inline code (single backticks) and any triple-backtick blocks inside the comment
do not close the fence prematurely. For example:

````
- The MR description mentions an ADR, can you add a link?
- Please run `make -C ci; git diff` and check the diff is empty.
````

This way the raw markdown shown in the terminal is exactly what should be pasted
into GitLab.

In this document, some checks are identified as (description only).
These checks should be doable without reading comments and the diff.
Their purpose is to make sure that the MR description gives a good overview
without having to go dig further.
Checks that are not marked as (description only) may need to look at the diff
and/or at the commit history, although the agent could decide that the information
in the MR description is enough to make the check pass or fail.

## Check: MR description contents (description only)

MR descriptions must answer the following questions:
- *what* the MR does (short, factual summary)
- *why* the MR is being done (the motivation / purpose)
- *how* the MR is done (technical details)
- *how to test* the MR (to help convince the reviewer that everything is working)

The default template for MR descriptions contains four sections:
"what", "why", "how" and "manually testing the MR", which directly correspond
to those four questions.
Whether this template is used or not, those four questions must have a clear answer;
if an answer is omitted, it must be obvious (e.g. if "what" is "fixes a bug", "why"
is obvious: we don't want bugs).

## Check: overall consistency (description only)

Check that the answer to "why" and "how" is consistent with "what".
It should be clear that the "what" solves the problem identified by the "why".
And it should be clear that the "how" indeed gives details about the "what".

## Check: that the motivation is convincing (description only)

If an MR fixes a bug, the MR description should show an example of an occurrence of the bug.
For instance, it could contain a link to a failing CI job, logs showing the error,
or a graph or table displaying performance issues.

If an MR adds a new feature, the MR description should explain who will use this feature
and why it will help them.

If an MR refactors some code, the MR description should explain why the refactoring is needed.
For instance, it could be needed in the very same MR by another commit.
Or it could prepare another MR, in which case one should be able to have a rough idea
of what this other MR will do and why.

All parts of the "what" must have a corresponding "why".
In other words, if an MR description announces that an MR is doing multiple things
(such as a refactor followed by a couple of bug fixes), each of these things
must be justified.

One particular way to answer the question of "why" is to give a link to
an ADR (Architectural Decision Record) or a GitLab issue.
ADRs in particular are supposed to have already been validated by the team.
If an MR implements what has been decided in an ADR, the answer to the "why" is already clear.

## Check: obvious alternative approaches are discussed

One key purpose of the "how" section is to make it clear that the approach chosen
by the merge request to implement the "what" is the right way to implement it.
If there are other relatively obvious approaches to implement the "what",
that are not obviously worse, it should be explained why they were not chosen instead.

## Check: compromises that were made are justified

Sometimes a merge request has to make compromises in its implementation.
By definition, a compromise is not ideal.
If something looks like a compromise, the MR description should explain
why the compromise is acceptable.

For instance, maybe an implementation is known to be slow, but it's ok because the code
is not executed very often. Or maybe the code is not very clean, but it's ok because
the next merge request in the stack is already ready and will clean things up.
Or maybe tests were not written out of lack of time, but it's ok because no one is
using the feature yet. Or maybe a command-line argument is a bit confusing to use,
but it's ok because it is not documented for user and is only meant to be used
by developer scripts.

## Check: side-effects, in particular breaking changes, are announced and mitigated

Sometimes a merge request has side-effects, i.e. introduces behaviors that are
not necessarily needed, but that are necessary to achieve the actual goal
(or that simply make this goal achievable in a more pragmatic way).
A particular case of side-effects are breaking changes.

Side-effects should be announced in MR descriptions.
MR descriptions should justify why it is hard to avoid those side-effects
or why their impact is low.
They should discuss what has been done or will be done to mitigate impactful side-effects,
if only by announcing them in user-facing changelogs.

## Check: the tests suggested by the MR description are convincing

An MR description must suggest tests that a reviewer could run to convince themselves
that the code still works. Check that the tests that are suggested have a reasonable
chance of being convincing, without necessarily looking at the details of the tests;
it is the reviewer's job to do that.

Note that in the case of MRs that aim to improve performance,
an additional category of tests is expected in particular: benchmarks.

## Check: test results are easy to reach from the MR description (description only)

The reviewer should ideally not have to actually run the tests themselves.

- If a test is performed by the merge request pipeline (`before_merging` or `merge_train`
  pipelines), they will run before merging anyway, so the reviewer does not need
  to check them, and the MR description does not need to mention then.
  This includes most Tezt tests, as well as sanity tests such as running
  `make -C ci; git diff` or `make -C manifest; git diff` and checking that
  the diff is empty.

- If a test needs a different pipeline to run
  (e.g. a MR that modifies a scheduled pipeline needs to be tested by running
  this scheduled pipeline), a link to such a (successful) pipeline
  should be included in the MR description.
  This pipeline should have been run on a commit that is not significantly
  different from the latest version.

- If a test was performed by the author of the MR on their machine,
  they should convince the reviewer that they ran the tests themselves
  and got a positive result.
  One way to do that is to include the test results in the MR description.
  For instance, this can be written as "on my machine, here is the result: ..."
  or "you should get something like: ..." or "you should get an empty diff"
  (since in that case the expected result is empty, the author would not have
  copy-pasted the result).

## Check: the MR description contains clear instructions to reproduce the tests (description only)

If the reviewer does not trust that the test results included by the author are correct,
or if they think they are not up-to-date, they should be able to run the tests themselves.
MR descriptions should make it easy for such reviewers by including clear instructions.
Questions such as how to install prerequisites (e.g. system packages)
and how to get the relevant accesses (e.g. cloud credentials)
should have clear answer.

## Check: commits are well split

Commits should ideally be split as much as possible so that each of them can be reviewed
independently, one by one. For instance, if an MR has to refactor part of the code
before implementing a feature, there should probably be a refactoring commit first,
unless the refactor really has to be made as the same time as the new feature.
This is true even for small refactorings like renaming variables: it is much easier
to follow if there is a commit that renames the variable first, so that one can forget
about the renaming while reviewing the other commits.

That being said, it is sometimes necessary for commits to be large and it's ok.
For instance, a commit where one mechanically applies a single transformation
to many places a the same time makes sense. Or, it can be very hard to split a commit
while still having the code compile.

## Example output items

Here are some suggestions to improve the MR description for reviewers.

- The MR description lacks context about why this MR was made
  (what triggered you to make it, what problem it solves).

- The MR description states that it fixes a small bug in the Makefile,
  but then it also says that it was implemented using docker-compose.
  I'm not sure I see the connection.

- The MR description seems to imply that the reason for refactoring the tests
  is to make it easier for bakers to export their keys,
  but bakers do not use tests to export keys.

- The MR description states that it is only a refactoring,
  but it doesn't explain why this refactoring is needed.
  Is there another MR that is planned and that will use this refactoring?

- The MR description states that it adds two features: a CI job and a client command.
  It explains why the CI job is needed but not the client command.

- The MR description mentions an ADR, can you add a link?

- The MR description states that it adds tests written in Python.
  Can you explain why you are not using one of the test frameworks we are already using,
  such as Tezt?

- The MR description states that you chose to implement the feature in Rust instead of OCaml,
  but it doesn't say why you think this is a better choice.

- The MR description mentions that the bug fix slows down key generation, but it doesn't
  say by how much, and why it is an acceptable compromise.

- The MR description states that the 'run' command was renamed to 'execute'.
  This sounds like a breaking change. Can we avoid making this breaking change?
  If not, do you think it will impact many users? Do you have a plan to warn those users?

- The MR description mentions that you ran some tests locally.
  How can the reviewer reproduce them?
  Can you include the results in the MR description?

- The MR description mentions that it modifies the `schedule_extended_test` pipeline.
  Did you ran a test pipeline? Can you add a link to this pipeline?

- The MR description states that it aims to improve performance, yet no benchmark results
  are provided.

- The MR description suggests to run the server via Kubernetes.
  Can you add an explicit sequence of commands to run?
  It also looks like specific access rights may be needed to run those commands.
  Who can provide those permissions?

- There is only one commit. It is very large and does several things.
  The MR description states that it is doing a refactoring in order to then fix a couple
  of bugs. Maybe split the commit history to have one for the refactoring,
  and one per bug fix?
