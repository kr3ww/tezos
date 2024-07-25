meta:
  id: id_023__ptsarcel__tez
  endian: be
doc: ! 'Encoding id: 023-PtSarceL.tez'
types:
  id_023__ptsarcel__mutez:
    seq:
    - id: id_023__ptsarcel__mutez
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
- id: id_023__ptsarcel__mutez
  type: id_023__ptsarcel__mutez
