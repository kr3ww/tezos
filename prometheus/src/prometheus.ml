open! Astring
open! Asetmap

module type NAME_SPEC = sig
  val valid : Re.re
end

module type NAME = sig
  type t = private string

  val v : string -> t

  val pp : Format.formatter -> t -> unit

  val compare : t -> t -> int
end

module Name (N : NAME_SPEC) : NAME = struct
  type t = string

  let v name =
    if not (Re.execp N.valid name) then
      failwith (Format.asprintf "Invalid name %S" name) ;
    name

  let compare = String.compare

  let pp = Format.pp_print_string
end

let alphabet = Re.(alt [rg 'a' 'z'; rg 'A' 'Z'])

module LabelName = struct
  (* "^[a-zA-Z_][a-zA-Z0-9_]*$" *)
  let start = Re.alt [alphabet; Re.char '_']

  let rest = Re.alt [start; Re.digit]

  include Name (struct
    let valid = Re.compile @@ Re.seq [Re.bos; start; Re.rep rest; Re.eos]
  end)
end

module MetricName = struct
  (* "^[a-zA-Z_:][a-zA-Z0-9_:]*$"  *)
  let start = Re.alt [LabelName.start; Re.char ':']

  let rest = Re.alt [start; Re.digit]

  include Name (struct
    let valid = Re.compile @@ Re.seq [Re.bos; start; Re.rep rest; Re.eos]
  end)
end

type metric_type = Counter | Gauge | Summary | Histogram

module LabelSet = struct
  type t = string list

  let compare (a : t) (b : t) = compare a b
end

module LabelSetMap = Map.Make (LabelSet)

module MetricInfo = struct
  type t = {
    name : MetricName.t;
    metric_type : metric_type;
    help : string;
    label_names : LabelName.t list;
  }

  let pp_opt () = function None -> "" | Some v -> v ^ "_"

  let v ~help ?(label_names = []) ~metric_type ?namespace ?subsystem name =
    let name = Printf.sprintf "%a%a%s" pp_opt namespace pp_opt subsystem name in
    {name = MetricName.v name; metric_type; help; label_names}

  let compare a b = MetricName.compare a.name b.name
end

module MetricFamilyMap = Map.Make (MetricInfo)

module Sample_set = struct
  type sample = {
    ext : string;
    value : float;
    bucket : (LabelName.t * float) option;
  }

  type t = sample list

  let sample ?(ext = "") ?bucket value = {ext; value; bucket}
end

module CollectorRegistry = struct
  type t = {
    mutable metrics : (unit -> Sample_set.t LabelSetMap.t) MetricFamilyMap.t;
    mutable metrics_lwt :
      (unit -> Sample_set.t LabelSetMap.t Lwt.t) MetricFamilyMap.t;
    mutable pre_collect : (unit -> unit) list;
    mutable pre_collect_lwt : (unit -> unit Lwt.t) list;
  }

  type snapshot = Sample_set.t LabelSetMap.t MetricFamilyMap.t

  let create () =
    {
      metrics = MetricFamilyMap.empty;
      metrics_lwt = MetricFamilyMap.empty;
      pre_collect = [];
      pre_collect_lwt = [];
    }

  let default = create ()

  let register_pre_collect t f = t.pre_collect <- f :: t.pre_collect

  let register_pre_collect_lwt t f = t.pre_collect_lwt <- f :: t.pre_collect_lwt

  let ensure_not_registered t info =
    if
      MetricFamilyMap.mem info t.metrics
      || MetricFamilyMap.mem info t.metrics_lwt
    then
      failwith
        (Format.asprintf
           "%a already registered"
           MetricName.pp
           info.MetricInfo.name)

  let register t info collector =
    ensure_not_registered t info ;
    t.metrics <- MetricFamilyMap.add info collector t.metrics

  let register_lwt t info collector =
    ensure_not_registered t info ;
    t.metrics_lwt <- MetricFamilyMap.add info collector t.metrics_lwt

  open Lwt.Infix

  let map_p m =
    MetricFamilyMap.fold (fun k f acc -> (k, f ()) :: acc) m []
    |> Lwt_list.fold_left_s
         (fun acc (k, v) -> v >|= fun v -> MetricFamilyMap.add k v acc)
         MetricFamilyMap.empty

  let collect t =
    List.iter (fun f -> f ()) t.pre_collect ;
    Lwt_list.iter_p (fun f -> f ()) t.pre_collect_lwt >>= fun () ->
    let metrics = MetricFamilyMap.map (fun f -> f ()) t.metrics in
    map_p t.metrics_lwt >|= fun metrics_lwt ->
    MetricFamilyMap.merge
      (fun _ v1 v2 -> match v1 with Some v1 -> Some v1 | None -> v2)
      metrics
      metrics_lwt
