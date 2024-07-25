meta:
  id: id_022__ptroubai__tez
  endian: be
doc: ! 'Encoding id: 022-PtRoUbAi.tez'
types:
  id_022__ptroubai__mutez:
    seq:
    - id: id_022__ptroubai__mutez
      type: n
  n:
    seq:
    - id: n
      type: n_chunk
      repeat: until
      repeat-until: not (_.has_more).as<bool>
  n_chunk:
    seq:
    - id: has_more
      type: b1be
    - id: payload
      type: b7be
seq:
- id: id_022__ptroubai__mutez
  type: id_022__ptroubai__mutez
