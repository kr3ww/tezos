type t = Time.Protocol.t

let to_le_bytes timestamp =
  let seconds = Time.Protocol.to_seconds timestamp in
  let buffer = Bytes.make 8 '\000' in
  Bytes.set_int64_le buffer 0 seconds ;
  buffer

let of_le_bytes bytes =
  let timestamp_64 = Bytes.get_int64_le bytes 0 in
  Time.Protocol.of_seconds timestamp_64

let to_rlp timestamp = Rlp.Value (to_le_bytes timestamp)

let to_rlp Rlp.(Value bytes) = of_le_bytes bytes
