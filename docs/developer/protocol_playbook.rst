Protocol Playbook
=================

This document explains in detail the process followed by the Core L1 team for proposing a Protocol Proposal, that is a proposal for amending the Tezos :doc:`economic protocol <../active/index>`.

Protocol Proposals are submitted by Core L1 developers every 3-4 months to the
on-chain governance committee – the bakers – who decide
whether one of these Proposals will be activated on
the mainnet and become the effective Protocol.

Activation of a Protocol Proposal involves a self-amendment of the mainnet
Protocol through hot swapping. This requires baker infrastructure to be ready
for a specific period – the Protocol programmatically decides the activation
block once voted.

The life cycle of a successful Protocol Proposal unfolds as follows:

1. Developing a Protocol Proposal
2. Releasing the Protocol Proposal
3. Validation through on-chain governance
4. Activation on the mainnet

Developing a Protocol Proposal
------------------------------

Proposed protocol code and public documentation
~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~

The Protocol Proposal code consists of feature implementations that can be
either ready to be activated or under a feature flag. The features that are
ready for activation will be considered as part of the Protocol Proposal. It’s
important to note that the code under feature flags will also
be included in the Protocol Proposal code, even if it is unreachable under mainnet.

A feature is **complete** once fully implemented, documented, and validated. A
feature is validated when the feature team has enough confidence in this
implementation thanks to a validation process, usually designed with safety and
security analysis, feature tests, and regression tests (and potentially external
audits).

The Protocol Proposal must not introduce unbearable and unpredicted performance
regressions during its activation or lifetime: it has to be *validated against*
*global and performance tests*.

A Protocol Proposal is **feature-complete** when all its features are complete,
and its whole code is validated by global performance testing.

A feature-complete Protocol Proposal is stabilized through additional tests,
performance and manual testing, QA testing, tool provider testing, and
documentation improvements.

The Protocol Proposal is then in its **stabilization period**.

A feedback loop can occur during Protocol development. In case it occurs
during the stabilization period:

- The stabilization is extended accordingly

- Decided changes triggered from the feedback loop will be added to the Protocol
  Proposal code either directly or in a variant which will be proposed at the
  same time

- The new version(s) will also be stabilized

During stabilization, the feature-complete Protocol Proposal lives in
proto-beta, and changes can only be triggered by a bug fix, a QA or
performance improvement, or a decided change from a feedback loop.

Once stabilized, a feature-complete Protocol Proposal is **ready for
release.**

The code lives within the following directories under ``src/``:

- Before being feature-complete, the Protocol Proposal code is in
  ``proto-alpha``.
- A feature-complete Protocol Proposal code is in ``proto-beta``.
- A ready-for-release Protocol Proposal code is in ``proto-<proposal name>``.

Protocol Proposal hash and testnet
~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~

- Before being feature-complete, the Protocol Proposal code (protocol Alpha) can be tested on
  ``weeklynet``.
- A feature-complete Protocol Proposal stabilization requires a dedicated
  testnet: ``betanet`` is used for testing campaigns happening during
  stabilization. This testnet is shut down when the Proposal testnet starts.
- A ready-for-release Protocol Proposal testnet is ``<proposal name>net`` and
  its start is announced within the Protocol Proposal release.

A testnet needs an octez suite and a testnet configuration for running. An
octez suite needs a Protocol to activate hence a hash of the code of this
Protocol.

Consequently:

- A first hash of ``proto-beta`` is done before entering into the stabilization

- At each upgrade of ``proto-beta``, it has to be rehashed so that ``betanet``
  enables testing on the accurate Proposal

- For each version of ``proto-beta``, a snapshot of ``octez``, compatible with
  ``proto-beta``, is chosen and released as ``octez-beta``

The stabilization period continues until the feature-complete Protocol
Proposal code is ready for release.
**Once the stabilization period is over**, a final snapshot is
produced from the latest version of ``proto-beta``. It is rehashed and
renamed. Release material (including blogposts and other communication
artifacts) should be made ready using the final protocol hash and
name.

