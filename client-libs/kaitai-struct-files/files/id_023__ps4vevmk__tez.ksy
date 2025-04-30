meta:
  id: id_023__ps4vevmk__tez
  endian: be
doc: ! 'Encoding id: 023-Ps4VeVmK.tez'
types:
  id_023__ps4vevmk__mutez:
    seq:
    - id: id_023__ps4vevmk__mutez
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
- id: id_023__ps4vevmk__mutez
  type: id_023__ps4vevmk__mutez
