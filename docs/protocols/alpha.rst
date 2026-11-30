.. TODO #2170: search shifted protocol name/number & adapt

Protocol Alpha
==============

This page documents the changes brought by protocol Alpha with respect
to Ushuaia (see :ref:`naming_convention`).

For changes brought by Ushuaia with respect to Tallinn, see :doc:`../protocols/025_ushuaia`.

The code can be found in directory :src:`src/proto_alpha` of the ``master``
branch of Octez.

Environment Version
-------------------



Smart Rollups
-------------

- The protocol can now designate a canonical rollup per chain, which
  can send signals to activate rollup-specific features without
  requiring a protocol amendment. The first supported signal,
  ``nds_host_functions``, enables the WASM PVM to use
  a new backend for its durable storage. (MR :gl:`!21634`)

- The WASM PVM used to verify refutation proofs now exposes both durable
  storages to the kernel, so it can verify proofs of ticks that use the
  new durable storage. Proofs of ticks that do not are unaffected, and
  encode exactly as before. (MR :gl:`!22796`)

Data Availability Layer
-----------------------

Enshrined Liquid Staking
------------------------

- Updated allocation agorithm of sTEZ rights at cycle end. The algorithm
  greedily allocates to bakers in increasing fee order. In case of a tie, the
  rights are distributed proportionally to their available space for the bakers
  with equal fees. (MR :gl:`!21994`)


Adaptive Issuance
-----------------


Gas improvements
----------------

Breaking Changes
----------------

RPC Changes
-----------

Operation receipts
------------------


Errors
------


Protocol parameters
-------------------

- Added ``smart_rollup_canonical_rollup_address``, identifying the
  canonical rollup for the current chain. (MR :gl:`!21634`)

- Removed ``allow_tz4_delegate_enable`` and ``aggregate_attestation`` from the
  parametric constants. Both feature flags had been ``true`` since their
  introduction (in protocols 022 and 023 respectively) and the conditional
  logic they gated was dead code. (MR :gl:`!21007`)

Bug Fixes
---------

- Included the block round in the protocol cache nonce computed by
  ``cache_nonce_from_block_header``, so that two blocks sharing the same
  payload but baked at different rounds obtain distinct nonces. (MR
  :gl:`!22462`)

- Rejected ``stake`` operations from an external staker whose amount is too
  small to mint any staking pseudotoken at the delegate's current
  tez/pseudotoken rate, with a new ``stake_amount_too_small`` error. (MR
  :gl:`!XXXXX`)

Minor Changes
-------------

Internal
--------
