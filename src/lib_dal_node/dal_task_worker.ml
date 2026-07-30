(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>      *)
(*                                                                           *)
(*****************************************************************************)

(* The single task-worker instance for the whole DAL node.

   [Tezos_bees.Task_worker.Make] keeps the pool state — the lazily-created
   worker, the desired domain count, the started flag — inside the functor
   body. Every application of the functor therefore builds a *separate* pool,
   despite the "shared amongst all components of the same process" wording of
   its interface. Applying it once here and sharing this module is what makes
   the node run one pool instead of one per component, and it gives a single
   place to size that pool at start-up (see [set_desired_domains], called from
   [Daemon.run]).

   Applying the functor again elsewhere in the node would silently add another
   pool of the same size — doubling the number of domains competing for the
   machine — and both pools would register in the hive under the same name,
   so that [Hive.get_error] would report one pool's errors against the other. *)
include
  Tezos_bees.Task_worker.Make
    (Bees_encoding)
    (Stderr_event.Make (Bees_encoding))
