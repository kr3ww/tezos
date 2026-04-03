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

- The smart rollup origination manager operation can take an optional
  ``origination_level`` that will be used as the origination level of
  the newly created smart rollup. The level must be older than current
  level but less than a month (on mainnet). (MR :gl `!19140`)


Data Availability Layer
-----------------------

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


