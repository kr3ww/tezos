meta:
  id: node__config
  endian: be
  imports:
  - distributed_db_version__name
  - timespan__system
  - timestamp__protocol
  - user_activated__protocol_overrides
  - user_activated__upgrades
doc: ! 'Encoding id: node-config'
types:
  acl:
    seq:
    - id: acl_entries
      type: acl_entries
      repeat: eos
  acl_0:
    seq:
    - id: len_acl
      type: u4be
      valid:
        max: 1073741823
    - id: acl
      type: acl
      size: len_acl
  acl_entries:
    seq:
    - id: acl_elt_tag
      type: u1
      enum: acl_elt_tag
    - id: whitelist
      type: whitelist_1
      if: (acl_elt_tag == acl_elt_tag::whitelist)
    - id: blacklist
      type: blacklist_1
      if: (acl_elt_tag == acl_elt_tag::blacklist)
  activate:
    seq:
    - id: activate_entries
      type: activate_entries
      repeat: eos
  activate_0:
    seq:
    - id: len_activate
      type: u4be
      valid:
        max: 1073741823
    - id: activate
      type: activate
      size: len_activate
  activate_entries:
    seq:
    - id: activate_elt
      type: bytes_dyn_uint30
  active_sinks:
    seq:
    - id: active_sinks_entries
      type: active_sinks_entries
      repeat: eos
  active_sinks_0:
    seq:
    - id: len_active_sinks
      type: u4be
      valid:
        max: 1073741823
    - id: active_sinks
      type: active_sinks
      size: len_active_sinks
  active_sinks_entries:
    seq:
    - id: active_sinks_elt
      type: bytes_dyn_uint30
  blacklist:
    seq:
    - id: blacklist_entries
      type: blacklist_entries
      repeat: eos
  blacklist_0:
    seq:
    - id: len_blacklist
      type: u4be
      valid:
        max: 1073741823
    - id: blacklist
      type: blacklist
      size: len_blacklist
  blacklist_1:
    seq:
    - id: address
      type: bytes_dyn_uint30
    - id: blacklist
      type: blacklist_0
  blacklist_entries:
    seq:
    - id: blacklist_elt
      type: bytes_dyn_uint30
  block_validator:
    seq:
    - id: protocol_request_timeout
      type: timespan__system
    - id: operation_metadata_size_limit
      type: operation_metadata_size_limit
      doc: ! 'operation_metadata_size_limit: The operation metadata size limit'
  bootstrap__peers:
    seq:
    - id: bootstrap__peers_entries
      type: bootstrap__peers_entries
      repeat: eos
  bootstrap__peers_0:
    seq:
    - id: len_bootstrap__peers
      type: u4be
      valid:
        max: 1073741823
    - id: bootstrap__peers
      type: bootstrap__peers
      size: len_bootstrap__peers
  bootstrap__peers_entries:
    seq:
    - id: bootstrap__peers_elt
      type: bytes_dyn_uint30
  bootstrap_peers:
    seq:
    - id: bootstrap_peers_entries
      type: bootstrap_peers_entries
      repeat: eos
  bootstrap_peers_0:
    seq:
    - id: len_bootstrap_peers
      type: u4be
      valid:
        max: 1073741823
    - id: bootstrap_peers
      type: bootstrap_peers
      size: len_bootstrap_peers
  bootstrap_peers_entries:
    seq:
    - id: bootstrap_peers_elt
      type: bytes_dyn_uint30
  bytes_dyn_uint30:
    seq:
    - id: len_bytes_dyn_uint30
      type: u4be
      valid:
        max: 1073741823
    - id: bytes_dyn_uint30
      size: len_bytes_dyn_uint30
  chain_validator:
    seq:
    - id: chain_validator_tag
      type: u1
      enum: chain_validator_tag
    - id: synchronisation_heuristic_encoding
      type: synchronisation_heuristic_encoding
      if: (chain_validator_tag == chain_validator_tag::synchronisation_heuristic_encoding)
    - id: legacy_bootstrap_threshold_encoding
      type: u1
      if: (chain_validator_tag == chain_validator_tag::legacy_bootstrap_threshold_encoding)
      doc: ! >-
        [DEPRECATED] Set the number of peers with whom a chain synchronisation must
        be completed to bootstrap the node.
  cors__headers:
    seq:
    - id: cors__headers_entries
      type: cors__headers_entries
      repeat: eos
  cors__headers_0:
    seq:
    - id: len_cors__headers
      type: u4be
      valid:
        max: 1073741823
    - id: cors__headers
      type: cors__headers
      size: len_cors__headers
  cors__headers_entries:
    seq:
    - id: cors__headers_elt
      type: bytes_dyn_uint30
  cors__origin:
    seq:
    - id: cors__origin_entries
      type: cors__origin_entries
      repeat: eos
  cors__origin_0:
    seq:
    - id: len_cors__origin
      type: u4be
      valid:
        max: 1073741823
    - id: cors__origin
      type: cors__origin
      size: len_cors__origin
  cors__origin_entries:
    seq:
    - id: cors__origin_elt
      type: bytes_dyn_uint30
  custom:
    seq:
    - id: genesis
      type: genesis
    - id: genesis_parameters_tag
      type: u1
      enum: bool
    - id: genesis_parameters
      type: genesis_parameters
      if: (genesis_parameters_tag == bool::true)
    - id: chain_name
      type: distributed_db_version__name
    - id: old_chain_name_tag
      type: u1
      enum: bool
    - id: old_chain_name
      type: distributed_db_version__name
      if: (old_chain_name_tag == bool::true)
    - id: incompatible_chain_name_tag
      type: u1
      enum: bool
    - id: incompatible_chain_name
      type: distributed_db_version__name
      if: (incompatible_chain_name_tag == bool::true)
    - id: sandboxed_chain_name
      type: distributed_db_version__name
    - id: user_activated_upgrades
      type: user_activated__upgrades
    - id: user_activated_protocol_overrides
      type: user_activated__protocol_overrides
    - id: default_bootstrap_peers
      type: default_bootstrap_peers_0
      doc: List of hosts to use if p2p.bootstrap_peers is unspecified.
    - id: dal_config
      type: dal_config
      doc: USE FOR TESTING PURPOSE ONLY. Configuration for the data-availibility layer
  dal_config:
    seq:
    - id: activated
      type: u1
      enum: bool
    - id: bootstrap_peers
      type: bootstrap_peers_0
  default_bootstrap_peers:
    seq:
    - id: default_bootstrap_peers_entries
      type: default_bootstrap_peers_entries
      repeat: eos
  default_bootstrap_peers_0:
    seq:
    - id: len_default_bootstrap_peers
      type: u4be
      valid:
        max: 1073741823
    - id: default_bootstrap_peers
      type: default_bootstrap_peers
      size: len_default_bootstrap_peers
  default_bootstrap_peers_entries:
    seq:
    - id: default_bootstrap_peers_elt
      type: bytes_dyn_uint30
  discovery__addr:
    seq:
    - id: discovery__addr_tag
      type: u1
      enum: discovery__addr_tag
    - id: some
      type: bytes_dyn_uint30
      if: (discovery__addr_tag == discovery__addr_tag::some)
  external__listen__addrs:
    seq:
    - id: external__listen__addrs_entries
      type: external__listen__addrs_entries
      repeat: eos
  external__listen__addrs_0:
    seq:
    - id: len_external__listen__addrs
      type: u4be
      valid:
        max: 1073741823
    - id: external__listen__addrs
      type: external__listen__addrs
      size: len_external__listen__addrs
  external__listen__addrs_entries:
    seq:
    - id: external__listen__addrs_elt
      type: bytes_dyn_uint30
  genesis:
    seq:
    - id: timestamp
      type: timestamp__protocol
    - id: block
      size: 32
    - id: protocol
      size: 32
  genesis_parameters:
    seq:
    - id: context_key
      type: bytes_dyn_uint30
    - id: values
      type: bytes_dyn_uint30
  greylisting_config:
    seq:
    - id: factor
      type: f8
      doc: ! >-
        The factor by which the reconnection delay is increased when a peer that was
        previously disconnected is disconnected again. This value should be set to
        1 for a linear back-off and to >1 for an exponential back-off.
    - id: initial__delay
      type: timespan__system
      doc: The span of time a peer is disconnected for when it is first disconnected.
    - id: disconnection__delay
      type: timespan__system
      doc: ! >-
        The span of time a peer is disconnected for when it is disconnected as the
        result of an error.
    - id: increase__cap
      type: timespan__system
      doc: ! >-
        The maximum amount by which the reconnection is extended. This limits the
        rate of the exponential back-off, which eventually becomes linear when it
        reaches this limit. This limit is set to avoid reaching the End-of-Time when
        repeatedly reconnection a peer.
  history_mode:
    seq:
    - id: history_mode_tag
      type: u1
      enum: history_mode_tag
    - id: full
      type: u2be
      if: (history_mode_tag == history_mode_tag::full)
      valid:
        max: 1000
      doc: ! >-
        additional cycles: Number of additional cycles preserved below the savepoint.
        By default: 1 additional cycles will be stored.
    - id: rolling
      type: u2be
      if: (history_mode_tag == history_mode_tag::rolling)
      valid:
        max: 1000
      doc: ! >-
        additional cycles: Number of additional cycles preserved below the savepoint.
        By default: 1 additional cycles will be stored.
  int31:
    seq:
    - id: int31
      type: s4be
      valid:
        min: -1073741824
        max: 1073741823
  internal__events:
    seq:
    - id: internal__events_tag
      type: u1
      enum: internal__events_tag
    - id: active__sinks
      type: active_sinks_0
      if: (internal__events_tag == internal__events_tag::active__sinks)
      doc: List of URIs to activate/configure sinks.
    - id: active__sinks__deprecated
      type: activate_0
      if: (internal__events_tag == internal__events_tag::active__sinks__deprecated)
      doc: List of URIs to activate/configure sinks.
  limits:
    seq:
    - id: connection__timeout
      type: timespan__system
      doc: Delay acceptable when initiating a connection to a new peer, in seconds.
    - id: authentication__timeout
      type: timespan__system
      doc: Delay granted to a peer to perform authentication, in seconds.
    - id: min__connections
      type: u2be
      doc: Strict minimum number of connections (triggers an urgent maintenance).
    - id: expected__connections
      type: u2be
      doc: Targeted number of connections to reach when bootstrapping / maintaining.
    - id: max__connections
      type: u2be
      doc: Maximum number of connections (exceeding peers are disconnected).
    - id: backlog
      type: u1
      doc: Number above which pending incoming connections are immediately rejected.
    - id: max__incoming__connections
      type: u1
      doc: Number above which pending incoming connections are immediately rejected.
    - id: max__download__speed_tag
      type: u1
      enum: bool
    - id: max__download__speed
      type: int31
      if: (max__download__speed_tag == bool::true)
      doc: Max download speeds in KiB/s.
    - id: max__upload__speed_tag
      type: u1
      enum: bool
    - id: max__upload__speed
      type: int31
      if: (max__upload__speed_tag == bool::true)
      doc: Max upload speeds in KiB/s.
    - id: swap__linger
      type: swap__linger
    - id: binary__chunks__size_tag
      type: u1
      enum: bool
    - id: binary__chunks__size
      type: u1
      if: (binary__chunks__size_tag == bool::true)
    - id: read__buffer__size
      type: int31
      doc: Size of the buffer passed to read(2).
    - id: read__queue__size_tag
      type: u1
      enum: bool
    - id: read__queue__size
      type: int31
      if: (read__queue__size_tag == bool::true)
    - id: write__queue__size_tag
      type: u1
      enum: bool
    - id: write__queue__size
      type: int31
      if: (write__queue__size_tag == bool::true)
    - id: incoming__app__message__queue__size_tag
      type: u1
      enum: bool
    - id: incoming__app__message__queue__size
      type: int31
      if: (incoming__app__message__queue__size_tag == bool::true)
    - id: incoming__message__queue__size_tag
      type: u1
      enum: bool
    - id: incoming__message__queue__size
      type: int31
      if: (incoming__message__queue__size_tag == bool::true)
    - id: outgoing__message__queue__size_tag
      type: u1
      enum: bool
    - id: outgoing__message__queue__size
      type: int31
      if: (outgoing__message__queue__size_tag == bool::true)
    - id: max_known_points_tag
      type: u1
      enum: bool
    - id: max_known_points
      type: max_known_points
      if: (max_known_points_tag == bool::true)
      doc: The max and target size for the known address table.
    - id: max_known_peer_ids_tag
      type: u1
      enum: bool
    - id: max_known_peer_ids
      type: max_known_peer_ids
      if: (max_known_peer_ids_tag == bool::true)
      doc: The max and target size for the known peers table.
    - id: peer_greylist_size
      type: u2be
      doc: The number of peer_ids kept in the peer_id greylist.
    - id: ip_greylist_size_in_kilobytes
      type: u2be
      doc: The size of the IP address greylist (in kilobytes).
    - id: ip_greylist_cleanup_delay
      type: timespan__system
      doc: The time an IP address is kept in the greylist.
    - id: greylist__timeout
      type: timespan__system
      doc: GC delay for the greylists tables, in seconds.
    - id: maintenance__idle__time
      type: maintenance__idle__time
      doc: ! >-
        How long to wait at most, in seconds, before running a maintenance loop. If
        null -- decoding to None -- is provided then the maintenance is disabled.
  listen__addrs:
    seq:
    - id: listen__addrs_entries
      type: listen__addrs_entries
      repeat: eos
  listen__addrs_0:
    seq:
    - id: len_listen__addrs
      type: u4be
      valid:
        max: 1073741823
    - id: listen__addrs
      type: listen__addrs
      size: len_listen__addrs
  listen__addrs_entries:
    seq:
    - id: listen__addrs_elt
      type: bytes_dyn_uint30
  log:
    seq:
    - id: output
      type: bytes_dyn_uint30
      doc: ! >-
        Output for the logging function. Either 'stdout', 'stderr' or the name of
        a log file .
    - id: level
      type: u1
      enum: level
      doc: ! 'Verbosity level: one of ''fatal'', ''error'', ''warn'',''notice'', ''info'',
        ''debug''.'
    - id: colors
      type: u1
      enum: bool
      doc: Enables light coloring in logs.
    - id: rules_tag
      type: u1
      enum: bool
    - id: rules
      type: bytes_dyn_uint30
      if: (rules_tag == bool::true)
      doc: ! >-
        Fine-grained logging instructions. Same format as described in `octez-node
        run --help`, DEBUG section. In the example below, sections 'p2p' and all sections
        starting by 'client' will have their messages logged up to the debug level,
        whereas the rest of log sections will be logged up to the notice level.
  maintenance__idle__time:
    seq:
    - id: maintenance__idle__time_tag
      type: u1
      enum: maintenance__idle__time_tag
    - id: some
      type: timespan__system
      if: (maintenance__idle__time_tag == maintenance__idle__time_tag::some)
  max_active_rpc_connections:
    seq:
    - id: max_active_rpc_connections_tag
      type: u1
      enum: max_active_rpc_connections_tag
    - id: limited
      type: int31
      if: (max_active_rpc_connections_tag == max_active_rpc_connections_tag::limited)
  max_known_peer_ids:
    seq:
    - id: max_known_peer_ids_field0
      type: u2be
    - id: max_known_peer_ids_field1
      type: u2be
  max_known_points:
    seq:
    - id: max_known_points_field0
      type: u2be
    - id: max_known_points_field1
      type: u2be
  metrics_addr:
    seq:
    - id: metrics_addr_entries
      type: metrics_addr_entries
      repeat: eos
  metrics_addr_0:
    seq:
    - id: len_metrics_addr
      type: u4be
      valid:
        max: 1073741823
    - id: metrics_addr
      type: metrics_addr
      size: len_metrics_addr
  metrics_addr_entries:
    seq:
    - id: metrics_addr_elt
      type: bytes_dyn_uint30
  network:
    seq:
    - id: network_tag
      type: u1
      enum: network_tag
    - id: custom
      type: custom
      if: (network_tag == network_tag::custom)
  operation_metadata_size_limit:
    seq:
    - id: operation_metadata_size_limit_tag
      type: u1
      enum: operation_metadata_size_limit_tag
    - id: limited
      type: int31
      if: (operation_metadata_size_limit_tag == operation_metadata_size_limit_tag::limited)
  p2p:
    seq:
    - id: expected__proof__of__work
      type: f8
      doc: ! >-
        Floating point number between 0 and 256 that represents a difficulty, 24 signifies
        for example that at least 24 leading zeroes are expected in the hash.
    - id: bootstrap__peers_tag
      type: u1
      enum: bool
    - id: bootstrap__peers
      type: bootstrap__peers_0
      if: (bootstrap__peers_tag == bool::true)
      doc: ! >-
        List of hosts. Tezos can connect to both IPv6 and IPv4 hosts. If the port
        is not specified, default port 9732 will be assumed.
    - id: listen__addr_tag
      type: u1
      enum: bool
    - id: listen__addr
      type: bytes_dyn_uint30
      if: (listen__addr_tag == bool::true)
      doc: ! >-
        Host to listen to. If the port is not specified, the default port 9732 will
        be assumed.
    - id: advertised__net__port_tag
      type: u1
      enum: bool
    - id: advertised__net__port
      type: u2be
      if: (advertised__net__port_tag == bool::true)
      doc: ! >-
        Alternative port advertised to other peers to connect to. If the port is not
        specified, the port from listen-addr will be assumed.
    - id: discovery__addr
      type: discovery__addr
      doc: ! >-
        Host for local peer discovery. If the port is not specified, the default port
        10732 will be assumed.
    - id: private__mode
      type: u1
      enum: bool
      doc: ! >-
        Specify if the node is in private mode or not. A node in private mode rejects
        incoming connections from untrusted peers and only opens outgoing connections
        to peers listed in 'bootstrap-peers' or provided with '--peer' option. Moreover,
        these peers will keep the identity and the address of the private node secret.
    - id: limits
      type: limits
      doc: Network limits
    - id: disable_mempool
      type: u1
      enum: bool
      doc: ! >-
        If set to [true], the node will not participate in the propagation of pending
        operations (mempool). Default value is [false]. It can be used to decrease
        the memory and computation footprints of the node.
    - id: enable_testchain
      type: u1
      enum: bool
      doc: ! >-
        DEPRECATED. If set to [true], the node will spawn a testchain during the protocol's
        testing voting period. Default value is [false]. It is disabled to decrease
        the node storage usage and computation by dropping the validation of the test
        network blocks.
    - id: greylisting_config
      type: greylisting_config
      doc: ! >-
        The reconnection policy regulates the frequency with which the node tries
        to reconnect to an old known peer.
    - id: disable_peer_discovery
      type: u1
      enum: bool
      doc: ! >-
        This field should be used for testing purpose only. If set to [true], the
        node will not participate to the peer discovery mechanism. The node will not
        be able to find new peers to connect with.
  peer_validator:
    seq:
    - id: block_header_request_timeout
      type: timespan__system
    - id: block_operations_request_timeout
      type: timespan__system
    - id: protocol_request_timeout
      type: timespan__system
    - id: new_head_request_timeout
      type: timespan__system
  prevalidator:
    seq:
    - id: operations_request_timeout
      type: timespan__system
    - id: max_refused_operations
      type: u2be
    - id: operations_batch_size
      type: int31
  rpc:
    seq:
    - id: listen__addrs_tag
      type: u1
      enum: bool
    - id: listen__addrs
      type: listen__addrs_0
      if: (listen__addrs_tag == bool::true)
      doc: ! >-
        Hosts to listen to. If the port is not specified, the default port 8732 will
        be assumed.
    - id: external__listen__addrs_tag
      type: u1
      enum: bool
    - id: external__listen__addrs
      type: external__listen__addrs_0
      if: (external__listen__addrs_tag == bool::true)
      doc: ! >-
        Hosts to listen to. If the port is not specified, the default port 8732 will
        be assumed.
    - id: listen__addr_tag
      type: u1
      enum: bool
    - id: listen__addr
      type: bytes_dyn_uint30
      if: (listen__addr_tag == bool::true)
      doc: ! 'Legacy value: Host to listen to'
    - id: cors__origin
      type: cors__origin_0
      doc: ! >-
        Cross Origin Resource Sharing parameters, see https://en.wikipedia.org/wiki/Cross-origin_resource_sharing.
    - id: cors__headers
      type: cors__headers_0
      doc: ! >-
        Cross Origin Resource Sharing parameters, see https://en.wikipedia.org/wiki/Cross-origin_resource_sharing.
    - id: crt_tag
      type: u1
      enum: bool
    - id: crt
      type: bytes_dyn_uint30
      if: (crt_tag == bool::true)
      doc: Certificate file (necessary when TLS is used).
    - id: key_tag
      type: u1
      enum: bool
    - id: key
      type: bytes_dyn_uint30
      if: (key_tag == bool::true)
      doc: Key file (necessary when TLS is used).
    - id: acl
      type: acl_0
      doc: A list of RPC ACLs for specific listening addresses.
    - id: media__type
      type: u1
      enum: media__type
      doc: The media types supported by the server.
    - id: max_active_rpc_connections
      type: max_active_rpc_connections
      doc: ! >-
        max_active_rpc_connections: The maximum alowed number of RPC connections


        The maximum number of active connections per RPC endpoint.
  shell:
    seq:
    - id: peer_validator
      type: peer_validator
    - id: block_validator
      type: block_validator
    - id: prevalidator
      type: prevalidator
    - id: chain_validator
      type: chain_validator
    - id: history_mode_tag
      type: u1
      enum: bool
    - id: history_mode
      type: history_mode
      if: (history_mode_tag == bool::true)
      doc: ! 'history mode: Storage mode for the Tezos shell.'
  swap__linger:
    seq:
    - id: swap__linger_tag
      type: u1
      enum: swap__linger_tag
    - id: some
      type: timespan__system
      if: (swap__linger_tag == swap__linger_tag::some)
  synchronisation_heuristic_encoding:
    seq:
    - id: latency
      type: u2be
      doc: ! >-
        [latency] is the time interval (in seconds) used to determine if a peer is
        synchronized with a chain. For instance, a peer whose known head has a timestamp
        T is considered synchronized if T >= now - latency. This parameter depends
        on the baking rate and the latency of the network.
    - id: synchronisation_threshold
      type: u1
      doc: ! >-
        The minimal number of peers this peer should be synchronized with in order
        to be bootstrapped.
  whitelist:
    seq:
    - id: whitelist_entries
      type: whitelist_entries
      repeat: eos
  whitelist_0:
    seq:
    - id: len_whitelist
      type: u4be
      valid:
        max: 1073741823
    - id: whitelist
      type: whitelist
      size: len_whitelist
  whitelist_1:
    seq:
    - id: address
      type: bytes_dyn_uint30
    - id: whitelist
      type: whitelist_0
  whitelist_entries:
    seq:
    - id: whitelist_elt
      type: bytes_dyn_uint30
