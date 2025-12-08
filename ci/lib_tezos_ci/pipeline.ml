(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* Copyright (c) 2025 Nomadic Labs. <contact@nomadic-labs.com>               *)
(*                                                                           *)
(*****************************************************************************)

open Job (* TODO fully qualify *)

type pipeline = {
  name : string;
  description : string;
  if_ : Gitlab_ci.If.t;
  variables : Gitlab_ci.Types.variables option;
  auto_cancel : Gitlab_ci.Types.auto_cancel option;
  jobs : tezos_job list;
}

type child_pipeline = {
  name : string;
  description : string;
  auto_cancel : Gitlab_ci.Types.auto_cancel option;
  inherit_ : Gitlab_ci.Types.inherit_ option;
  default : Gitlab_ci.Types.default;
  jobs : tezos_job list;
}

type t = Pipeline of pipeline | Child_pipeline of child_pipeline

let pipelines : t list ref = ref []

let name = function Pipeline {name; _} | Child_pipeline {name; _} -> name

let description = function
  | Pipeline {description; _} | Child_pipeline {description; _} -> description

let jobs = function
  | Child_pipeline {jobs; _} -> jobs
  | Pipeline {jobs; _} -> jobs

let default_config =
  Gitlab_ci.Types.
    {
      image = None;
      interruptible = Some true;
      (* Check https://docs.gitlab.com/ci/yaml/#retry for more details *)
      retry =
        Some
          {
            max = 2;
            when_ =
              [
                Stuck_or_timeout_failure;
                Runner_system_failure;
                Api_failure;
                Unknown_failure;
                Scheduler_failure;
              ];
          };
    }

let default = function
  | Pipeline _ -> default_config
  | Child_pipeline {default; _} -> default

let set_jobs jobs = function
  | Child_pipeline pl -> Child_pipeline {pl with jobs}
  | Pipeline pl -> Pipeline {pl with jobs}

let path : name:string -> string =
 fun ~name -> sf ".gitlab/ci/pipelines/%s.yml" name

let register_raw pipeline =
  if List.exists (fun pipeline' -> name pipeline = name pipeline') !pipelines
  then
    failwith
      "[Pipeline.register] attempted to register pipeline %S twice"
      (name pipeline)
  else pipelines := pipeline :: !pipelines

let register ?variables ?auto_cancel ~description ~jobs name if_ =
  register_raw (Pipeline {variables; if_; name; jobs; auto_cancel; description})

let register_child ?auto_cancel ?inherit_ ?(default = default_config)
    ~description ~jobs name =
  let child_pipeline =
    {name; inherit_; jobs; auto_cancel; default; description}
  in
  register_raw (Child_pipeline child_pipeline) ;
  child_pipeline

let all () = List.rev !pipelines

(* Perform a set of static checks on the full pipeline before writing it. *)
let precheck pipeline =
  let pipeline_name = name pipeline in
  let jobs = jobs pipeline in
  (* TODO: Have to figure out:
       - is it possible to have a [needs:] on a trigger job?
       - is it possible to get artifacts from a trigger job (i.e. like from it's child pipeline?) *)
  let job_by_name : (string, tezos_job) Hashtbl.t = Hashtbl.create 5 in
  (* Populate [job_by_name] and check that no two different jobs have the same name. *)
  List.iter
    (fun (job : tezos_job) ->
      let name = name_of_tezos_job job in
      match Hashtbl.find_opt job_by_name name with
      | None -> Hashtbl.add job_by_name name job
      | Some _ ->
          failwith "[%s] the job '%s' is included twice" pipeline_name name)
    jobs ;
  (* Check usage of [needs:] & [depends:] *)
  Fun.flip List.iter jobs @@ fun tezos_job ->
  let job = tezos_job.job in
  let job_name = name_of_generic_job job in
  (* Get the [needs:] / [dependencies:] of job *)
  let needs =
    let needs =
      match job with Job {needs; _} -> needs | Trigger_job {needs; _} -> needs
    in
    (* The mandatory set of needs *)
    match needs with
    | Some needs ->
        Some
          (needs
          |> List.filter_map (fun Gitlab_ci.Types.{job; optional} ->
                 if not optional then Some job else None)
          |> String_set.of_list)
    | None -> None
  in
  let dependencies =
    match job with
    | Job {dependencies; _} ->
        String_set.of_list @@ Option.value ~default:[] dependencies
    | Trigger_job _ -> String_set.empty
  in
  (* Check that jobs in [needs:]/[dependencies:] jobs are defined *)
  (let dep_needs =
     String_set.union
       dependencies
       (Option.value ~default:String_set.empty needs)
   in
   Fun.flip String_set.iter dep_needs @@ fun need ->
   match Hashtbl.find_opt job_by_name need with
   | Some _needed_job ->
       (* TODO: https://gitlab.com/tezos/tezos/-/issues/7015
            check rule implication *)
       ()
   | None ->
       failwith
         "[%s] job '%s' has a need on '%s' which is not defined in this \
          pipeline."
         pipeline_name
         job_name
         need) ;
  (* Check that dependencies are a subset of needs.
       Note: this is already enforced by the smart constructor {!job}
       defined below. Is it redundant? Nothing enforces the usage of
       this smart constructor at this point.*)
  (match needs with
  | Some needs ->
      String_set.iter
        (fun dependency ->
          if not (String_set.mem dependency needs) then
            failwith
              "[%s] the job '%s' has a [dependency:] on '%s' which is not \
               included in it's [need:]"
              pipeline_name
              job_name
              dependency)
        dependencies
  | None ->
      (* If the job has no needs, then it suffices that the dependency is in
           an anterior stage. *)
      String_set.iter
        (fun dependency ->
          (* We use [find] instead of [find_opt] *)
          let dependency_job = Hashtbl.find job_by_name dependency in
          if Stage.(index dependency_job.stage >= index tezos_job.stage) then
            failwith
              "[%s] the job '%s' has a [dependency:] on '%s' which is not in \
               an anterior stage."
              pipeline_name
              job_name
              dependency)
        dependencies) ;
  (* Check that all [dependencies:] are on jobs that produce artifacts *)
  ( Fun.flip String_set.iter dependencies @@ fun dependency ->
    let job =
      match Hashtbl.find_opt job_by_name dependency with
      | Some {job; _} -> job
      | None ->
          (* This case is precluded by the dependency analysis above. *)
          assert false
    in
    match job with
    | Job {artifacts = Some {paths = Some (_ :: _); _}; _}
    | Job {artifacts = Some {reports = Some {dotenv = Some _; _}; _}; _} ->
        (* This is fine: we depend on a job that define non-report artifacts, or a dotenv file. *)
        ()
    | Job _ ->
        failwith
          "[%s] the job '%s' has a [dependency:] on a job '%s' which produces \
           neither regular, [paths:] artifacts or a dotenv report."
          pipeline_name
          job_name
          dependency
    | Trigger_job _ ->
        failwith
          "[%s] the job '%s' has a [dependency:] on a trigger job '%s', but \
           trigger jobs cannot produce artifacts."
          pipeline_name
          job_name
          dependency ) ;
  ()

(* Pre-process the pipeline:

     - Find usage of internal images. For each internal image
       dependency, add the appropriate builder job to the pipeline. *)
let add_image_builders (pipeline : t) =
  (* Note: one job can create many different image paths.

       If two different image paths are required that are built by the
       same job, then make sure it is only include once. *)
  let image_builders =
    (* TODO: we currently do not support image_builders that use internal images *)
    (* [image_builder_jobs] maps image builder job names to the actual job. *)
    let image_builder_jobs : (string, tezos_job) Hashtbl.t = Hashtbl.create 5 in
    let image_dependencies =
      List.concat_map
        (fun {image_builders; _} -> image_builders)
        (jobs pipeline)
    in
    ( Fun.flip List.iter image_dependencies @@ fun builder ->
      let builder_name = name_of_tezos_job builder in
      Hashtbl.replace image_builder_jobs builder_name builder ) ;
    image_builder_jobs |> Hashtbl.to_seq_values |> List.of_seq
  in
  set_jobs (image_builders @ jobs pipeline) pipeline

(* Splits the set of registered non-child pipelines into workflow
     rules and includes. Used by the function [write]. *)
let workflow_includes () :
    Gitlab_ci.Types.workflow * Gitlab_ci.Types.include_ list =
  let workflow_rule_of_pipeline = function
    | {name; if_; variables; auto_cancel; _} ->
        (* Add [PIPELINE_TYPE] to the variables of the workflow
             rules, so that it can be added to the pipeline [name] *)
        let variables =
          ("PIPELINE_TYPE", name) :: Option.value ~default:[] variables
        in
        workflow_rule ?auto_cancel ~if_ ~variables ~when_:Always ()
  in
  let include_of_pipeline = function
    | {name; if_; _} ->
        (* Note that variables associated to the pipeline are not
             set in the include rule, they are set in the workflow
             rule *)
        let rule = include_rule ~if_ ~when_:Always () in
        Gitlab_ci.Types.{subkey = Local (path ~name); rules = [rule]}
  in
  let pipelines =
    all ()
    |> List.filter_map (function
         | Pipeline pipeline -> Some pipeline
         | Child_pipeline _ -> None)
  in
  let workflow =
    let rules = List.map workflow_rule_of_pipeline pipelines in
    Gitlab_ci.Types.
      {
        rules;
        name = Some "[$PIPELINE_TYPE] $CI_COMMIT_TITLE";
        auto_cancel = None;
      }
  in
  let includes = List.map include_of_pipeline pipelines in
  (workflow, includes)

let stages pipeline =
  let jobs = jobs pipeline in
  let stages : (string, int) Hashtbl.t = Hashtbl.create 5 in
  List.iter
    (fun job ->
      Hashtbl.replace stages (Stage.name job.stage) (Stage.index job.stage))
    jobs ;
  Hashtbl.to_seq stages |> List.of_seq
  |> List.sort (fun (_n1, idx1) (_n2, idx2) -> Int.compare idx1 idx2)
  |> List.map fst

let templates pipeline =
  let jobs = jobs pipeline in
  let templates : (Gitlab_ci.Types.template, unit) Hashtbl.t =
    Hashtbl.create 5
  in
  let replace_template job =
    match job.template with
    | Some template -> Hashtbl.replace templates template ()
    | None -> ()
  in
  List.iter replace_template jobs ;
  Hashtbl.to_seq_keys templates |> List.of_seq

let write_registered_pipeline pipeline =
  let pipeline = add_image_builders pipeline in
  let jobs = jobs pipeline in
  let name = name pipeline in
  if not (Sys.getenv_opt "CI_DISABLE_PRECHECK" = Some "true") then
    precheck pipeline ;
  if jobs = [] then
    failwith "[Pipeline.write] pipeline '%s' contains no jobs!" name ;
  let filename = path ~name in
  List.iter
    (fun tezos_job ->
      let job_name = name_of_tezos_job tezos_job in
      let source_file, source_line, _, _ = tezos_job.source_position in
      Cli.verbose
        "%s:%d: generates '%s' for pipeline '%s' in %s"
        source_file
        source_line
        job_name
        name
        filename)
    jobs ;
  let prepend_config =
    templates_to_config (templates pipeline)
    @ (match pipeline with
      | Pipeline _ -> []
      | Child_pipeline _ -> [Gitlab_ci.Types.Default (default pipeline)])
    @ (match pipeline with
      | Pipeline _ -> []
      | Child_pipeline _ ->
          Gitlab_ci.Types.
            [
              Workflow
                {
                  rules = [Gitlab_ci.Util.workflow_rule ~if_:Rules.always ()];
                  name = None;
                  auto_cancel = None;
                };
            ])
    @ [Stages (stages pipeline)]
  in
  let config =
    prepend_config @ List.concat_map tezos_job_to_config_elements jobs
  in
  to_file ~filename config

let write_top_level_pipeline ?default ?variables ~filename () =
  let workflow, includes = workflow_includes () in
  let config =
    let open Gitlab_ci.Types in
    (* Dummy job.

         This fixes the "configuration must contain at least one
         visible job" error in GitLab when using includes.

         For more info, see: https://gitlab.com/gitlab-org/gitlab/-/issues/341693 *)
    let job_dummy : job =
      Gitlab_ci.Util.job
        ~rules:[job_rule ~if_:Rules.never ()]
        ~name:"dummy_job"
          (* The dummy job must be included in all pipelines. However,
               we do not know which stages are included in a given
               pipeline. The default stage ["test"] might not
               exist. Therefore we put it in the special [.pre] stage
               which always exists
               ({{:https://docs.gitlab.com/ee/ci/yaml/#stage-pre}ref}). *)
        ~stage:".pre"
        ~script:[{|echo "This job will never execute"|}]
        ()
    in
    [Workflow workflow]
    @ Option.fold ~none:[] ~some:(fun default -> [Default default]) default
    @ Option.fold
        ~none:[]
        ~some:(fun variables -> [Variables variables])
        variables
    @ [Generic_job (Job job_dummy); Include includes]
  in
  to_file ~filename config

let write ?default ?variables ~filename () =
  (* Write all registered pipelines *)
  List.iter write_registered_pipeline (all ()) ;
  (* Write top-level configuration. *)
  write_top_level_pipeline ?default ?variables ~filename () ;
  ()

let list_pipelines () =
  let pipelines = all () in
  let open Format in
  open_vbox 0 ;
  Printf.printf "Registered pipeline types:\n\n" ;
  ( Fun.flip List.iter pipelines @@ fun pipeline ->
    let pipeline = add_image_builders pipeline in
    let jobs = jobs pipeline in
    let name = name pipeline in
    let filename = path ~name in
    printf " - '%s' (%s): %d job(s)@," name filename (List.length jobs) ;
    printf "@,@[<2>  %a@]@,@," pp_print_text (description pipeline) ) ;
  close_box () ;
  print_flush ()

let markdown_table fmt ~headers ~rows =
  let cells = List.length headers in
  ( Fun.flip List.iteri rows @@ fun idx row ->
    if List.length row <> cells then
      raise
        (Invalid_argument
           (sf
              "Row %d should have exactly as many cells as the header row: %d, \
               but has %d."
              (idx + 1)
              (List.length row)
              cells)) ) ;
  let cell_sizes =
    List.fold_left
      (fun max_sizes row ->
        let row_sizes = List.map String.length row in
        List.map2 Int.max max_sizes row_sizes)
      (List.map String.length headers)
      rows
  in
  let open Printf in
  let print_row row =
    fprintf fmt "|" ;
    ( Fun.flip List.iteri row @@ fun idx cell ->
      fprintf
        fmt
        " %s%s |"
        cell
        (String.make (List.nth cell_sizes idx - String.length cell) ' ') ) ;
    fprintf fmt "\n"
  in
  (* make header *)
  print_row headers ;
  (* make separator between header and rows *)
  print_row (Fun.flip List.map cell_sizes @@ fun size -> String.make size '-') ;
  (* print rows *)
  Fun.flip List.iter rows print_row

let shorten_description description =
  description |> String.split_on_char '\n' |> function
  | [] -> description
  | l :: _ -> l

let overview_pipelines () =
  markdown_table
    stdout
    ~headers:["PIPELINE"; "DESCRIPTION"; "JOBS"]
    ~rows:
      ( Fun.flip List.map (all ()) @@ fun pipeline ->
        let description = shorten_description @@ description pipeline in
        [
          name pipeline;
          description;
          List.length (jobs pipeline) |> string_of_int;
        ] )

let describe_pipeline pipeline_name =
  let pipelines = all () in
  match
    List.find_opt (fun pipeline -> name pipeline = pipeline_name) pipelines
  with
  | Some pipeline ->
      let pipeline = add_image_builders pipeline in
      let jobs = jobs pipeline in
      let name = name pipeline in
      let filename = path ~name in
      let open Format in
      open_vbox 0 ;
      printf "%s (%s): %d jobs@," name filename (List.length jobs) ;
      printf "@,@[%a@]@,@," pp_print_text (description pipeline) ;
      close_box () ;
      print_flush () ;
      print_endline "Jobs in this pipeline:\n" ;
      markdown_table
        stdout
        ~headers:["STAGE"; "JOB"; "DESCRIPTION"]
        ~rows:
          ( Fun.flip List.concat_map (stages pipeline) @@ fun stage ->
            let jobs_of_stage =
              List.filter (fun job -> Stage.name job.stage = stage) jobs
            in
            Fun.flip List.map jobs_of_stage @@ fun job ->
            let description =
              match job.description with
              | None -> ""
              | Some d -> shorten_description d
            in
            [stage; name_of_tezos_job job; description] )
  | None ->
      Printf.eprintf
        "Pipeline '%s' does not exist.\n\nTry one of:\n"
        pipeline_name ;
      List.iter
        (fun pipeline -> Printf.eprintf "- %s\n" (name pipeline))
        pipelines ;
      exit 1
