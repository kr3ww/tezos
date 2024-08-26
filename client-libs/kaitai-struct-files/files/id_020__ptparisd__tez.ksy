meta:
  id: id_020__ptparisd__tez
  endian: be
doc: ! 'Encoding id: 020-PtPArisd.tez'
types:
  id_020__ptparisd__mutez:
    seq:
    - id: id_020__ptparisd__mutez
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
- id: id_020__ptparisd__mutez
  type: id_020__ptparisd__mutez
