Protocol Alpha
==============

This page documents the changes brought by protocol Alpha with respect
to Quebec (see :ref:`naming_convention`).

For changes brought by Paris with respect to Oxford, see :doc:`../protocols/020_paris`.

The code can be found in directory :src:`src/proto_alpha` of the ``master``
branch of Octez.

Environment Version
-------------------



Smart Rollups
-------------


Zero Knowledge Rollups (ongoing)
--------------------------------

Data Availability Layer
-----------------------

Adaptive Issuance
-----------------


Michelson
---------

- The ``operation`` type is not duplicable anymore. This simplifies
  reasoning on tickets at the level of the Michelson interpreter and
  may allow to remove runtime checks preventing multiple applications
  of the same operation in a future amendment. (MR :gl:`!3177`)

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
