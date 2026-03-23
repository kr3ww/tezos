Protocol Alpha
==============

This page documents the changes brought by protocol Alpha with respect
to U025 (see :ref:`naming_convention`).

For changes brought by Quebec with respect to Paris, see :doc:`../protocols/021_quebec`.

The code can be found in directory :src:`src/proto_alpha` of the ``master``
branch of Octez.

Environment Version
-------------------



Smart Rollups
-------------


Data Availability Layer
-----------------------

- Attestation operations with a structurally invalid DAL bitset are now
  rejected during validation. Previously, only the bitset size and committee
  membership were checked; malformed chunk encodings (e.g. missing ``is_last``
  markers or out-of-bounds lag indices) could pass validation and be included
  in blocks.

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



Bug Fixes
---------

Minor Changes
-------------

Internal
--------
