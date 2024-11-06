(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2024 Nomadic Labs <contact@nomadic-labs.com>      *)
(*                                                                           *)
(*****************************************************************************)

open Profiler

type prometheus_state = {name : string; mutable state : Simple_profiler.state}

type prometheus_config = string * verbosity

type (_, _) kind += Prometheus : (prometheus_config, prometheus_state) kind

module Prometheus = struct
  type nonrec state = prometheus_state

  type config = prometheus_config

  let kind = Prometheus

  let create (name, verbosity) : state =
    {state = Simple_profiler.empty verbosity; name}

  include Simple_profiler.Base (struct
    type t = prometheus_state

    let get_state t = t.state

    let set_state t s = t.state <- s

    (* prometheus backend will throw an error if you register the same name twice,
       hence the need for reusing metrics already defined *)
    let metric
        (maker :
          namespace:string ->
          subsystem:string ->
          label_names:string list ->
          help:string ->
          string ->
          'family) help suffix =
      let ht = Stdlib.Hashtbl.create 0 in
      fun ~namespace ~subsystem ->
        let k = (namespace, subsystem) in
        match Stdlib.Hashtbl.find_opt ht k with
        | Some family -> family
        | None ->
            let family =
              maker
                ~namespace
                ~subsystem
                ~label_names:["id"; "stack"]
                ~help
                suffix
            in
            Stdlib.Hashtbl.add ht k family ;
            family

    let counter =
      let maker ~namespace ~subsystem ~label_names ~help name =
        Prometheus.Counter.v_labels
          ~namespace
          ~subsystem
          ~label_names
          ~help
          name
      in
      metric maker "Number of times a function is called" "count"

    let summary =
      let maker ~namespace ~subsystem ~label_names ~help name =
        Prometheus.Summary.v_labels
          ~namespace
          ~subsystem
          ~label_names
          ~help
          name
      in
      metric
        maker
        "Total time passed in a function and number of times it has been called"
        "time"

    (** Because prometheus can't handle high cardinality in metrics names,
        we treat only those who are specifically marked for the prometheus backend.
        Returns a boolean that indicate if the entry has been registered or not. *)
    let output_entry subsystem stack (id, metadata) n d =
      let namespace = "profiling" in
      match Stdlib.List.assoc_opt "prometheus" metadata with
      | None -> false
      | Some id' ->
          let id = if id' = "" then id else id' in
          let stack = "[" ^ String.concat ";" stack ^ "]" in
          (if d.wall = 0. then
             let counter = counter ~namespace ~subsystem in
             let counter = Prometheus.Counter.labels counter [id; stack] in
             Prometheus.Counter.inc counter (Float.of_int n)
           else
             let summary = summary ~namespace ~subsystem in
             let summary = Prometheus.Summary.labels summary [id; stack] in
             Prometheus.Summary.observe summary ~n:(Float.of_int n) d.wall) ;
          true

    let output_report =
      let output t r =
        let rec output stack {recorded; aggregated} =
          (* For each node in both [aggregated] and [recorded] lists,
             we only output the children nodes if the parent has been marked for
             promotheus backend. This is similar to verbosity filtering where a child is
             only recorded if the parent is. *)
          IdMap.iter
            (fun id {count = n; total = Span d; node_verbosity = _; children} ->
              if output_entry t.name stack id n d then
                output (fst id :: stack) {recorded = []; aggregated = children})
            aggregated ;
          List.iter
            (fun ( id,
                   {start = _; duration = Span d; contents; item_verbosity = _}
                 ) ->
              if output_entry t.name stack id 1 d then
                output (fst id :: stack) contents)
            recorded
        in
        output [] r
      in
      Some output
  end)

  let close _ = ()
end

let prometheus =
  (module Prometheus : DRIVER with type config = prometheus_config)

let () =
  Profiler_instance.register_backend
    ["prometheus"]
    (fun max_verbosity ~directory:_ ~name ->
      instance prometheus (name, max_verbosity))
