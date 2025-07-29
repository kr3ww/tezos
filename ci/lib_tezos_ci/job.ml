open Stages

type tezos_job = {
  job : Gitlab_ci.Types.generic_job;
  source_position : string * int * int * int;
  description : string option;
  stage : Stage.t;
  template : Gitlab_ci.Types.template option;
  image_builders : tezos_job list;
}

let name_of_generic_job (generic_job : Gitlab_ci.Types.generic_job) =
  match generic_job with Job {name; _} | Trigger_job {name; _} -> name

let name_of_tezos_job tezos_job = name_of_generic_job tezos_job.job

module Dependency = struct
  type dependency =
    | Job of tezos_job
    | Optional of tezos_job
    | Artifacts of tezos_job

  type dependencies = Staged of tezos_job list | Dependent of dependency list

  let dependencies_add_artifact_dependency dependencies tezos_job =
    match dependencies with
    | Staged jobs -> Staged (tezos_job :: jobs)
    | Dependent dependencies -> Dependent (Artifacts tezos_job :: dependencies)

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
          "[job] attempted to add %d [needs] to the job '%s' -- GitLab imposes \
           a limit of 50."
          (List.length needs)
          job_name
    | _ -> ()) ;
    (needs, dependencies)
end

open Dependency
open Runners

