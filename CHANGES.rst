Development Changelog
'''''''''''''''''''''

**NB:** The changelog for releases can be found at: https://octez.tezos.com/docs/CHANGES.html


This file lists the changes added to each version of octez-node,
octez-client, and the other Octez executables. The changes to the economic
protocol are documented in the ``docs/protocols/`` directory; in
particular in ``docs/protocols/alpha.rst``.

When you make a commit on master, you can add an item in one of the
following subsections (node, client, …) to document your commit or the
set of related commits. This will ensure that this change is not
forgotten in the final changelog, which can be found in ``docs/CHANGES.rst``.
By having your commits update this file you also make it easy to find the
commits which are related to your changes using ``git log -p -- CHANGES.rst``.
Relevant items are moved to ``docs/CHANGES.rst`` after each release.

Only describe changes which affect users (bug fixes and new features),
or which will affect users in the future (deprecated features),
not refactorings or tests. Changes to the documentation do not need to
be documented here either.

Breaking changes and deprecated features should be prefixed with the
appropriate tag **Breaking change** or **Deprecation**, and also added
to the breaking changes page in
``docs/introduction/breaking_changes.rst``, section "Upcoming Octez
Release".


General
-------

Node
----

Client
------

Signer
------

Baker
-----

Accuser
-------

Proxy Server
------------

Protocol Compiler And Environment
---------------------------------

Codec
-----

Docker Images
-------------

Packaging
---------

Smart Rollup node
-----------------

- **Breaking change** The rollup node now follows the finalized head of the
  attached octez-node exclusively. The ``--l1-monitor-finalized`` CLI flag
  and the matching ``l1_monitor_finalized`` configuration field are kept as
  deprecated no-ops for backward compatibility; both are accepted and
  ignored. The ``/global/monitor_finalized_blocks`` RPC route and the
  ``finalized`` block identifier (``/global/block/finalized``) are likewise
  deprecated aliases for ``/global/monitor_blocks`` and ``/global/block/head``
  respectively; the ``finalized`` boolean field on message-status payloads
  is preserved on the wire but is always ``true``. Observers will see a
  ~20s lag (one Tenderbake finality interval) versus the previous
  best-effort head-following; this removes the need for any state rollback
  on L1 reorganisations.

Smart Rollup WASM Debugger
--------------------------

Data Availability Layer (DAL)
-----------------------------

DAL node
~~~~~~~~

Miscellaneous
-------------
