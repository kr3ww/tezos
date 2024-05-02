let ( let* ) = Lwt.bind

let port = 8080

let path = Printf.sprintf "http://localhost:%s/" (string_of_int port)

let make_uri endpoint = Uri.of_string (Filename.concat path endpoint)

let version_file = "version.txt"