The associated testnet should be ready to be deployed.
In the merge request introducing ``proto-<proposal name>``,
**``proto-beta`` is deleted from the repository**. In order to avoid a
period of time where no testnet is easily reachable to test the new
proposed protocol, this change should be made (as in ‘merged into the
master branch of tezos/tezos repository’) only once the communication
and testnets are ready.
**Release and** **Injection of this protocol amendment proposal should
follow minutes/hours after.**

Features-completeness
~~~~~~~~~~~~~~~~~~~~~~

During this phase:

-  assessing the set of features from ``proto-alpha`` that are complete (with
   feature flag activated) to be part of a Protocol Proposal

- producing all the artifacts required for entering the stabilization
  period:

  1. a feature-complete Protocol Proposal in a dedicated directory called
     ``proto-beta`` (using proto-betaN in case we need to stabilise several
     versions of proto-alpha with a different set of activated features) from
     proto-alpha
  2. Its initial hash and the initial ``octez-beta`` suite
  3. Testnet configuration for ``betanet``

Artifacts 1. and 2. are produced using the `proto-manager
script <https://docs.google.com/document/d/1Z1W2PF5NyZc3iJly2rF8P9fPMtmB2KyxV20dF50azn0/edit#heading=h.patmdp2414mw>`__
by the Core L1 Unit. In case of breaking changes in the protocol, the
script should be updated by its maintainers. If necessary, manual
commits may be introduced in the Merge Request introducing the
stabilized protocol. In any case, such changes should be taken into
account and the script should be updated by its maintainers
afterwards.
Artifact 3 should be produced by the Core L1 System Team.

Two weeks before the feature-complete expected date, open a milestone as follows
and open a dedicated channel <x>-protocol with the feature-team tech leads and
their EMs, the release manager and infrastructure team EM, the Protocol
shepherd, the Head of Core Engineering and the testnets manager (Chris). Make
sure the ``proto_manager`` script is usable with the current state of
``proto_alpha``.

Milestone template: 

.. code-block:: markdown

    # Title: <X> Protocol Proposal is feature-complete

    -  [ ] Protocol contents completeness (ETA: <Ts>-2d) @Tech lead of features of Core L1
       - [ ] Feature <Y> @Tech lead of <Y>-team
       - [ ] Task1
       - [ ] …
       - [ ] …
    -  [ ] Changelog is ready (ETA:<Ts>- 1d) @Team lead of Core L1 Business Logic
    -  [ ] Betanet configuration (ETA:<Ts> - 1d) @Core L1 Team Leads
    -  [ ] Global performance testing (ETA: <Ts>) @Core L1 Activation testing contact point
       - [ ] Migration-performance tests
       - [ ] Gas-benchmarking and updates
    -  [ ] proto-beta snapshot (ETA: <Ts>) @Team lead of Core L1 Business Logic
    -  [ ] octez-beta (ETA: <Ts>) @Team lead of Core L1 System

Where:

- **<Tr>** is the expected date of the Protocol Proposal release
- **Ds** the duration of the stabilization
- **<Ts>** = Tr - Ds
- **@Someone** is the person directly responsible for the task

While the productions of both the ``proto-beta`` snapshot and ``octez-beta``
are under the responsibility of the Core L1 Unit, Release Management must be
involved in their review and actual releases.


Stabilization
~~~~~~~~~~~~~

During this phase:

-  Stabilizing the feature-complete Protocol Proposal on ``proto-beta``
-  Potentially adding decided changes triggered by feedback loops
-  Producing artifacts for the Protocol Proposal release:

   -  Final hash
   -  Compatible ``octez`` suite
   -  Testnet configuration for ``proto-<proposal name>``
   -  Technical description of the Protocol Proposal features

For more details on the stabilisation process, refer to this `design
document <https://docs.google.com/document/d/1-FeGPg8RjA3-dK3ZELntB3nIneP9H_EsMg7JrHFSoIg/edit#heading=h.hlbzjvjqfinf>`__.

