The Octez Baker
===============

Baker overview
--------------

The Octez baker is an executable responsible for the creation of blocks and
consensus operations on the tezos blockchain in respect for the :doc:`tenderbake
consensus algorithm<../active/consensus>`.

The baker is connected to a node either local or remotely and uses RPCs to
recover information about current head and mempool or inject blocks or consensus
operations through the network.

The baker is run with a set of delegates address for which it should participate
in the consensus regarding their baking and attesting rights.

The baker monitor the chain blocks. When a new block is validated by the
connected node, the baker start working on this new proposal.

For every delegates handled by the baker that have attesting rights for the
proposal, the baker prepare preattestation and attestation operations called consensus
operations.

These operations are created and signed. Signature of operation could be done
via the `octez-signer`, via hardware signer or local wallet. Once the
preattestations are ready they can be injected in the network through the node.

In parallel of consensus operation preparation the baker starts monitoring the
prequorum. Once the prequorum voting power threshold is reached it means that
the network prequorum is reached and the quorum phase can start.

Attestation can be injected if they are ready and signed. And the baker starts
monitoring the quorum. When the quorum is reached the network is able to move forward to the next level (next block).

If the baker handle a delegate that have baking rights for this next block, it starts preparing it. To prepare a block the baker retrieves the non consensus operations from the mempool and pack them with the consensus operations that were needed to reach the quorum. Then it forge a block header and sign it. Once the signature is done the block can be injected in the network through the node.

In depth
--------

Baker scheduler
^^^^^^^^^^^^^^^

.. figure:: images/baker_scheduler.svg
   :alt: baker scheduler

Baker forge worker
^^^^^^^^^^^^^^^^^^

.. figure:: images/baker_forge_worker.svg
   :alt: baker forge worker
