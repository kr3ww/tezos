(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2026 Functori <contact@functori.com>              *)
(*                                                                           *)
(*****************************************************************************)

(** {1 Low-level: extension registration} *)

(** Logging configuration for the sqlite-zstd Rust library. *)
module Log : sig
  type level = Off | Error | Warn | Info | Debug | Trace

  (** [set_level level] sets the log verbosity for sqlite-zstd,
      unless the [SQLITE_ZSTD_LOG] environment variable is already set
      (in which case this is a no-op).
      Must be called {b before} the first call to {!register} (the Rust
      [env_logger] is initialised once and ignores later changes).
      Default is [Info] when not set. *)
  val set_level : level -> unit
end

(** Register sqlite-zstd extension functions (including
    [zstd_enable_transparent]) on the given SQLite connection. *)
val register : Sqlite3.db -> unit

(** {1 High-level: transparent compression helpers} *)

(** Strategy for choosing compression dictionaries.

    Zstd compression can optionally use a trained dictionary to improve
    compression ratio. The dictionary is trained from sampled rows and
    stored in the database. *)
type dict_chooser =
  | No_dict
      (** Compress without a dictionary. Fastest to start (no training
          phase), slightly lower compression ratio. Can be upgraded to a
          dictionary later by calling {!update_config}. *)
  | Global_dict
      (** Train a single shared dictionary for all rows (key ["a"]).
          Best compression ratio for homogeneous data. The dictionary is
          trained once from sampled rows on the first
          {!incremental_maintenance} call. *)
  | Shared_dict of string
      (** Train a dictionary shared under the given key. Useful when
          multiple columns or tables should share the same dictionary.
          The key is a fixed string (e.g. ["my_group"]). *)
  | Custom_chooser of string
      (** A SQL expression evaluated per row to select which dictionary
          group it belongs to. Each distinct value gets its own dictionary.
          For example, [strftime(created, '%Y-%m')] creates monthly
          dictionaries. The expression must return a string or NULL (NULL
          means "don't compress this row yet"). *)

(** Configuration for transparent compression on a single column. *)
type transparent_config = {
  table : string;  (** Table name. *)
  column : string;  (** Column name. *)
  compression_level : int;
      (** Zstd compression level (1–19). Higher = better ratio but slower
          compression. Decompression speed is unaffected. It is safe to
          change this after the fact — already compressed rows keep their
          original level, new rows use the new level. *)
  dict_chooser : dict_chooser;
      (** Dictionary strategy. It is safe to change this after the fact
          — already compressed rows keep their original dictionary. *)
  incremental_compression_step_bytes : int option;
      (** Approximate number of bytes to compress per chunk before checking
          the time limit. Controls how long the DB lock is held per chunk.
          [None] uses the library default (~1.67 MB, tuned for level 19).
          At lower compression levels, a larger value reduces per-chunk
          overhead. *)
}

(** How long {!incremental_maintenance} should run. *)
type maintenance_duration =
  | Run_to_completion  (** Run until all pending rows are compressed. *)
  | Duration_seconds of float  (** Run for approximately this many seconds. *)

(** Result of {!incremental_maintenance}. *)
type maintenance_result =
  | Done  (** All pending rows have been compressed. *)
  | More_work_remains  (** More rows need compression; call again later. *)

(** [enable_transparent conn config] enables transparent row-level zstd
    compression on [config.table].[config.column].

    This is a {b migration step}: it permanently alters the schema
    (renames the table to [_<table>_zstd], creates a decompressing view
    and INSTEAD OF triggers). Call it once from your migration code, not
    on every connection.

    After the schema migration, the INSERT and UPDATE triggers are
    replaced with versions that compress data inline using
    [zstd_compress_col]. When a trained dictionary exists, it is used
    automatically; otherwise data is stored uncompressed (same as the
    default trigger). This eliminates the need for
    {!incremental_maintenance} once dictionaries are trained. *)
val enable_transparent :
  Sqlite.conn -> transparent_config -> unit tzresult Lwt.t

(** [get_configs conn] returns the list of all columns that have
    transparent compression enabled. *)
val get_configs : Sqlite.conn -> transparent_config list tzresult Lwt.t

(** [get_config conn ~table ~column] retrieves the current transparent
    compression configuration for the given table/column, or [None] if
    compression has not been enabled on that column. *)
val get_config :
  Sqlite.conn ->
  table:string ->
  column:string ->
  transparent_config option tzresult Lwt.t

(** [update_config conn ~table ~column ?compression_level ?dict_chooser
    ?incremental_compression_step_bytes ()]
    updates the compression settings for an already-enabled column.
    Only the provided optional parameters are changed. Already compressed
    rows are not recompressed — the new settings apply to future
    {!incremental_maintenance} runs only. *)
val update_config :
  Sqlite.conn ->
  table:string ->
  column:string ->
  ?compression_level:int ->
  ?dict_chooser:dict_chooser ->
  ?incremental_compression_step_bytes:int ->
  unit ->
  unit tzresult Lwt.t

(** [compression_progress conn ~table ~column] returns a float between
    [0.0] (no rows compressed) and [1.0] (all rows compressed), estimated
    from rowid ranges. Cost: three cheap index seeks, no table scan.
    Returns [0.0] if compression is not enabled on this column. *)
val compression_progress :
  Sqlite.conn -> table:string -> column:string -> float tzresult Lwt.t

(** [db_compression_progress conn] returns the compression progress for
    all enabled columns as an association list [((table, column), progress)].
    Each progress value is between [0.0] and [1.0]. *)
val db_compression_progress :
  Sqlite.conn -> ((string * string) * float) list tzresult Lwt.t

(** [incremental_maintenance conn ~duration ~db_load] compresses pending
    (uncompressed) rows. It never decompresses anything.

    To actually shrink the database file after compression, call
    {!Sqlite.vacuum_self} — otherwise freed pages are kept for reuse by
    SQLite.

    @param duration how long to spend compressing
    @param db_load ratio 0.0–1.0 of time to hold the DB lock
      (1.0 = fastest, monopolises the lock) *)
val incremental_maintenance :
  Sqlite.conn ->
  duration:maintenance_duration ->
  db_load:float ->
  maintenance_result tzresult Lwt.t

(** [has_dict conn ~chooser_key] returns [true] if a trained dictionary
    with the given [chooser_key] exists in [_zstd_dicts]. *)
val has_dict : Sqlite.conn -> chooser_key:string -> bool tzresult Lwt.t

(** [all_dicts_trained conn] returns [true] if all configured compressed columns
    have their dictionaries trained and available. Columns with [No_dict]
    (resp. [Custom_chooser]) are always (resp. never) considered ready. *)
val all_dicts_trained : Sqlite.conn -> bool tzresult Lwt.t