end

module type METRIC = sig
  type family

  type t

  val v_labels :
    label_names:string list ->
    ?registry:CollectorRegistry.t ->
    help:string ->
    ?namespace:string ->
    ?subsystem:string ->
    string ->
    family

  val labels : family -> string list -> t

  val v_label :
    label_name:string ->
    ?registry:CollectorRegistry.t ->
    help:string ->
    ?namespace:string ->
    ?subsystem:string ->
    string ->
    string ->
    t

  val v :
    ?registry:CollectorRegistry.t ->
    help:string ->
    ?namespace:string ->
    ?subsystem:string ->
    string ->
    t

  val clear : family -> unit

  val clear_specific : family -> string list -> unit
end

module type CHILD = sig
  type t

  val create : unit -> t

  val values : t -> Sample_set.t

  val metric_type : metric_type

  val validate_label : string -> unit
end

module Metric (Child : CHILD) : sig
  include METRIC with type t = Child.t
end = struct
  type family = {
    metric : MetricInfo.t;
    mutable children : Child.t LabelSetMap.t;
  }

  type t = Child.t

  let collect t = LabelSetMap.map Child.values t.children

  let v_labels ~label_names ?(registry = CollectorRegistry.default) ~help
      ?namespace ?subsystem name =
    List.iter Child.validate_label label_names ;
    let label_names = List.map LabelName.v label_names in
    let metric =
      MetricInfo.v
        ~metric_type:Child.metric_type
        ~help
        ~label_names
        ?namespace
        ?subsystem
        name
    in
    let t = {metric; children = LabelSetMap.empty} in
    CollectorRegistry.register registry metric (fun () -> collect t) ;
    t

  let labels t label_values =
    assert (
      List.length t.metric.MetricInfo.label_names = List.length label_values) ;
    match LabelSetMap.find label_values t.children with
    | Some child -> child
    | None ->
        let child = Child.create () in
        t.children <- LabelSetMap.add label_values child t.children ;
        child

  let v_label ~label_name ?registry ~help ?namespace ?subsystem name =
    let family =
      v_labels
        ~label_names:[label_name]
        ?registry
        ~help
        ?namespace
        ?subsystem
        name
    in
    fun x -> labels family [x]

  let v ?registry ~help ?namespace ?subsystem name =
    let family =
      v_labels ~help ?registry ?namespace ?subsystem name ~label_names:[]
    in
    labels family []

  let clear t = t.children <- LabelSetMap.empty

  let clear_specific t labels =
    t.children <- LabelSetMap.remove labels t.children
end

module Counter = struct
  include Metric (struct
    type t = float ref

    let create () = ref 0.0

    let values t = [Sample_set.sample !t]

    let metric_type = Counter

    let validate_label _ = ()
  end)

  let inc_one t = t := !t +. 1.0

  let inc t v =
    assert (v >= 0.0) ;
    t := !t +. v

  let set t v =
    assert (v >= !t) ;
    t := v
end

module Gauge = struct
  include Metric (struct
    type t = float ref

    let create () = ref 0.0

    let values t = [Sample_set.sample !t]

    let metric_type = Gauge

    let validate_label _ = ()
  end)

  let read t = !t

  let inc t v = t := !t +. v

  let inc_one t = inc t 1.0

  let dec t x = inc t (-.x)

  let dec_one t = dec t 1.0

  let set t v = t := v

  let track_inprogress t fn =
    inc_one t ;
    Lwt.finalize fn (fun () ->
        dec_one t ;
        Lwt.return_unit)

  let time t gettimeofday fn =
    let start = gettimeofday () in
    Lwt.finalize fn (fun () ->
        let finish = gettimeofday () in
        inc t (finish -. start) ;
        Lwt.return_unit)
end

