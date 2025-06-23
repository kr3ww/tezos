(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* Copyright (c) 2025 Nomadic Labs. <contact@nomadic-labs.com>               *)
(*                                                                           *)
(*****************************************************************************)

open Gitlab_ci.Base

type stage = Build | Test | Publish

(* Should actually be equivalent to [Stdlib.compare]
   if stages are defined in the right order.
   But this function is used to check job dependencies,
   so the order cannot be arbitrary.
   It is thus safer to be explicit instead of relying on the compiler's internals.
   Also, if one adds a stage, the compiler will attract the attention to this function,
   and thus this comment. *)
let compare_stages a b =
  match (a, b) with
  | Build, Build -> 0
  | Build, (Test | Publish) -> -1
  | Test, Build -> 1
  | Test, Test -> 0
  | Test, Publish -> -1
  | Publish, (Build | Test) -> 1
  | Publish, Publish -> 0

let show_stage = function
  | Build -> "build"
  | Test -> "test"
  | Publish -> "publish"

type need = Job | Artifacts

type job = {
  uid : int;
  source_location : string * int * int * int;
  name : string;
  stage : stage;
  description : string;
  image : Tezos_ci.Image.t;
  needs : (need * job) list;
  needs_legacy : (need * Tezos_ci.tezos_job) list;
  only_if_changed : Tezos_ci.Changeset.t;
  variables : Gitlab_ci.Types.variables option;
  script : string list;
  artifacts : Gitlab_ci.Types.artifacts option;
}

type trigger = Auto | Manual

type release_pipeline_type = Real | Test

let fresh_uid =
  let last = ref (-1) in
  fun () ->
    incr last ;
    !last

module UID_set = Set.Make (Int)
module UID_map = Map.Make (Int)

type job_graph_node = {
  job : job;
  trigger : trigger option;
  rev_deps : UID_set.t; (* UIDs of jobs that directly depend on [job]. *)
}

type job_graph = job_graph_node UID_map.t