Milestone template:

.. code-block:: markdown

      # Title: <X> Protocol Proposal is release-ready

      - [ ] Initial version <Ts + 2d>
      - [ ] …
         - [ ] update
      - [ ] Final version <X>net
      - [ ] Global performance and testing <Tr - 4d>
         - [ ] Feature <Y> @Tech lead of <Y>-team
         - [ ] Scheduled session
         - [ ] Potential backport
         - [ ] …
         - [ ] …


The remaining is needed for the validation process of features but does not need
to be merged before release. They are thus scheduled for <Tr - 4d>

.. code-block:: markdown

      - [ ] <X> Protocol Proposal gitlab.io doc releasable <Tr - 4d>
         - [ ] Check that new features described in the Alpha (+ shell) doc +
         - [ ] changelogs are up-to-date
         - [ ] RPC API spec is ready
      - [ ] Feature <Y> Tech lead of <Y>-team
      - QA testing finalized  <Tr - 2d>
         - potential delay due to reported issues to list here @Tech Lead of Protocol features

      - Core dev artifacts for the <X> Protocol Proposal Publication
         - [ ] Technical Descriptions of <X> features ready by <Ts + 2d>
            - [ ] Feature <Y> Tech lead of <Y>-team
            - [ ] Other small changes and consistency @Team lead of Core L1 Business Logic
         - [ ] Final protocol <X> hash provided by <Tr - 2d>, @Team lead of Core L1 Business Logic
         - [ ] Octez rc for <X> Proposal by <Tr>, @Team lead of Core L1 System
         - [ ] <X>net configuration <Tr - 2d>, @Core L1 Team Leads


As with ``proto-beta`` and ``octez-beta``, producing the final protocol
snapshot and its associated release candidate are under the
responsibility of the Core L1 Unit. Obviously, Release Management must
be involved in their review and actual releases.

Releasing a Protocol Proposal
-----------------------------

A Protocol Proposal consists of:

1. A hash of the proposed protocol code.
2. The proposed protocol public documentation.
3. An Octez suite release candidate that allows nodes, bakers, and
   accusers to support this Proposal.
4. A testnet.

Releasing a Protocol Proposal involves publishing these 4 elements in a blog
post.
Make sure of the technical consistency of the blogpost content and social
media package.

Every 5 cycles since the last Protocol activation, a Proposal period
starts on-chain. It is recommended to release a Protocol Proposal in the first
half of such a period to allow enough time for bakers to vote for it.

Typical plan: Blogpost and Agora post to announce <X> Protocol Proposal release:
Technical Writer

-  The first draft is completed by <Tr - 7d>.
   The draft is shared in relevant Slack comms channels
-  Reviews and feedback by relevant stakeholders are received by <Tr -
   6d>
-  The final version of the blogpost, including any changes from the
   audit, is finalized by <Tr>
-  Social Media package and distribution plan drafted by Comms team by
   <Tr + 1d>

For more details on the release phase, see the :doc:`./protocol_release_checklist`.

On-chain governance voting
--------------------------

Protocol Proposal proposition
~~~~~~~~~~~~~~~~~~~~~~~~~~~~~


Once released, a Protocol Proposal is injected by a baker and submitted to the
on-chain governance committee. This must happen during a Proposal period,
ideally in its first half.

The on-chain governance of Tezos L1 consists of 5 consecutive periods
of 5 cycles (~ 2 weeks):

-  Proposal period:

   -  From potentially multiple proposals, which is the only one to remain
   -  Or, it fails and we go back to a Proposal period
   -  Quorum: 5% of the stake

-  Exploration period:

   -  Are the bakers happy with the one Protocol Proposal that wins the Proposal
      period
   -  Or, it fails and we go back to a Proposal period
   -  Quorum: For a proposal to be approved, the participation (yea, nay and
      pass votes) should be higher than the expected quorum (currently around
      50%) **and** 80% of the casted votes (either yea or nay) should be yea
      votes

