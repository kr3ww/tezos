(** token_model_shims — Runtime support for the extracted Token model.

    Defines [tres_result], the result type used by the extraction:
    - [Val v] = success (corresponds to Rocq's [inr] / [tok_ok])
    - [Err e] = failure (corresponds to Rocq's [inl] / [tok_err])

    The type parameter order [('err, 'ok) tres_result] follows what Rocq's
    extraction emits when extracting [sum A B] to [tres_result]: the left
    (error) type is the first parameter and the right (success) type is
    the second.
*)

type ('a, 'b) tres_result = Err of 'a | Val of 'b