let error_s (file, lnum, cnum, enum) message =
  (* We start with [\n] because Dune's progress bar messes with the output. *)
  Printf.eprintf
    "\nFile %S, line %d, characters %d-%d:\nError: %s\n%!"
    file
    lnum
    cnum
    enum
    message ;
  exit 1

let error pos x = Printf.ksprintf (error_s pos) x

(* Compute the transitive closure of [jobs] as a [job_graph].
   Also makes sure that the same job is not requested twice with different triggers. *)
let make_graph (jobs : (trigger * job) list) : job_graph =
  let rec add_job ~trigger ~rev_deps acc job =
    (* Add dependencies of [job], with at least [job] as reverse dependency. *)
    let acc =
      List.fold_left
        (add_job ~trigger:None ~rev_deps:(UID_set.singleton job.uid))
        acc
        (List.map snd job.needs)
    in
    (* Add [job], with at least [rev_dep] as reverse dependency. *)
    let update = function
      | None -> Some {job; trigger; rev_deps}
      | Some {job; trigger = old_trigger; rev_deps = old_rev_deps} ->
          let trigger =
            match (old_trigger, trigger) with
            | x, None | None, x -> x
            | Some old_trigger, Some trigger ->
                if old_trigger <> trigger then
                  error
                    job.source_location
                    "job %S is listed twice in the same pipeline but with \
                     different triggers"
                    job.name ;
                Some trigger
          in
          Some {job; trigger; rev_deps = UID_set.union rev_deps old_rev_deps}
    in
    UID_map.update job.uid update acc
  in
  List.fold_left
    (fun acc (trigger, job) ->
      add_job ~trigger:(Some trigger) ~rev_deps:UID_set.empty acc job)
    UID_map.empty
    jobs

type fixed_job_graph_node = {
  job : job;
  trigger : trigger;
  only_if_changed : Tezos_ci.Changeset.t;
}

type fixed_job_graph = fixed_job_graph_node UID_map.t

(* Compute the final values for [only_if_changed] and [trigger]s.
   Assumes there are no cycles. *)
let fix_graph (graph : job_graph) : fixed_job_graph =
  let result : fixed_job_graph ref = ref UID_map.empty in
  let rec fix_uid uid =
    match UID_map.find_opt uid !result with
    | Some result_node -> result_node
    | None ->
        let result_node =
          match UID_map.find_opt uid graph with
          | None ->
              (* Not supposed to happen. *)
              assert false
          | Some {job; trigger; rev_deps} ->
              let rev_deps = rev_deps |> UID_set.elements |> List.map fix_uid in
              let trigger =
                let merge_triggers a b =
                  match (a, b) with
                  | Manual, Manual -> Manual
                  | Auto, (Auto | Manual) | Manual, Auto ->
                      (* If a job is supposed to run automatically,
                         its dependencies must run automatically as well. *)
                      Auto
                in
                let initial_trigger =
                  match trigger with
                  | None ->
                      (* We don't know yet.
                         [Manual] will be upgraded to [Auto] if necessary. *)
                      Manual
                  | Some trigger -> trigger
                in
                rev_deps
                |> List.map (fun node -> node.trigger)
                |> List.fold_left merge_triggers initial_trigger
              in
              let only_if_changed =
                rev_deps
                |> List.map (fun node -> node.only_if_changed)
                |> List.fold_left Tezos_ci.Changeset.union job.only_if_changed
              in
              {job; trigger; only_if_changed}
        in
        result := UID_map.add uid result_node !result ;
        result_node
  in
  UID_map.iter
    (fun uid _ ->
      let _ : fixed_job_graph_node = fix_uid uid in
      ())
    graph ;
  !result

let convert_stage (stage : stage) : Tezos_ci.Stage.t =
  match stage with
  | Build -> Tezos_ci.Stages.build
  | Test -> Tezos_ci.Stages.test
  | Publish -> Tezos_ci.Stages.publish

type tezos_job_graph = Tezos_ci.tezos_job UID_map.t

let convert_graph ~with_changes (graph : fixed_job_graph) : tezos_job_graph =
  let result = ref UID_map.empty in
  let rec convert_uid uid =
    match UID_map.find_opt uid !result with
    | Some result_node -> result_node
    | None ->
        let result_node =
          match UID_map.find_opt uid graph with
          | None ->
              (* Not supposed to happen. *)
              assert false
          | Some
              {
                job =
                  {
                    uid = _;
                    source_location;
                    name;
                    stage;
                    description;
                    image;
                    needs;
                    needs_legacy;
                    only_if_changed = _;
                    variables;
                    script;
                    artifacts;
                  };
                trigger;
                only_if_changed;
              } ->
              let dependencies =
                let needs =
                  needs_legacy
                  @ List.map
                      (fun (need, dep) -> (need, convert_uid dep.uid))
                      needs
                in
                Fun.flip List.map needs @@ fun (need, dep) ->
                match need with
                | Job -> Tezos_ci.Job dep
                | Artifacts -> Tezos_ci.Artifacts dep
              in
              let rules =
                if with_changes then
                  [
                    Gitlab_ci.Util.job_rule
                      ~changes:(Tezos_ci.Changeset.encode only_if_changed)
                      ~when_:
                        (match trigger with
                        | Auto -> On_success
                        | Manual -> Manual)
                      ();
                  ]
                else
                  match trigger with
                  | Auto -> []
                  | Manual -> [Gitlab_ci.Util.job_rule ~when_:Manual ()]
              in
              let interruptible =
                match stage with Build | Test -> true | Publish -> false
              in
              Tezos_ci.job
                ~__POS__:source_location
                ~name
                ~stage:(convert_stage stage)
                ~description
                ~image
                ~dependencies:(Dependent dependencies)
                ~rules
                ~interruptible
                ?variables
                ?artifacts
                script
        in
        result := UID_map.add uid result_node !result ;
        result_node
  in
  UID_map.iter
    (fun uid _ ->
      let _ : Tezos_ci.tezos_job = convert_uid uid in
      ())
    graph ;
  !result

let convert_jobs ~with_changes (jobs : (trigger * job) list) :
    Tezos_ci.tezos_job list =
  jobs |> make_graph |> fix_graph
  |> convert_graph ~with_changes
  |> UID_map.bindings |> List.map snd

let parameterize make =
  let table = Hashtbl.create 8 in
  fun value ->
    match Hashtbl.find_opt table value with
    | None ->
        let result = make value in
        Hashtbl.add table value result ;
        result
    | Some result -> result

module type COMPONENT = sig
  val name : string

  val paths : string list
end

module type COMPONENT_API = sig
  val job :
    __POS__:string * int * int * int ->
    stage:stage ->
    description:string ->
    image:Tezos_ci.Image.t ->
    ?needs:(need * job) list ->
    ?needs_legacy:(need * Tezos_ci.tezos_job) list ->
    ?variables:Gitlab_ci.Types.variables ->
    ?artifacts:Gitlab_ci.Types.artifacts ->
    string ->
    string list ->
    job

  val register_before_merging_jobs : (trigger * job) list -> unit

  val register_master_jobs : (trigger * job) list -> unit

  val register_release_jobs :
    (trigger * (release_pipeline_type -> job)) list -> unit

  val register_scheduled_pipeline :
    description:string -> string -> (trigger * job) list -> unit
end

(* We could avoid using a functor if we required the user of this module
   to pass the component's [name] and [paths] to the functions that need them,
   but in practice this would be less convenient since all functions need at least
   one of them. *)
module Make (Component : COMPONENT) : COMPONENT_API = struct
  let only_if_changed = Tezos_ci.Changeset.make Component.paths

  let job ~__POS__:source_location ~stage ~description ~image ?(needs = [])
      ?(needs_legacy = []) ?variables ?artifacts name script =
    let name = Component.name ^ "." ^ name in
    (* Check that no dependency is in an ulterior stage. *)
    ( Fun.flip List.iter needs @@ fun (_, dep) ->
      if compare_stages dep.stage stage > 0 then
        error
          source_location
          "job %s, which is in stage '%s', cannot depend on %s, which is in \
           ulterior stage '%s'"
          name
          (show_stage stage)
          dep.name
          (show_stage dep.stage) ) ;
    {
      uid = fresh_uid ();
      source_location;
      name;
      stage;
      description;
      image;
      needs;
      needs_legacy;
      only_if_changed;
      variables;
      script;
      artifacts;
    }

  let register_before_merging_jobs jobs =
    (* Add [trigger] as a dependency of all [jobs]. *)
    let jobs =
      (* The actual [trigger] job is defined deep inside [code_verification.ml]
         (look for [job_start]). CIAO only really cares about the name of the job,
         so we hackishly redefine it here. *)
      let job_trigger =
        Tezos_ci.job ~__POS__ ~stage:Tezos_ci.Stages.start ~name:"trigger" []
      in
      (* Here we re-allocate the jobs with the same UID to override [needs_legacy].
         But those duplicates are immediately converted, so it is safe. *)
      Fun.flip List.map jobs @@ fun (need, job) ->
      let job =
        {job with needs_legacy = (Job, job_trigger) :: job.needs_legacy}
      in
      (need, job)
    in
    let jobs = convert_jobs ~with_changes:true jobs in
    Tezos_ci.Hooks.before_merging := jobs @ !Tezos_ci.Hooks.before_merging

  let register_master_jobs jobs =
    let jobs = convert_jobs ~with_changes:false jobs in
    Tezos_ci.Hooks.master := jobs @ !Tezos_ci.Hooks.master

  let full_pipeline_name name = sf "%s.%s" Component.name name

  (* Helper for other functions below, that is not exposed to users of this module.
     It is responsible for:
     - prefixing the name of the pipeline with the name of the component;
     - including the DataDog job.
     Returns the pipeline name. *)
  let register_pipeline ~description ~jobs name rules =
    Tezos_ci.Pipeline.register
      ~description
      ~jobs:(Tezos_ci.job_datadog_pipeline_trace :: jobs)
      (full_pipeline_name name)
      rules

  let register_release_jobs =
    (* Can only be called once, because this creates the pipelines immediately. *)
    let already_called = ref false in
    fun jobs ->
      if !already_called then
        error
          __POS__
          "component %s called register_release_jobs twice"
          Component.name ;
      let jobs_for pipeline_type =
        List.map
          (fun (trigger, make_job) -> (trigger, make_job pipeline_type))
          jobs
        |> convert_jobs ~with_changes:false
      in
      let release_tag_rex =
        "/^" ^ String.lowercase_ascii Component.name ^ "-v\\d+\\.\\d+$/"
      in
      Tezos_ci.Hooks.release_tags :=
        release_tag_rex :: !Tezos_ci.Hooks.release_tags ;
      (* Register real pipeline for releasing this component independently. *)
      register_pipeline
        "release"
        ~description:(sf "Release %s." Component.name)
        ~jobs:(jobs_for Real)
        Tezos_ci.Rules.(
          Gitlab_ci.If.(
            on_tezos_namespace && push && has_tag_match release_tag_rex)) ;
      (* Register test pipeline for releasing this component independently. *)
      register_pipeline
        "release_test"
        ~description:(sf "Release %s (test)." Component.name)
        ~jobs:(jobs_for Test)
        Tezos_ci.Rules.(
          Gitlab_ci.If.(
            not_on_tezos_namespace && push && has_tag_match release_tag_rex)) ;
      ()

  let register_scheduled_pipeline ~description name jobs =
    register_pipeline
      name
      ~description
      ~jobs:(convert_jobs ~with_changes:false jobs)
      Tezos_ci.Rules.(
        Gitlab_ci.If.(
          scheduled && var "TZ_SCHEDULE_KIND" == str (full_pipeline_name name)))
end