-  Cooldown (also called testing on some block explorers) period:

   -  Supposedly readiness of the ecosystems, bakers’ discussions
   -  no vote

-  Promotion period:

   -  After whatever happens during the cooldown period, are bakers
      still happy with the Protocol Proposal under vote
   -  Or, it fails and we go back to a Proposal period
   -  Quorum: For a proposal to be approved, the participation (yea, nay and
      pass votes) should be higher than the expected quorum (currently around
      50%) **and** 80% of the casted votes (either yea or nay) should be yea
      votes

-  Adoption period:

   -  The Protocol Proposal will be activated in 5 cycles, the ecosystem is
      getting ready

Activation
----------

The activation of the Protocol Proposal happens at the end of the Adoption
period:

-  The activation block: The last block of the last cycle of an Adoption period,
   where the current Protocol learned about the Protocol into which the next
   block should be validated.
-  Once the block is applied, octez-shell initializes the new protocol and
   applies the stitching. The first block of the cycle after the Adoption period
   belongs to the new Protocol. It does not contain attestations for the
   previous block.

This hot-swap happens at the same time on the network and requires a coordinated
distributed deployment on every baker infrastructure (node, baker,
accusor) – as we must have ⅔ + 1 of each block’s consensus committee up to date,
to have a smooth activation we target the whole stake, and tolerate at least 85%
of the stake – and nodes on the network need also to deploy octez binaries that
"understand" the new Protocol.

Baker engagement should make sure that 3 first block proposers for the
activation, the first new protocol block, and <P> second blocks are informed and
have upgraded their infrastructure following the operation procedure for bakers.

The operational procedure for bakers during a protocol activation is important
to recall for each Protocol activation migrating from Protocol <O> to Protocol
<P> and requiring octez <v>:

All the preparation before activation, even before release should have ensured
that the activation is smooth. Hence pre-activation readiness data, monitoring,
war room, snapshot to restore <O> states, and – most importantly — readiness to
celebrate the success of the activation in the activation room aka *Champagne*
🍾 – should be ready. This should be documented.


After Activation
~~~~~~~~~~~~~~~~

