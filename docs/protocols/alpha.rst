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
  ``WASM_PVM_ENABLE_NEW_DURABLE_STORAGE``, enables the WASM PVM to use
  a new backend for its durable storage. (MR :gl:`!21634`)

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

- Added a ``quantum_resistance_enable`` feature flag (disabled by default).
  When enabled, Michelson rejects the cryptographic operations that are not
  quantum resistant. Contracts and their scripts are otherwise unaffected while
  the flag is disabled. Specifically, when the flag is on:

  - the ``PAIRING_CHECK`` instruction, the BLS12-381 arithmetic instructions
    (``ADD``/``MUL``/``NEG``/``INT`` on ``bls12_381_g1``/``bls12_381_g2``/
    ``bls12_381_fr``), the Sapling instructions (``SAPLING_EMPTY_STATE``,
    ``SAPLING_VERIFY_UPDATE``) and the timelock instruction ``OPEN_CHEST`` are
    rejected during typechecking. This applies to already-originated contracts
    as well, which become uncallable;
  - the associated types (``bls12_381_g1``/``g2``/``fr``, ``sapling_state``,
    ``sapling_transaction``, ``chest``, ``chest_key``) are rejected in newly
    originated contracts, while existing contracts that merely hold such a type
    (without a rejected instruction) remain callable;
  - ``CHECK_SIGNATURE`` and the ``key``/``signature`` types are retained so a
    quantum-resistant signature scheme (Mldsa44, ``tz5``) can be verified, but
    verification of signatures produced by the non-quantum-resistant algorithms
    (Ed25519 ``tz1``, Secp256k1 ``tz2``, P256 ``tz3``, BLS ``tz4``) fails at
    runtime, and non-quantum-resistant public-key/signature literals are
    rejected in newly originated contracts.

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

- Added ``quantum_resistance_enable`` (boolean, default ``false``), a feature
  flag gating the removal of non-quantum-resistant Michelson operations (see
  Breaking Changes).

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
