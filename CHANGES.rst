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

General
-------

Node
----

- Improved RPC server resilience to resource exhaustion. The RPC server now
  automatically restarts with exponential backoff (up to 60s) when encountering
  recoverable errors such as file descriptor exhaustion (``EMFILE``/``ENFILE``).
  The ``rpc_server_restart`` event provides visibility into restart attempts.
  Connected clients (including bakers) automatically reconnect when the server
  recovers, preventing prolonged RPC downtime. (MR :gl:`!XXXXX`)

- **Breaking change** Enforced stricter validation for the JSON configuration
  file. Previously, the parser would silently ignore any content that appeared
  after the first valid JSON object. Now, any extraneous data will cause the
  function to return an error. (MR :gl:`!18745`)

Client
------

- **Breaking change** Enforced stricter validation for the JSON files
  manipulated by the client. Previously, the parser would silently ignore any
  content that appeared after the first valid JSON object. Now, any extraneous
  data will cause the function to return an error. (MR :gl:`!18745`)

Signer
------

- **Breaking change** Enforced stricter validation for the JSON files
  manipulated by the signer. Previously, the parser would silently ignore any
  content that appeared after the first valid JSON object. Now, any extraneous
  data will cause the function to return an error. (MR :gl:`!18745`)

Baker
-----

- Improved baker resilience to RPC endpoint failures. The baker now retries
  with exponential backoff (up to 60s) when the mempool monitoring stream fails,
  and automatically detects and restarts hung streams after 120s of inactivity.
  If RPC connection failures persist for more than 10 minutes, the baker exits
  cleanly, allowing process managers (systemd, supervisord) to handle automatic
  restarts. Diagnostic events (``stream_retry_scheduled``, ``stream_resumed``,
  ``stream_hung``, ``stream_retry_timeout_exceeded``) provide visibility into
  connection issues. (MR :gl:`!XXXXX`)

- **Breaking change** Enforced stricter validation for the JSON files
  manipulated by the baker. Previously, the parser would silently ignore any
  content that appeared after the first valid JSON object. Now, any extraneous
  data will cause the function to return an error. (MR :gl:`!18745`)

Agnostic Baker
--------------

- Fixed agnostic baker supervision to correctly track the current baker thread
  after protocol hot-swaps. The supervisor now continuously monitors the active
  baker instead of keeping a stale reference to the previous protocol's baker.
  This prevents silent baker failures after protocol migrations. (MR :gl:`!XXXXX`)

- **Breaking change** Enforced stricter validation for the JSON files
  manipulated by the agnostic baker. Previously, the parser would silently
  ignore any content that appeared after the first valid JSON object. Now, any
  extraneous data will cause the function to return an error. (MR :gl:`!18745`)

Accuser
-------

- **Breaking change** Enforced stricter validation for the JSON files
  manipulated by the accuser. Previously, the parser would silently
  ignore any content that appeared after the first valid JSON object. Now, any
  extraneous data will cause the function to return an error. (MR :gl:`!18745`)

Agnostic Accuser
----------------

- **Breaking change** Enforced stricter validation for the JSON files
  manipulated by the agnostic accuser. Previously, the parser would silently
  ignore any content that appeared after the first valid JSON object. Now, any
  extraneous data will cause the function to return an error. (MR :gl:`!18745`)

Proxy Server
------------

Protocol Compiler And Environment
---------------------------------

Codec
-----

Docker Images
-------------

Smart Rollup node
-----------------

- **Breaking change** Enforced stricter validation for the JSON configuration
  file. Previously, the parser would silently ignore any content that appeared
  after the first valid JSON object. Now, any extraneous data will cause the
  function to return an error. (MR :gl:`!18745`)


Smart Rollup WASM Debugger
--------------------------

Data Availability Layer (DAL)
-----------------------------

DAL node
~~~~~~~~

- **Breaking change** Enforced stricter validation for the JSON configuration
  file. Previously, the parser would silently ignore any content that appeared
  after the first valid JSON object. Now, any extraneous data will cause the
  function to return an error. (MR :gl:`!18745`)


Miscellaneous
-------------
