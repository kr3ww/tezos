The Prevalidator
================

The *prevalidator* is responsible for determining which operations to propagate
over the gossip network. It uses the economic protocol to classify each
operation in order to decide whether the operation should be propagated or not.

The baker uses the prevalidator too, via the ``monitor_operations`` RPC, for
selecting operations that can be included in the block being crafted (if any),
and for observing consensus operations/quorums (in particular for the Tenderbake
protocol).

The prevalidator maintains a set of operations with their associated
classifications. Each time the validation system switches to a new head,
operations' classification should be reconsidered, as the previous ones may
become invalid. This process is used for:

- Rejecting invalid operations.
- Reclassifying an operation that was not propagated but that may
  become valid after the arrival of a new valid block.
- Reclassifying a temporarily invalid operation.

The prevalidator aims to protect the network against DDoS attacks. Consequently,
it has to decide which operations are broadcast, and which ones are kept in its
bounded memory.

Additionally, a robust property provided by the mempool is that validated
operations are co-precheckable: any subset can be included
in the next block in any order, with confidence that they can be applied to the
current ledger without resulting in errors.

The following diagram shows the lifecycle of an operation through the
prevalidator from its arrival or injection to its advertising and
classification.

.. figure:: images/diagram_prevalidator.svg
   :alt: prevalidator diagram

   Lifecycle of an operation, including entry points, states, and processing steps

Prevalidator filtering mechanisms
~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~

The prevalidator implements several mechanisms to prevent DDoS attacks. Some of
them are protocol economic-dependent and are implemented using filtering
mechanisms that limit to some extent the risk of flooding the network. The
filtering must be done by looking at the content of an operation, which the
prevalidator cannot achieve solely. Therefore, it relies on the protocol through
the plugin to provide filtering verdicts.

An operation is first submitted through a ``prefilter``. If it passes without
being classified as an error, the prevalidator queries the protocol to compute
the result of adding the operation to the current set of validated operations.
If the operation is not classified as an error then, it is considered valid and
broadcasted to peers.

The ``prefilter`` is executed first for each operations received from the
network and every time an operation needs to be reclassified (after receiving a
new block for example). This function should be quick to execute and static:
rejection is done solely based on the content of the operation and already
accepted operations, not taking into account the state of the ledger.

The solvability of the operation is asserted by the protocol when queried to
``add_operation``. It also checks that it does not conflict with any already
validated operation in order to maintain the property of co-precheckability. In
case of conflict, the protocol could refuse the new operation or include it
while reclassifying former validated operations out of the validated set.

..
  TODO : update :doc:`../active/plugins` and update the following line
  A detailed description of the prevalidator filters is given in the dedicated
  plugin page for the corresponding economic protocol (e.g.,
  :doc:`../active/plugins` for the active protocol).

Operations classification
~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~

The Octez prevalidator classifies an operation depending on the outcome of its
validity in the prevalidator's current state:

- ``Valid``: the operation was successfully validated by the protocol. A
  validated operation is guaranteed to be applied successfully on the current
  context even though the operation has not been applied.
- ``Branch_delayed``: the operation could not be applied on the current context,
  but could be in the future.
- ``Branch_refused``: the operation could not be applied on the current context,
  but could be if a reorganisation happens.
- ``Outdated``: this operation will never be applicable in the future but was
  valid in the past.
- ``Refused``: There is no block on the current economic protocol that would
  accept this operation.

When a node switches to a new head, its prevalidator state is reset accordingly
and operations are reclassified.

Operations living in the prevalidator (already classified or not) can be
accessed via the ``pending_operations`` RPC.

Pending operations ordering and prioritization
~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~

The prevalidator takes advantage of extra information returned by the
``pre_check`` filter in order to sort operations. This results in a
finer-grained ordering where consensus and freshly injected operations are
prioritized over the others.
