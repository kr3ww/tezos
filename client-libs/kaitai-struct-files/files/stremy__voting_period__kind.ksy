meta:
  id: stremy__voting_period__kind
  endian: be
doc: ! 'Encoding id: stremy.voting_period.kind'
enums:
  stremy__voting_period__kind_tag:
    0: proposal
    1: exploration
    2: cooldown
    3: promotion
    4: adoption
seq:
- id: stremy__voting_period__kind_tag
  type: u1
  enum: stremy__voting_period__kind_tag
