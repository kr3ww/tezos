(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* Copyright (c) 2023 Nomadic Labs. <contact@nomadic-labs.com>               *)
(*                                                                           *)
(*****************************************************************************)

(* The job smart constructor, its validations and its dependencies. *)

open Util
open Job_types

type dependency =
  | Job of tezos_job
  | Optional of tezos_job
  | Artifacts of tezos_job

type dependencies = Staged of tezos_job list | Dependent of dependency list

(* Resolve {!dependencies} into a pair of [needs:] and [dependencies:] *)
let resolve_dependencies job_name dependencies =
  let needs, dependencies =
    let name = name_of_tezos_job in
    match dependencies with
    | Staged dependencies -> (None, List.map name dependencies)
    | Dependent dependencies ->
        let rec loop (needs, dependencies) = function
          | dep :: deps ->
              let dep_name =
                match dep with Job j | Optional j | Artifacts j -> name j
              in
              let needs ~optional =
                Gitlab_ci.Types.{job = dep_name; optional} :: needs
              in
              let needs, dependencies =
                match dep with
                | Job _ -> (needs ~optional:false, dependencies)
                | Optional _ -> (needs ~optional:true, dependencies)
                | Artifacts _ ->
                    (needs ~optional:false, dep_name :: dependencies)
              in
              loop (needs, dependencies) deps
          | [] -> (Some (List.rev needs), List.rev dependencies)
        in
        loop ([], []) dependencies
  in
  (* https://docs.gitlab.com/ee/ci/yaml/#needs *)
  (match needs with
  | Some needs when List.length needs > 50 ->
      failwith
        "[job] attempted to add %d [needs] to the job '%s' -- GitLab imposes a \
         limit of 50."
        (List.length needs)
        job_name
  | _ -> ()) ;
  (needs, dependencies)

type git_strategy = Fetch | Clone | No_strategy

let enc_git_strategy = function
  | Fetch -> "fetch"
  | Clone -> "clone"
  | No_strategy -> "none"

let declared_jobs = ref String_map.empty

let get_declared_jobs () = !declared_jobs

(** {1 Validation Helpers} *)

(** Reject an empty [~rules] and any rule whose changeset exceeds GitLab's
    50-entry limit. *)
let validate_rules ~name (rules : Gitlab_ci.Types.job_rule list option) =
  match rules with
  | None -> ()
  | Some [] ->
      failwith
        "In job '%s', ~rules is the empty list. Either specify a non-empty \
         list, or do not specify ~rules."
        name
  | Some rules ->
      Fun.flip List.iter rules @@ fun {changes; _} ->
      let changes_count =
        match changes with None -> 0 | Some list -> List.length list
      in
      if changes_count >= 50 then
        (* See https://docs.gitlab.com/ci/yaml/#ruleschanges *)
        failwith
          "In job '%s', one of the ~rules has more than 50 entries in its \
           changeset. This is not allowed by GitLab."
          name

(** Reject a [~parallel] vector below 2 and an empty [matrix]. *)
let validate_parallel ~name (parallel : Gitlab_ci.Types.parallel option) =
  match parallel with
  | Some (Vector n) when n < 2 ->
      failwith
        "[job] the argument [parallel] must be at least 2 or omitted, in job \
         '%s'."
        name
  | Some (Matrix []) ->
      failwith
        "[job] the argument [matrix] must be at a non empty list of variables, \
         in job '%s'."
        name
  | _ -> ()

(** Reject a [retry:max] outside the 0-2 range allowed by GitLab. *)
let validate_retry ~name retry =
  match retry with
  | Some Gitlab_ci.Types.{max; when_ = _} when max < 0 || max > 2 ->
      failwith
        "Invalid [retry:max] value '%d' for job '%s': must be 0, 1 or 2."
        max
        name
  | _ -> ()

(** Reject specifying both [image] and [template], which would conflict. *)
let validate_template_image ~name template image =
  match (template, image) with
  | Some _, Some _ ->
      failwith
        "[job] cannot specify both [image] and [template] in job '%s' as it \
         would override the image defined in the template."
        name
  | None, _ | _, None -> ()

(** Reject margebot merging a configuration that relies on development
    runners. *)
let validate_margebot ~name tag =
  match
    (Sys.getenv_opt Gitlab_ci.Predefined_vars.(show gitlab_user_login), tag)
  with
  | ( Some "nomadic-margebot",
      ( Runner.Tag.Gcp_dev | Runner.Tag.Gcp_dev_arm64
      | Runner.Tag.Gcp_not_interruptible_dev | Runner.Tag.Gcp_tezt_dev
      | Runner.Tag.Gcp_high_cpu_dev | Runner.Tag.Gcp_very_high_cpu_dev ) ) ->
      failwith
        "[job] Attempting to merge a CI configuration using development \
         runners (job: %s)"
        name
  | _ -> ()

(** Select the runner tag for a job: pick a compatible tag when none is given,
    otherwise check the requested tag is compatible with the constraints. *)
let select_runner_tag ~name ~dev_infra ~arch ~cpu ~storage
    ~(interruptible_runner : bool option) (tag : Runner.Tag.t option) =
  let provider : Runner.Provider.t =
    if dev_infra then Runner.Provider.GCP_dev else Runner.Provider.GCP
  in
  let show show_fun = function
    | None -> "(unspecified)"
    | Some x -> show_fun x
  in
  let provider_string = Runner.Provider.show provider in
  let arch_string = show Runner.Arch.show_uniform arch in
  let cpu_string = show Runner.CPU.show cpu in
  let storage_string = show Runner.Storage.show storage in
  let interruptible_runner_string = show string_of_bool interruptible_runner in
  match tag with
  | None -> (
      match
        Runner.Tag.choose
          ~provider
          ?arch
          ?cpu
          ?storage
          ?interruptible:interruptible_runner
          ()
      with
      | None ->
          failwith
            "job %S: no suitable runner tag found for provider = %s, arch = \
             %s, cpu = %s, storage = %s, interruptible_runner = %s"
            name
            provider_string
            arch_string
            cpu_string
            storage_string
            interruptible_runner_string
      | Some tag -> tag)
  | Some Dynamic ->
      (* Cannot check, assume the user knows what they are doing. *)
      Dynamic
  | Some tag ->
      if
        not
          (Runner.Tag.has
             ~provider
             ?arch
             ?cpu
             ?storage
             ?interruptible:interruptible_runner
             tag)
      then
        failwith
          "job %S: requested tag %s is not compatible with provider = %s, arch \
           = %s, cpu = %s, storage = %s, interruptible_runner = %s"
          name
          (Runner.Tag.show tag)
          provider_string
          arch_string
          cpu_string
          storage_string
          interruptible_runner_string ;
      tag

let job ?(arch : Runner.Arch.t option) ?(after_script = []) ?allow_failure
    ?artifacts ?(before_script = []) ?cache ?id_tokens ?interruptible
    ?(dependencies = Dependent []) ?services ?variables
    ?(rules : Gitlab_ci.Types.job_rule list option)
    ?(timeout = Gitlab_ci.Types.Minutes 60) ?(tag : Runner.Tag.t option)
    ?(cpu : Runner.CPU.t option) ?(storage : Runner.Storage.t option)
    ?interruptible_runner ?git_strategy ?retry ?parallel ?environment
    ?description ?(dev_infra = false) ~__POS__ ?image ?template
    ?(datadog = true) ~stage ~name script : tezos_job =
  declared_jobs := String_map.add name __POS__ !declared_jobs ;
  (* The tezos/tezos CI uses singleton tags for its runners. *)
  let tag : Runner.Tag.t =
    select_runner_tag
      ~name
      ~dev_infra
      ~arch
      ~cpu
      ~storage
      ~interruptible_runner
      tag
  in
  validate_rules ~name rules ;
  let tags = Some [Runner.Tag.show tag] in
  validate_parallel ~name parallel ;
  validate_template_image ~name template image ;
  let needs, dependencies = resolve_dependencies name dependencies in
  let variables =
    match git_strategy with
    | Some strategy ->
        Some
          (("GIT_STRATEGY", enc_git_strategy strategy)
          :: Option.value ~default:[] variables)
    | None -> variables
  in
  validate_retry ~name retry ;
  validate_margebot ~name tag ;
  let job : Gitlab_ci.Types.job =
    {
      name;
      after_script =
        Some
          (if datadog then
             ". ./scripts/ci/datadog_send_job_cache_info.sh 'after'"
             :: after_script
           else after_script);
      allow_failure;
      artifacts;
      (* Sending job-level info to Datadog is done first. This step should never fail, even if [datadog-ci] is not installed in the image running the job. *)
      before_script =
        Some
          (if datadog then
             "SCRIPT_STEP_BEGIN=$(date +%s)"
             :: ". ./scripts/ci/datadog_send_job_info.sh" :: before_script
             @ [". ./scripts/ci/datadog_send_job_cache_info.sh 'before'"]
           else before_script);
      cache;
      id_tokens;
      image;
      interruptible;
      needs;
      (* Note that [dependencies] is always filled, because we want to
         fetch no dependencies by default ([dependencies = Some
         []]), whereas the absence of [dependencies = None] would
         fetch all the dependencies of the preceding jobs. *)
      dependencies = Some dependencies;
      rules;
      script =
        script @ [". ./scripts/ci/datadog_send_job_script_step_time.sh || true"];
      services;
      stage = Some (Stage.name stage);
      variables;
      timeout = Some timeout;
      tags;
      when_ = None;
      coverage = None;
      retry;
      parallel;
      environment;
    }
  in
  {job = Job job; source_position = __POS__; description; stage; template}

(* Convenience retry policies used across job builders. *)
let no_retry = Gitlab_ci.Types.{max = 0; when_ = []}

let retry_twice = Gitlab_ci.Types.{max = 2; when_ = []}

(* Retry policy for Docker-in-Docker jobs: retries on both [Script_failure] and
   [Runner_system_failure] to recover GCP runner preemptions. See the .mli and
   https://gitlab.com/tezos/tezos/-/issues/8351 for the rationale. *)
let dind_retry =
  Gitlab_ci.Types.{max = 2; when_ = [Script_failure; Runner_system_failure]}
