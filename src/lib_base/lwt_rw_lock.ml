type 'a t = {
  mutex : Lwt_mutex.t;
  cond : unit Lwt_condition.t;
  mutable readers : int;
  mutable writer_waiting : bool;
  mutable writer_active : bool;
  mutable value : 'a;
}

let create value =
  {
    mutex = Lwt_mutex.create ();
    cond = Lwt_condition.create ();
    readers = 0;
    writer_waiting = false;
    writer_active = false;
    value;
  }

let reader_enter lock =
  let open Lwt.Syntax in
  Lwt_mutex.with_lock lock.mutex (fun () ->
      let rec wait () =
        if lock.writer_waiting || lock.writer_active then
          let* l = Lwt_condition.wait ~mutex:lock.mutex lock.cond in
          wait l
        else (
          lock.readers <- lock.readers + 1 ;
          Lwt.return_unit)
      in
      wait ())

let reader_exit lock =
  Lwt_mutex.with_lock lock.mutex (fun () ->
      lock.readers <- lock.readers - 1 ;
      if lock.readers = 0 && lock.writer_waiting then
        Lwt_condition.broadcast lock.cond () ;
      Lwt.return_unit)

let writer_enter lock =
  let open Lwt.Syntax in
  Lwt_mutex.with_lock lock.mutex (fun () ->
      let rec wait () =
        if lock.readers = 0 && not lock.writer_active then (
          lock.writer_active <- true ;
          Lwt.return_unit)
        else (
          lock.writer_waiting <- true ;
          let* l = Lwt_condition.wait ~mutex:lock.mutex lock.cond in
          wait l)
      in
      wait ())

let writer_exit lock =
  Lwt_mutex.with_lock lock.mutex (fun () ->
      lock.writer_waiting <- false ;
      lock.writer_active <- false ;
      Lwt_condition.broadcast lock.cond () ;
      Lwt.return_unit)

let acquire lock k =
  let open Lwt.Syntax in
  let* () = reader_enter lock in
  Lwt.finalize (fun () -> k lock.value) (fun () -> reader_exit lock)

let write lock k =
  let open Lwt.Syntax in
  let* () = writer_enter lock in
  Lwt.finalize
    (fun () ->
      let* val' = k lock.value in
      lock.value <- val' ;
      Lwt.return ())
    (fun () -> writer_exit lock)
