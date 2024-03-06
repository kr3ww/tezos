(* TODO:

   - Something is weird with the event-pipe

   - Some promise associated with a promise are never fulfilled.
*)

open Tezt
open Base

module Path = struct
  (* All paths are given relatively to the Tezos project root. *)

  let project = "devtools" // "DAL"

  let terraform = project // "terraform"

  let terraform_docker_registry = terraform // "docker-registry"

  let terraform_state_bucket = terraform // "state-bucket"

  let terraform_vm = terraform // "vm"

  let docker = project // "docker"

  let zcash_params = "_opam" // "share" // "zcash-params"

  let runners = Filename.get_temp_dir_name () // "tezt-runners"

  let self = "_build" // "default" // project // "octogram" // "main.exe"
end

module Uses = struct
  include Tezt_wrapper.Uses

  let self = make ~tag:"self" ~path:Path.self
end

module Env = struct
  let workspace =
    (* This is a lazy value to be sure that this is evaluated only inside a Tezt test. *)
    Lazy.from_fun @@ fun () ->
    match Sys.getenv_opt "TF_WORKSPACE" with
    | None ->
        Test.fail
          "The environment variable 'TF_WORKSPACE' is not defined. See README \
           for more information why this variable must be defined."
    | Some value -> value

  let ssh_private_key =
    Lazy.from_fun (fun () ->
        let home = Sys.getenv "HOME" in
        let workspace = Lazy.force workspace in
        home // ".ssh" // Format.asprintf "%s-tf" workspace)

  let ssh_public_key =
    Lazy.from_fun (fun () ->
        let ssh_key = Lazy.force ssh_private_key in
        Format.asprintf "%s.pub" ssh_key)

  let dockerfile =
    Lazy.from_fun (fun () ->
        let workspace = Lazy.force workspace in
        Path.docker // Format.asprintf "%s.Dockerfile" workspace)
end

module Cli = struct
  include Cli

  let section =
    Clap.section
      ~description:"All the options related to Octogram script"
      "octogram"

  let localhost =
    Clap.flag
      ~section
      ~set_long:"localhost"
      ~description:"If set, the test is run locally"
      false

  let number_of_machines =
    Clap.optional_int
      ~section
      ~long:"number-of-machines"
      ~description:"Specify the number of machines"
      ()

  let destroy =
    Clap.flag
      ~section
      ~set_long:"destroy"
      ~description:"If set, the machines are destroyed at the end of the test"
      false
end

module GCloud = struct
  let name = "gcloud"

  let color = Log.Color.FG.gray

  let authenticate_docker_hostname hostname =
    Process.run ~name ~color "gcloud" ["auth"; "configure-docker"; hostname]
end

module Terraform = struct
  let color = Log.Color.FG.magenta

  let name = "terraform"

  let chdir path = [Format.asprintf "-chdir=%s" path]

  module Docker_registry = struct
    let init () =
      let* () =
        Process.run
          ~name
          ~color
          "terraform"
          (chdir Path.terraform_docker_registry @ ["init"])
      in
      Process.run
        ~name
        ~color
        "terraform"
        (chdir Path.terraform_docker_registry @ ["refresh"])

    let deploy () =
      Process.run
        ~name
        ~color
        "terraform"
        (chdir Path.terraform_docker_registry @ ["apply"; "--auto-approve"])

    let get_docker_registry () =
      let* output =
        Process.run_and_read_stdout
          ~name
          ~color
          "terraform"
          (chdir Path.terraform_docker_registry @ ["output"; "-json"])
      in
      let json = JSON.parse ~origin:"docker_registry" output in
      let registry_name =
        JSON.(json |-> "docker_registry" |-> "value" |> as_string)
      in
      Lwt.return registry_name

    let get_hostname () =
      let* output =
        Process.run_and_read_stdout
          ~name
          ~color
          "terraform"
          (chdir Path.terraform_docker_registry @ ["output"; "-json"])
      in
      let json = JSON.parse ~origin:"docker_registry_hostname" output in
      let registry_name = JSON.(json |-> "hostname" |-> "value" |> as_string) in
      Lwt.return registry_name
  end

  module VM = struct
    let init () =
      let* () =
        Process.run ~name ~color "terraform" (chdir Path.terraform_vm @ ["init"])
      in
      Process.run
        ~name
        ~color
        "terraform"
        (chdir Path.terraform_vm @ ["refresh"])

    let deploy ~base_port ~ports_per_machine ~number_of_machines =
      let args =
        [
          "--var";
          Format.asprintf "base_port=%d" base_port;
          "--var";
          Format.asprintf "ports_per_machine=%d" ports_per_machine;
          "--var";
          Format.asprintf "number_of_machines=%d" number_of_machines;
        ]
      in
      Process.run
        ~name
        ~color
        "terraform"
        (chdir Path.terraform_vm @ ["apply"; "--auto-approve"] @ args)

    let points () =
      let* output =
        Process.run_and_read_stdout
          ~name
          ~color
          "terraform"
          (chdir Path.terraform_vm @ ["output"; "-json"])
      in
      let json = JSON.parse ~origin:"VM.points" output in
      let addresses =
        JSON.(json |-> "addresses" |-> "value" |> as_list |> List.map as_string)
      in
      Lwt.return addresses

    let destroy () =
      Process.run
        ~name
        ~color
        "terraform"
        (chdir Path.terraform_vm @ ["destroy"; "--auto-approve"])
  end

  module State_bucket = struct
    let init () =
      let* () = Docker_registry.init () in
      let* () =
        Process.run
          ~name
          ~color
          "terraform"
          (chdir Path.terraform_state_bucket @ ["init"])
      in
      Process.run
        ~name
        ~color
        "terraform"
        (chdir Path.terraform_state_bucket @ ["refresh"])

    let deploy () =
      Process.run
        ~name
        ~color
        "terraform"
        (chdir Path.terraform_state_bucket @ ["apply"; "--auto-approve"])
  end
end

module Docker = struct
  let name = "docker"

  let color = Log.Color.FG.green

  let build ?(tag = "latest") dockerfile args =
    let build_args =
      args
      |> List.map (fun (key, value) ->
             ["--build-arg"; Format.asprintf "%s=%s" key value])
      |> List.concat
    in
    let workspace = Lazy.force Env.workspace in
    let tag = ["-t"; Format.asprintf "%s:%s" workspace tag] in
    let args = ["build"; "-f"; dockerfile] @ build_args @ tag @ ["."] in
    Process.run ~name ~color "docker" args

  let tag ?(tag = "latest") docker_registry =
    let workspace = Lazy.force Env.workspace in
    let args =
      [
        "tag";
        Format.asprintf "%s:%s" workspace tag;
        Format.asprintf "%s/%s:%s" docker_registry workspace tag;
      ]
    in
    Process.run ~name ~color "docker" args

  let push ?(tag = "latest") docker_registry =
    let workspace = Lazy.force Env.workspace in
    let args =
      ["push"; Format.asprintf "%s/%s:%s" docker_registry workspace tag]
    in
    Process.run ~name ~color "docker" args

  let _pull ?(tag = "latest") docker_registry =
    let workspace = Lazy.force Env.workspace in
    let args =
      ["pull"; Format.asprintf "%s/%s:%s" docker_registry workspace tag]
    in
    Process.run ~name ~color "docker" args

  let run ?publish_ports image args =
    let publish_ports =
      match publish_ports with
      | None -> []
      | Some (hstart, hstop, rstart, rstop) ->
          ["-p"; Format.asprintf "%s-%s:%s-%s" hstart hstop rstart rstop]
    in
    Process.spawn
      ~name
      ~color
      "docker"
      (["run"] @ publish_ports @ [Format.asprintf "%s" image] @ args)
end

module type DEPLOYEMENT = sig
  type t

  val init : unit -> unit Lwt.t

  val deploy :
    ?base_port:int ->
    ?ports_per_machine:int ->
    number_of_machines:int ->
    unit ->
    t Lwt.t

  val get_points : t -> (string * int) list Lwt.t

  val next_port : t -> string * int -> int

  val terminate : t -> unit Lwt.t
end

module Agent = struct
  type t = {
    name : string;
    point : string * int;
    uses : Tezt_wrapper.Uses.t list;
    runner : Runner.t;
  }

  let make ?(ssh_user = "root") ?(uses = [])
      ~point:((address, ssh_port) as point) name =
    let ssh_id = Lazy.force Env.ssh_private_key in
    let runner = Runner.create ~ssh_user ~ssh_id ~ssh_port ~address () in
    {point; uses; runner; name}

  let copy runner ~source ~dest =
    let open Runner in
    let identity =
      Option.fold ~none:[] ~some:(fun i -> ["-i"; i]) runner.ssh_id
    in
    let port =
      Option.fold
        ~none:[]
        ~some:(fun p -> ["-P"; Format.sprintf "%d" p])
        runner.ssh_port
    in
    let dest =
      Format.sprintf
        "%s%s:%s"
        (Option.fold
           ~none:""
           ~some:(fun u -> Format.sprintf "%s@" u)
           runner.ssh_user)
        runner.address
        dest
    in
    Process.run "scp" (["-O"] @ identity @ port @ [source] @ [dest])

  let runner_path binary = Path.runners // binary

  let run {runner; uses; _} =
    let* () =
      List.map
        (fun use ->
          let source = Uses.path use in
          let binary = Filename.basename source in
          let dest = runner_path binary in
          let* () =
            let cmd =
              Runner.Shell.cmd [] "mkdir" ["-p"; Filename.dirname dest]
            in
            let cmd, args = Runner.wrap_with_ssh runner cmd in
            Process.run cmd args
          in
          copy runner ~source ~dest)
        uses
      |> Lwt.join
      (* TODO: No idea why the promise is never fulfilled here. I
         think there is a bug somewhere but not clear where. *)
      |>
      fun promise -> Lwt.choose [promise; Lwt_unix.sleep 10.]
    in
    Lwt.return_unit
end

module Remote : DEPLOYEMENT = struct
  type t = {
    base_port : int;
    ports_per_machine : int;
    next_port : (string * int, int) Hashtbl.t;
  }

  let init () =
    let* () = Terraform.Docker_registry.init () in
    let* () = Terraform.VM.init () in
    unit

  let get_points base_port =
    let* addresses = Terraform.VM.points () in
    List.map (fun address -> (address, base_port)) addresses |> Lwt.return

  let deploy ?(base_port = 30_000) ?(ports_per_machine = 50) ~number_of_machines
      () =
    let* () =
      Terraform.VM.deploy ~base_port ~ports_per_machine ~number_of_machines
    in
    let* () = Lwt_unix.sleep 5. in
    let next_port = Hashtbl.create number_of_machines in
    let* points = get_points base_port in
    List.iter
      (fun point -> Hashtbl.replace next_port point (base_port + 1))
      points ;
    Lwt.return {base_port; ports_per_machine; next_port}

  let get_points t = get_points t.base_port

  let next_port t point =
    let port = Hashtbl.find t.next_port point in
    Hashtbl.replace t.next_port point (port + 1) ;
    port

  let terminate _t =
    if Cli.destroy then Terraform.VM.destroy () else Lwt.return_unit
end

module Localhost : DEPLOYEMENT = struct
  type t = {
    number_of_machines : int;
    processes : Process.t list;
    base_port : int;
    ports_per_machine : int;
    next_port : (string * int, int) Hashtbl.t;
  }

  let init () = Terraform.Docker_registry.init ()

  let deploy ?(base_port = 30_000) ?(ports_per_machine = 50) ~number_of_machines
      () =
    let* docker_registry = Terraform.Docker_registry.get_docker_registry () in
    let workspace = Lazy.force Env.workspace in
    let image_name =
      Format.asprintf "%s/%s:%s" docker_registry workspace "latest"
    in
    let processes =
      Seq.ints 0
      |> Seq.take number_of_machines
      |> Seq.map (fun i ->
             let start = base_port + (i * ports_per_machine) |> string_of_int in
             let stop =
               base_port + ((i + 1) * ports_per_machine) - 1 |> string_of_int
             in
             let publish_ports = (start, stop, start, stop) in
             Docker.run ~publish_ports image_name ["-D"; "-p"; start; "-e"])
      |> List.of_seq
    in
    (* We need to wait a little the machine is up. There might be more
       robusts way to do that, but this should be enough for the
       moment. *)
    let* () = Lwt_unix.sleep 2. in
    let next_port = Hashtbl.create number_of_machines in
    Seq.ints 0
    |> Seq.take number_of_machines
    |> Seq.iter (fun i ->
           let port = base_port + (i * ports_per_machine) in
           Hashtbl.replace next_port ("localhost", port) (port + 1)) ;
    Lwt.return
      {number_of_machines; processes; base_port; ports_per_machine; next_port}

  let get_points {number_of_machines; base_port; ports_per_machine; _} =
    Seq.ints 0
    |> Seq.take number_of_machines
    |> Seq.map (fun i ->
           let port = base_port + (i * ports_per_machine) in
           ("localhost", port))
    |> List.of_seq |> Lwt.return

  let next_port t point =
    let port = Hashtbl.find t.next_port point in
    Hashtbl.replace t.next_port point (port + 1) ;
    port

  let terminate t =
    List.iter Process.terminate t.processes ;
    Lwt.return_unit
end

module Orchestrator = struct
  let run (module D : DEPLOYEMENT) =
    let* () = Terraform.Docker_registry.init () in
    let* _docker_registry = Terraform.Docker_registry.get_docker_registry () in
    let* () = D.init () in
    let number_of_machines = Option.value Cli.number_of_machines ~default:2 in
    let* t = D.deploy ~number_of_machines () in
    let* points = D.get_points t in
    let agents =
      List.mapi
        (fun i point ->
          Agent.make
            ~uses:[Uses.octez_node; Uses.self]
            ~point
            ("node" ^ string_of_int i))
        points
    in
    let* () = List.map (fun agent -> Agent.run agent) agents |> Lwt.join in
    let agent = List.hd agents in
    Log.info "A" ;
    let net_port = D.next_port t agent.point in
    Log.info "B" ;
    let rpc_port = D.next_port t agent.point in
    Log.info "C" ;
    let* node =
      Tezt_tezos.Node.init
        ~path:(Agent.runner_path (Uses.path Uses.octez_node))
        ~runner:agent.runner
        ~net_port
        ~rpc_port
        [Synchronisation_threshold 0]
    in
    Tezt_tezos.Node.log_events node ;
    let* () = Lwt_unix.sleep 60. in
    let* () = D.terminate t in
    unit

  let register () =
    let (module D : DEPLOYEMENT) =
      if Cli.localhost then (module Localhost) else (module Remote)
    in
    Test.register
      ~__FILE__
      ~title:"orchestrator"
      ~tags:["octogram"; "orchestrator"]
    @@ fun () -> run (module D)
end

module Jobs = struct
  let docker_push () =
    Test.register ~__FILE__ ~title:"docker push image" ~tags:["docker"; "push"]
    @@ fun () ->
    let workspace = Lazy.force Env.workspace in
    Log.info "Workspace found with value: %s" workspace ;
    let ssh_public_key = Lazy.force Env.ssh_public_key in
    Log.info "Checking the existence of ssh public key '%s'..." ssh_public_key ;
    let* ssh_public_key =
      let ssh_public_key_file = Lazy.force Env.ssh_public_key in
      if not (Sys.file_exists ssh_public_key_file) then
        Test.fail
          "Could not find SSH key named %s. See READNE for more information \
           why this ssh key is necessary."
          ssh_public_key
      else Process.run_and_read_stdout ~name:"cat" "cat" [ssh_public_key_file]
    in
    Log.info
      "Checking the existence of the docker file %s.Dockerfile..."
      workspace ;
    let dockerfile = Lazy.force Env.dockerfile in
    if not (Sys.file_exists dockerfile) then
      Test.fail
        "Could not find the dockerfile %s. See README for more information why \
         this dockerfile is necessary."
        dockerfile ;
    Log.info "Checking the existence of the zcash parameters..." ;
    if not (Sys.file_exists Path.zcash_params) then
      Test.fail
        "Could not find the zcash parameters in %s. See READEM for more \
         information why such files are necessary."
        Path.zcash_params ;
    Log.info "Initializing terraform docker state..." ;
    let* () = Terraform.Docker_registry.init () in
    Log.info "Fetching or creating the remote docker registry..." ;
    let* hostname = Terraform.Docker_registry.get_hostname () in
    let* docker_registry = Terraform.Docker_registry.get_docker_registry () in
    Log.info "Authenticate docker hostname..." ;
    let* () = GCloud.authenticate_docker_hostname hostname in
    let args =
      [
        ("SSH_PUBLIC_KEY", ssh_public_key);
        ("ZCASH_PARAMS_PATH", Path.zcash_params);
      ]
    in
    Log.info "Building image from %s.Dockerfile..." workspace ;
    let* () = Docker.build dockerfile args in
    Log.info "Tag the image..." ;
    let* () = Docker.tag docker_registry in
    Log.info "Push the image..." ;
    let* () = Docker.push docker_registry in
    unit

  let deploy_docker_registry () =
    Test.register
      ~__FILE__
      ~title:"Deploy docker registry"
      ~tags:["docker"; "registry"; "deploy"]
    @@ fun () ->
    let workspace = Lazy.force Env.workspace in
    Log.info "Workspace found with value: %s" workspace ;
    let* () = Terraform.Docker_registry.init () in
    Terraform.Docker_registry.deploy ()

  let deploy_terraform_state_bucket () =
    Test.register
      ~__FILE__
      ~title:"Deploy terraform state bucket"
      ~tags:["terraform"; "state"; "bucket"; "deploy"]
    @@ fun () ->
    let workspace = Lazy.force Env.workspace in
    Log.info "Workspace found with value: %s" workspace ;
    let* () = Terraform.State_bucket.init () in
    Terraform.State_bucket.deploy ()

  let destroy_vms () =
    Test.register
      ~__FILE__
      ~title:"Destroy terraform VMs"
      ~tags:["terraform"; "destroy"; "vm"]
    @@ fun () ->
    let workspace = Lazy.force Env.workspace in
    Log.info "Workspace found with value: %s" workspace ;
    Terraform.VM.destroy ()

  let register () =
    docker_push () ;
    deploy_docker_registry () ;
    deploy_terraform_state_bucket () ;
    destroy_vms ()
end

let () =
  Orchestrator.register () ;
  Jobs.register () ;
  Test.run ()
