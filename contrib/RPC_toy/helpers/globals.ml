let ( let* ) = Lwt.bind

let port = 8080

let path = Printf.sprintf "http://localhost:%s/" (string_of_int port)