A few hours after activation, when it is certain that everything has
happened successfully, a blog post goes out to Agora and then company
blogs (the same order as “At The Time Of Release", above”) and then a
news release is sent out by the TF’s PR people.

On the main `tezos/tezos <https://gitlab.com/tezos/tezos>`__ repository, on the
master branch, the ``proto_alpha`` directory is reset to the newly activated
protocol and its associated daemons, with the exception of vanity nonce and
migration that should be reverted.

Soon after the activation (preferably on the same or next day), the MR updating the documentation to reflect the new active protocol (see above) has to be merged. Also, part
of the code related to the old protocol can now be dropped, see
:doc:`../developer/howto-freeze-protocols`.

One month after the activation of protocol N, we deactivate the N-1 test
network. (For example, the Babylon net was deactivated one month after
Carthage went live on the main network.) This deactivation has been already
announced one month before activation (see above).

Community proposals
-------------------

This document serves as a Core Developers' playbook. In this context, Community
proposals refer to Protocol Proposals submitted by other members of the Tezos
community. Here, we focus on how Core Developers may participate in their
testing, review, and, if necessary, overall adoption.

While the development process is led by the community members proposing it, Core
Developers may offer support when needed. Additionally, Core Developers are
committed to maintaining the safety and security of the protocol. To ensure
this:

- Once a community proposal passes the `Proposal Period <../alpha/voting>`_,
  Core Developers will prepare and produce an Octez release candidate for
  testing. They also aim to include the proposal in the ``tezos/tezos``
  repository, provided its license allows. Core Developers may modify parts of
  the proposal to meet code quality standards and to ensure protocol safety and
  security. This may involve a protocol rehash and a UAPO in the release
  candidate.

- From there, Core Developers will review and test the proposal, providing
  technical feedback to the community before the Promotion Period.

Since community proposals can be submitted at any time and may vary in
complexity, Core Developers will strive to support them as much as possible.
However, a full review before the Promotion Period cannot always be guaranteed,
and community proposals may not fully adhere to the Core Developers' safety
standards.

Issues and mitigations
----------------------

Decision Tree in case of issues
~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~

The following decision tree applies in case an issue has been found in an active
protocol or a protocol proposal already submitted to on-chain governance, during
any of the voting periods.

This decision tree is extended to the Tezos Layer 2 by a **Solidarity Principle**.
This Solidarity Principle ensures that Layer 1 of the Tezos protocol extends its
responsibility to enshrined Layer 2 components such as Etherlink. In practice,
this means that if an issue arises in these components that can be resolved or
mitigated by actions at the Layer 1 level, the core protocol will intervene as
if the issue were within Layer 1 itself. This principle aims to strengthen trust
in Layer 2 and other enshrined components by guaranteeing not only their
security through Layer 1 but also the commitment of Layer 1 to support and
safeguard their operation when necessary.

.. image:: images/protocol_playbook_decision_tree.svg
   :alt: Decision Tree in case of issues
   :align: center


.. attention::
  To enable a user activated action, more than 2/3rd of the stake has to
  trigger it. Thus Baker engagement must ensure a large majority of the
  stake has been upgraded.


User-Activated Actions
~~~~~~~~~~~~~~~~~~~~~~~



UAPO: *User-Activated Protocol Override*
^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^


The process to amend a Protocol Proposal under the governance voting
process.

From
https://tezos-dev.slack.com/archives/C074E07JP8B/p1716385323446559

In the following, we denoted <P> the Protocol Proposal that needs to
be UAPOed.

1. The patched ``<P>`` Protocol Proposal should be done and validated

2. If it does not create an attack vector, a public MR that is targeting
   alpha and has no relation to <P> nor mentions any issue should be
   ready to be merged ASAP
3. A snapshot and a hash for the patched <P> Protocol are
   prepared with the release manager
4. Migration tests, monitoring, etc should be ready
5. The comm must be ready
6. Then a public merge of the patched <P> Protocol on ``master`` of
   ``tezos/tezos`` (this will be public and demand comms to be ready), this MR
   should include the necessary code for the UAPO in ``octez`` shell (which
   would have already been produced to test the migration anyway)
7. Form then a (quick) release of ``octez`` with the UAPO and everything
   can go back to the usual business

.. note::

  - ``<P>``\ net must be upgraded and the tool providers might
    need some time to update their tools.
  - Baker engagement must ensure a large majority of the stake has been
    upgraded.
  - In terms of communication, we favor transparency.

UAU: *User-Activated Upgrade*
^^^^^^^^^^^^^^^^^^^^^^^^^^^^^

Process to amend the active protocol, to be avoided as much as
possible (particularly on Mainnet), and only occur in an extreme
emergency.

The patched ``<P>`` Protocol Proposal should be done and validated.

1. A beta-like protocol is prepared using the same tools used
   to produce a stabilized protocol.
2. This protocol is patched to include the necessary fixes
3. It is tested accordingly
4. It is snapshotted into a new ``proto-<proto name>``
   protocol
5. The shell is updated to produce the automatic upgrade at a decided
   block (preferably **the last block of a cycle**).
6. Communication must be ready
7. Then, a public merge of the patched <P> protocol on master including
   the ``octez`` shell changes
8. A (quick) release of ``octez`` with the UAU

.. note::

  - Notice that ``<P>``\ net must be upgraded and the tool providers might
    need some time to update their tools.
  - Baker engagement must ensure a large majority of the stake has been
    upgraded.
  - In terms of communication, we favor transparency.

UAAC: *User-Activated Activation Cancelation*
^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^

The process to cancel a Protocol Activation at the end of the governance
voting process.

-  Prepare a configuration with the UAAC
-  Optionally: prepare an octez release hardcoding the UAAC