module Summary = struct
  module Child = struct
    type t = {mutable count : float; mutable sum : float}

    let create () = {count = 0.0; sum = 0.0}

    let values t =
      [
        Sample_set.sample ~ext:"_sum" t.sum;
        Sample_set.sample ~ext:"_count" t.count;
      ]

    let metric_type = Summary

    let validate_label = function
      | "quantile" -> failwith "Can't use special label 'quantile' in summary"
      | _ -> ()
  end

  include Metric (Child)

  let observe ?(n = 1.0) t v =
    let open Child in
    t.count <- t.count +. n ;
    t.sum <- t.sum +. v

  let time t gettimeofday fn =
    let start = gettimeofday () in
    Lwt.finalize fn (fun () ->
        let finish = gettimeofday () in
        observe t (finish -. start) ;
        Lwt.return_unit)
end

module Histogram_spec = struct
  type t = float array (* Upper bounds *)

  let make at_index_f count =
    let real_at_index i = if i >= count then infinity else at_index_f i in
    Array.init (count + 1) real_at_index

  let of_linear start interval count =
    let at_index i =
      let f = float_of_int i in
      start +. (interval *. f)
    in
    make at_index count

  let of_exponential start factor count =
    let at_index i =
      let multiplier = factor ** float_of_int i in
      start *. multiplier
    in
    make at_index count

  let of_list lst =
    let length = List.length lst in
    make (List.nth lst) length

  (* The index at which to record a value [v]. *)
  let index t v =
    let rec aux index = if v <= t.(index) then index else aux (index + 1) in
    aux 0
end

module type BUCKETS = sig
  val spec : Histogram_spec.t
end