enums:
  acl_elt_tag:
    0: whitelist
    1: blacklist
  bool:
    0: false
    255: true
  chain_validator_tag:
    0: synchronisation_heuristic_encoding
    1: legacy_bootstrap_threshold_encoding
  discovery__addr_tag:
    0: none
    1: some
  history_mode_tag:
    0:
      id: archive
      doc: ! >-
        Archive mode retains every block and operations since the genesis block including
        their metadata and their associated contexts.
    1:
      id: full
      doc: ! >-
        Full mode retains every block and operations since the genesis block but periodically
        prunes older blocks' metadata to reduce the storage size.
    2:
      id: rolling
      doc: ! >-
        Rolling mode only retain the most recent cycles by periodically periodically
        discarding older blocks to reduce the storage size.
    3:
      id: full_alias
      doc: Full mode with default number of additional cycles.
    4:
      id: rolling_alias
      doc: Rolling mode with default number of additional cycles.
  internal__events_tag:
    0:
      id: active__sinks
      doc: List of sinks to make sure are activated.
    1:
      id: active__sinks__deprecated
      doc: ! >-
        List of sinks to make sure are activated, deprecated backwards-compatibility
        encoding.
  level:
    0: debug
    1: info
    2: notice
    3: warning
    4: error
    5: fatal
  maintenance__idle__time_tag:
    0: none
    1: some
  max_active_rpc_connections_tag:
    0:
      id: unlimited
      doc: There is not limit of the number of RPC connections allowed.
    1:
      id: limited
      doc: ! >-
        The number of maximum RPC connections allowed is limited to the given integer's
        value.
  media__type:
    0: json
    1: binary
    2: any
  network_tag:
    0: custom
    1: sandbox
    4: mainnet
    19: ghostnet
  operation_metadata_size_limit_tag:
    0:
      id: unlimited
      doc: The metadata size is unlimited.
    1:
      id: limited
      doc: The metadata size is limited to the given integer's value (in bytes).
  swap__linger_tag:
    0: none
    1: some
seq:
- id: data__dir
  type: bytes_dyn_uint30
  doc: Location of the data dir on disk.
- id: disable__config__validation
  type: u1
  enum: bool
  doc: Disable the node configuration validation.
- id: rpc
  type: rpc
  doc: Configuration of rpc parameters
- id: p2p
  type: p2p
  doc: Configuration of network parameters
- id: log
  type: log
  doc: Configuration of the Lwt-log sink (part of the logging framework)
- id: internal__events_tag
  type: u1
  enum: bool
- id: internal__events
  type: internal__events
  if: (internal__events_tag == bool::true)
  doc: Configuration of the structured logging framework
- id: shell
  type: shell
  doc: Configuration of network parameters
- id: network
  type: network
  doc: Configuration of which network/blockchain to connect to
- id: metrics_addr
  type: metrics_addr_0
  doc: Configuration of the Prometheus metrics endpoint