let job ?arch ?after_script ?allow_failure ?artifacts ?(before_script = [])
    ?cache ?id_tokens ?interruptible ?(dependencies = Staged [])
    ?(image_dependencies = []) ?services ?variables ?rules
    ?(timeout = Gitlab_ci.Types.Minutes 60) ?tag ?(cpu = Normal)
    ?(storage = Network) ?git_strategy ?coverage ?retry ?parallel ?description
    ?(dev_infra = false) ~__POS__ ?image ?template ~stage ~name script :
    tezos_job =
  (* The tezos/tezos CI uses singleton tags for its runners. *)
  let tag =
    match (arch, tag, cpu, storage) with
    | Some Arm64, _, (High | Very_high), _ ->
        failwith
          "[job] cannot specify both [arch=Arm64] and [cpu=High] or \
           [cpu=Very_high] in job '%s'."
          name
    | Some Arm64, _, _, Network ->
        failwith
          "[job] cannot specify both [arch=Arm64] and [storage=Network] in job \
           '%s'."
          name
    | None, None, Normal, Ramfs ->
        failwith
          "[job] cannot specify both [cpu=Normal] and [storage=Ramfs] in job \
           '%s'."
          name
    | None, _, High, Ramfs | Some _, _, High, Ramfs ->
        failwith
          "[job] cannot specify both [cpu=High] and [storage=Ramfs] in job \
           '%s'."
          name
    | Some _, Some _, High, Network
    | None, Some _, High, Network
    | Some _, None, High, Network
    | None, None, High, Network ->
        if dev_infra then Gcp_high_cpu_dev else Gcp_high_cpu
    | Some _, Some _, Very_high, Network
    | None, Some _, Very_high, Network
    | Some _, None, Very_high, Network
    | None, None, Very_high, Network ->
        if dev_infra then Gcp_very_high_cpu_dev else Gcp_very_high_cpu
    | Some _, Some _, Very_high, Ramfs
    | None, Some _, Very_high, Ramfs
    | Some _, None, Very_high, Ramfs
    | None, None, Very_high, Ramfs ->
        if dev_infra then Gcp_very_high_cpu_ramfs_dev
        else Gcp_very_high_cpu_ramfs
    | Some arch, None, Normal, _ -> (
        match arch with
        | Amd64 -> if dev_infra then Gcp_dev else Gcp
        | Arm64 -> Gcp_arm64)
    | None, Some tag, _, _ -> tag
    | None, None, Normal, Network ->
        (* By default, we assume Amd64 runners as given by the [gcp] tag. *)
        Gcp
    | Some _, Some _, Normal, _ ->
        failwith
          "[job] cannot specify both [arch] and [tags] at the same time in job \
           '%s'."
          name
  in
  if rules = Some [] then
    failwith "The job '%s' cannot have empty [rules]." name ;
  let arch = if Option.is_some arch then arch else arch_of_tag tag in
  (match (image, arch) with
  | Some (Internal {image = Image image_path; _}), None ->
      failwith
        "[job] the job '%s' has tag '%s' whose architecture is not statically \
         known cannot use the image '%s' since it is Internal. Set a static \
         tag or use an external image."
        name
        (string_of_tag tag)
        image_path
  | _ -> ()) ;
  let tags = Some [string_of_tag tag] in
  (match (parallel : Gitlab_ci.Types.parallel option) with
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
  | _ -> ()) ;
  let image_dependencies =
    (match image with
    | Some (Internal image) -> [Internal image]
    | Some (External _) | None -> [])
    @ image_dependencies
  in
  (match (template, image) with
  | Some _, Some _ ->
      failwith
        "[job] cannot specify both [image] and [template] in job '%s' as it \
         would override the image defined in the template."
        name
  | None, _ | _, None -> ()) ;
  let dependencies, image_builders =
    (Fun.flip List.iter image_dependencies @@ function
     | External (Image image_path) ->
         failwith
           "It doesn't make any sense for job %s to depend on the external \
            image %s"
           name
           image_path
     | Internal _ -> ()) ;
    let add_builder (dependencies, image_builders) = function
      | External _ -> (dependencies, image_builders)
      | Internal {builder_amd64; builder_arm64; _} ->
          let builder =
            match (arch, builder_arm64) with
            | Some Amd64, _ -> builder_amd64
            | Some Arm64, Some builder_arm64 -> builder_arm64
            | Some Arm64, None ->
                failwith "requested arm64 image for which there is no builder"
            | None, _ -> failwith "unknown arch"
          in
          let image_builders = builder :: image_builders in
          let dependencies =
            match dependencies with
            | Staged artifact_dependencies ->
                Staged (builder :: artifact_dependencies)
            | Dependent dependencies ->
                Dependent (Artifacts builder :: dependencies)
          in
          (dependencies, image_builders)
    in
    List.fold_left add_builder (dependencies, []) image_dependencies
  in
  let needs, dependencies = resolve_dependencies name dependencies in
  let variables =
    match git_strategy with
    | Some strategy ->
        Some
          (("GIT_STRATEGY", enc_git_strategy strategy)
          :: Option.value ~default:[] variables)
    | None -> variables
  in
  (match retry with
  | Some Gitlab_ci.Types.{max; when_ = _} when max < 0 || max > 2 ->
      failwith
        "Invalid [retry:max] value '%d' for job '%s': must be 0, 1 or 2."
        max
        name
  | _ -> ()) ;
  (match
     (Sys.getenv_opt Gitlab_ci.Predefined_vars.(show gitlab_user_login), tag)
   with
  | ( Some "nomadic-margebot",
      ( Gcp_dev | Gcp_dev_arm64 | Gcp_not_interruptible_dev | Gcp_tezt_dev
      | Gcp_high_cpu_dev | Gcp_very_high_cpu_dev | Gcp_very_high_cpu_ramfs_dev
        ) ) ->
      failwith
        "[job] Attempting to merge a CI configuration using development \
         runners (job: %s)"
        name
  | _ -> ()) ;
  let job : Gitlab_ci.Types.job =
    {
      name;
      after_script;
      allow_failure;
      artifacts;
      (* Sending job-level info to Datadog is done first. This step should never fail, even if [datadog-ci] is not installed in the image running the job. *)
      before_script =
        Some (". ./scripts/ci/datadog_send_job_info.sh" :: before_script);
      cache;
      id_tokens;
      image = Option.map Image.image image;
      interruptible;
      needs;
      (* Note that [dependencies] is always filled, because we want to
         fetch no dependencies by default ([dependencies = Some
         []]), whereas the absence of [dependencies = None] would
         fetch all the dependencies of the preceding jobs. *)
      dependencies = Some dependencies;
      rules;
      script;
      services;
      stage = Some (Stage.name stage);
      variables;
      timeout = Some timeout;
      tags;
      when_ = None;
      coverage;
      retry;
      parallel;
    }
  in
  {
    job = Job job;
    source_position = __POS__;
    description;
    stage;
    image_builders;
    template;
  }