module type HISTOGRAM = sig
  include METRIC

  val observe : t -> float -> unit

  val time : t -> (unit -> float) -> (unit -> 'a Lwt.t) -> 'a Lwt.t
end

let bucket_label = LabelName.v "le"

module Histogram (Buckets : BUCKETS) = struct
  module Child = struct
    type t = {
      upper_bounds : Histogram_spec.t;
      counts : float array;
      mutable sum : float;
    }

    let create () =
      let count = Array.length Buckets.spec in
      let counts = Array.make count 0. in
      {upper_bounds = Buckets.spec; counts; sum = 0.}

    let values t =
      let count = Array.length t.counts in
      let rec fold val_acc acc index =
        if index = count then
          Sample_set.sample ~ext:"_sum" t.sum
          :: Sample_set.sample ~ext:"_count" val_acc
          :: acc
        else
          let val_acc = t.counts.(index) +. val_acc in
          let bucket = (bucket_label, t.upper_bounds.(index)) in
          let acc = Sample_set.sample ~ext:"_bucket" val_acc ~bucket :: acc in
          fold val_acc acc (index + 1)
      in
      fold 0. [] 0

    let metric_type = Histogram

    let validate_label = function
      | "le" -> failwith "Can't use special label 'le' in histogram"
      | _ -> ()
  end

  include Metric (Child)

  let observe t v =
    let open Child in
    let index = Histogram_spec.index t.upper_bounds v in
    t.counts.(index) <- t.counts.(index) +. 1. ;
    t.sum <- t.sum +. v

  let time t gettimeofday fn =
    let start = gettimeofday () in
    Lwt.finalize fn (fun () ->
        let finish = gettimeofday () in
        observe t (finish -. start) ;
        Lwt.return_unit)
end

module DefaultHistogram = Histogram (struct
  let spec =
    Histogram_spec.of_list
      [
        0.005;
        0.01;
        0.025;
        0.05;
        0.075;
        0.1;
        0.25;
        0.5;
        0.75;
        1.;
        2.5;
        5.;
        7.5;
        10.;
      ]
end)

module MonitoringHelper = struct
  module type MONITORED_MAP = sig
    include Stdlib.Map.S

    include Stdlib.Map.S

    val empty : namespace:string -> subsystem:string -> string -> 'a t

    val singleton :
      key -> 'a -> namespace:string -> subsystem:string -> string -> 'a t

    val of_seq :
      (key * 'a) Seq.t -> namespace:string -> subsystem:string -> string -> 'a t

    val of_list :
      (key * 'a) list -> namespace:string -> subsystem:string -> string -> 'a t
  end

  module MonitoredMap (M : Stdlib.Map.S) : MONITORED_MAP with type key = M.key =
  struct
    type key = M.key

    type 'a t = {map : 'a M.t; metric : Gauge.t}

    let update_metric t = Gauge.set t.metric (float_of_int (M.cardinal t.map))

    let metric ~namespace ~subsystem metric_name =
      Gauge.v
        ~help:"Number of elements in the map"
        ~namespace
        ~subsystem
        metric_name

    let empty ~namespace ~subsystem metric_name =
      let t =
        {map = M.empty; metric = metric ~namespace ~subsystem metric_name}
      in
      update_metric t ;
      t

    let is_empty t = M.is_empty t.map

    let mem key t = M.mem key t.map

    let add key value t =
      let map = M.add key value t.map in
      let t' = {t with map} in
      update_metric t' ;
      t'

    let update key f t =
      let map = M.update key f t.map in
      let t' = {t with map} in
      update_metric t' ;
      t'

    let singleton key value ~namespace ~subsystem metric_name =
      let t =
        {
          map = M.singleton key value;
          metric = metric ~namespace ~subsystem metric_name;
        }
      in
      update_metric t ;
      t

    let remove key t =
      let map = M.remove key t.map in
      let t' = {t with map} in
      update_metric t' ;
      t'

    let merge f t1 t2 =
      let map = M.merge f t1.map t2.map in
      let t' = {t1 with map} in
      update_metric t' ;
      t'

    let union f t1 t2 =
      let map = M.union f t1.map t2.map in
      let t' = {t1 with map} in
      update_metric t' ;
      t'

    let compare cmp t1 t2 = M.compare cmp t1.map t2.map

    let equal eq t1 t2 = M.equal eq t1.map t2.map

    let iter f t = M.iter f t.map

    let fold f t acc = M.fold f t.map acc

    let for_all p t = M.for_all p t.map

    let exists p t = M.exists p t.map

    let filter f t =
      let map = M.filter f t.map in
      let t' = {t with map} in
      update_metric t' ;
      t'

    let filter_map f t =
      let map = M.filter_map f t.map in
      let t' = {t with map} in
      update_metric t' ;
      t'

    let partition f t =
      let map1, map2 = M.partition f t.map in
      let t1 = {t with map = map1} in
      let t2 = {t with map = map2} in
      update_metric t1 ;
      update_metric t2 ;
      (t1, t2)

    let cardinal t = M.cardinal t.map

    let bindings t = M.bindings t.map

    let min_binding t = M.min_binding t.map

    let min_binding_opt t = M.min_binding_opt t.map

    let max_binding t = M.max_binding t.map

    let max_binding_opt t = M.max_binding_opt t.map

    let choose t = M.choose t.map

    let choose_opt t = M.choose_opt t.map

    let split key t =
      let l, data, r = M.split key t.map in
      let tl = {t with map = l} in
      let tr = {t with map = r} in
      update_metric tl ;
      update_metric tr ;
      (tl, data, tr)

    let find key t = M.find key t.map

    let find_opt key t = M.find_opt key t.map

    let find_first f t = M.find_first f t.map

    let find_first_opt f t = M.find_first_opt f t.map

    let find_last f t = M.find_last f t.map

    let find_last_opt f t = M.find_last_opt f t.map

    let map f t =
      let map = M.map f t.map in
      {t with map}

    let mapi f t =
      let map = M.mapi f t.map in
      {t with map}

    let to_seq t = M.to_seq t.map

    let to_rev_seq t = M.to_rev_seq t.map

    let to_seq_from key t = M.to_seq_from key t.map

    let add_seq seq t =
      let map = M.add_seq seq t.map in
      let t' = {t with map} in
      update_metric t' ;
      t'

    let of_seq seq ~namespace ~subsystem metric_name =
      let map = M.of_seq seq in
      let t = {map; metric = metric ~namespace ~subsystem metric_name} in
      update_metric t ;
      t

    let add_to_list key value t =
      let map = M.add_to_list key value t.map in
      let t' = {t with map} in
      update_metric t' ;
      t'

    let to_list t = M.to_list t.map

    let of_list lst ~namespace ~subsystem metric_name =
      let map = M.of_list lst in
      let t = {map; metric = metric ~namespace ~subsystem metric_name} in
      update_metric t ;
      t
  end

  module type MONITORED_SET = sig
    include Stdlib.Set.S

    include Stdlib.Set.S

    val empty : namespace:string -> subsystem:string -> string -> t

    val singleton : elt -> namespace:string -> subsystem:string -> string -> t

    val of_seq :
      elt Seq.t -> namespace:string -> subsystem:string -> string -> t

    val of_list :
      elt list -> namespace:string -> subsystem:string -> string -> t
  end

  module MonitoredSet (S : Stdlib.Set.S) : MONITORED_SET with type elt = S.elt =
  struct
    type elt = S.elt

    type t = {set : S.t; metric : Gauge.t}

    let update_metric t = Gauge.set t.metric (float_of_int (S.cardinal t.set))

    let metric ~namespace ~subsystem metric_name =
      Gauge.v
        ~help:"Number of elements in the set"
        ~namespace
        ~subsystem
        metric_name

    let empty ~namespace ~subsystem metric_name =
      let t =
        {set = S.empty; metric = metric ~namespace ~subsystem metric_name}
      in
      update_metric t ;
      t

    let is_empty t = S.is_empty t.set

    let mem x t = S.mem x t.set

    let add x t =
      let set = S.add x t.set in
      let t' = {t with set} in
      update_metric t' ;
      t'

    let singleton x ~namespace ~subsystem metric_name =
      let t =
        {set = S.singleton x; metric = metric ~namespace ~subsystem metric_name}
      in
      update_metric t ;
      t

    let remove x t =
      let set = S.remove x t.set in
      let t' = {t with set} in
      update_metric t' ;
      t'

    let union t1 t2 =
      let set = S.union t1.set t2.set in
      let t' = {t1 with set} in
      update_metric t' ;
      t'

    let inter t1 t2 =
      let set = S.inter t1.set t2.set in
      let t' = {t1 with set} in
      update_metric t' ;
      t'

    let disjoint t1 t2 = S.disjoint t1.set t2.set

    let diff t1 t2 =
      let set = S.diff t1.set t2.set in
      let t' = {t1 with set} in
      update_metric t' ;
      t'

    let compare t1 t2 = S.compare t1.set t2.set

    let equal t1 t2 = S.equal t1.set t2.set

    let subset t1 t2 = S.subset t1.set t2.set

    let iter f t = S.iter f t.set

    let map f t =
      let set = S.map f t.set in
      {t with set}

    let fold f t acc = S.fold f t.set acc

    let for_all p t = S.for_all p t.set

    let exists p t = S.exists p t.set

    let filter p t =
      let set = S.filter p t.set in
      let t' = {t with set} in
      update_metric t' ;
      t'

    let filter_map f t =
      let set = S.filter_map f t.set in
      let t' = {t with set} in
      update_metric t' ;
      t'

    let partition p t =
      let s1, s2 = S.partition p t.set in
      let t1 = {t with set = s1} in
      let t2 = {t with set = s2} in
      update_metric t1 ;
      update_metric t2 ;
      (t1, t2)

    let cardinal t = S.cardinal t.set

    let elements t = S.elements t.set

    let min_elt t = S.min_elt t.set

    let min_elt_opt t = S.min_elt_opt t.set

    let max_elt t = S.max_elt t.set

    let max_elt_opt t = S.max_elt_opt t.set

    let choose t = S.choose t.set

    let choose_opt t = S.choose_opt t.set

    let split x t =
      let l, present, r = S.split x t.set in
      ({t with set = l}, present, {t with set = r})

    let find x t = S.find x t.set

    let find_opt x t = S.find_opt x t.set

    let find_first p t = S.find_first p t.set

    let find_first_opt p t = S.find_first_opt p t.set

    let find_last p t = S.find_last p t.set

    let find_last_opt p t = S.find_last_opt p t.set

    let of_list lst ~namespace ~subsystem metric_name =
      let set = S.of_list lst in
      let t = {set; metric = metric ~namespace ~subsystem metric_name} in
      update_metric t ;
      t

    let to_list t = S.to_list t.set

    let to_seq_from x t = S.to_seq_from x t.set

    let to_seq t = S.to_seq t.set

    let to_rev_seq t = S.to_rev_seq t.set

    let add_seq seq t =
      let set = S.add_seq seq t.set in
      let t' = {t with set} in
      update_metric t' ;
      t'

    let of_seq seq ~namespace ~subsystem metric_name =
      let set = S.of_seq seq in
      let t = {set; metric = metric ~namespace ~subsystem metric_name} in
      update_metric t ;
      t
  end
end
