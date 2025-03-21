(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* Copyright (c) 2021 Nomadic Development. <contact@tezcore.com>             *)
(* Copyright (c) 2024 TriliTech <contact@trili.tech>                         *)
(*                                                                           *)
(*****************************************************************************)

module Validation = struct
  include Registerer.Registered
  module Plugin = Plugin.Mempool
end

module RPC = struct
  module Proto = Registerer.Registered
  include Plugin.RPC
end

module Metrics = struct
  include Plugin.Metrics

  let hash = Registerer.Registered.hash
end

module Http_cache_headers = struct
  include Plugin.Http_cache_headers

  let hash = Registerer.Registered.hash
end

module Shell_helpers = struct
  include Plugin.Shell_helpers

  let hash = Registerer.Registered.hash
end

let () = Protocol_plugin.register_validation_plugin (module Validation)

let () = Protocol_plugin.register_rpc (module RPC)

let () = Protocol_plugin.register_metrics (module Metrics)

let () =
  Protocol_plugin.register_http_cache_headers_plugin (module Http_cache_headers)

module Delegators_contribution = struct
  let hash = Registerer.Registered.hash

  let delegated_breakdown_at_sampling block_header context delegate_pkh =
    let open Lwt_result_syntax in
    let* {
           min_delegated_amount;
           min_delegated_level;
           overstaked;
           total_delegated_including_overdelegated;
           total_delegated_after_limits;
           overdelegated;
         } =
      Delegate_services.delegated_breakdown_at_sampling
        block_header
        context
        delegate_pkh
    in
    return
      {
        Protocol_plugin.min_delegated_amount;
        min_delegated_level;
        overstaked;
        total_delegated_including_overdelegated;
        total_delegated_after_limits;
        overdelegated;
      }
end

let () =
  Protocol_plugin.register_delegators_contribution
    (module Delegators_contribution)
