(* Decode functions of this module do not fail. *)

type t =
  (* Leaves *)
  | Text of string
  | Emoji of string
  | User of Slack.User_ID.t
  | Channel of Slack.Channel_ID.t
  | Link of { url: string; text: string option }
  | Color of int
  (* Text Formatting *)
  | Code of t
  | Bold of t
  | Italic of t
  | Strike of t
  (* Blocks *)
  | Paragraph of t
  | Preformatted of t
  | Quote of t
  | List of t list
  (* Concatenation *)
  | Seq of t list

module Make =
struct
  let text x = Text x
  let emoji x = Emoji x
  let user x = User x
  let channel x = Channel x
  let link ?text url = Link { url; text }
  let color x = Color x
  let code l = Code (Seq l)
  let bold l = Code (Seq l)
  let italic l = Code (Seq l)
  let strike l = Code (Seq l)
  let paragraph l = Code (Seq l)
  let preformatted l = Code (Seq l)
  let quote l = Code (Seq l)
  let list l = List l
  let empty = Text ""
end

let encode_color (color: int): JSON.u =
  `String (Printf.sprintf "%06x" color)

let decode_color (json: JSON.u): int option =
  match json with
    | `String s when
        String.length s = 6 &&
        String.for_all (function 'a'..'f' | 'A'..'F' | '0'..'9' -> true | _ -> false) s ->
        Some (Scanf.sscanf s "%x" Fun.id)
    | _ ->
        None

let rec encode (message: t): JSON.u =
  match message with
    (* Leaves *)
    | Text s ->
        `String s
    | Emoji s ->
        `O [ "emoji", `String s ]
    | User x ->
        `O [ "user", `String (Slack.User_ID.show x) ]
    | Channel x ->
        `O [ "channel", `String (Slack.Channel_ID.show x) ]
    | Link { url; text = None } ->
        `O [ "url", `String url ]
    | Link { url; text = Some text } ->
        `O [ "url", `String url; "text", `String text ]
    | Color x ->
        `O [ "color", encode_color x ]
    (* Text Formatting *)
    | Code x ->
        `O [ "code", encode x ]
    | Bold x ->
        `O [ "bold", encode x ]
    | Italic x ->
        `O [ "italic", encode x ]
    | Strike x ->
        `O [ "strike", encode x ]
    (* Blocks *)
    | Paragraph x ->
        `O [ "paragraph", encode x ]
    | Preformatted x ->
        `O [ "preformatted", encode x ]
    | Quote x ->
        `O [ "quote", encode x ]
    | List l ->
        `O [ "list", `A (List.map encode l) ]
    (* Concatenation *)
    | Seq l ->
        `A (List.map encode l)

let rec decode (json: JSON.u): t =
  match json with
    (* Leaves *)
    | `String s ->
        Text s
    | `O [ "emoji", `String s ] ->
        Emoji s
    | `O [ "user", `String x ] ->
        User (Slack.User_ID.parse x)
    | `O [ "channel", `String x ] ->
        Channel (Slack.Channel_ID.parse x)
    | `O [ "url", `String url ] ->
        Link { url; text = None }
    | `O [ "url", `String url; "text", `String text ]
    | `O [ "text", `String text; "url", `String url ] ->
        Link { url; text = Some text }
    | `O [ "color", x ] -> (
        match decode_color x with
          | None ->
              (* Fallback to the empty text. *)
              Text ""
          | Some color ->
              Color color
      )
    (* Text Formatting *)
    | `O [ "code", x ] ->
        Code (decode x)
    | `O [ "bold", x ] ->
        Bold (decode x)
    | `O [ "italic", x ] ->
        Italic (decode x)
    | `O [ "strike", x ] ->
        Strike (decode x)
    (* Blocks *)
    | `O [ "paragraph", x ] ->
        Paragraph (decode x)
    | `O [ "preformatted", x ] ->
        Preformatted (decode x)
    | `O [ "quote", x ] ->
        Quote (decode x)
    | `O [ "list", `A l ] ->
        List (List.map decode l)
    | `O [ "list", x ] ->
        (* Fallback to a single-item list. *)
        List [ decode x ]
    (* Concatenation *)
    | `A l ->
        Seq (List.map decode l)
    (* Fallbacks for invalid inputs *)
    | `Null ->
        Text "null"
    | `Bool false ->
        Text "false"
    | `Bool true ->
        Text "true"
    | `Float f ->
        Text (string_of_float f)
    | `O [ _, x ] ->
        decode x
    | `O o -> (
        match List.assoc_opt "text" o with
          | None ->
              Text ""
          | Some text ->
              decode text
      )

let decode json = decode (JSON.unannotate json)

type formatting =
  {
    code: bool;
    bold: bool;
    italic: bool;
    strike: bool;
  }

let default_formatting =
  {
    code = false;
    bold = false;
    italic = false;
    strike = false;
  }

(* Intermediate representation.
   - Blocks cannot contain blocks.
   - Formatting is pushed down to leaves.
   - Lists only contain one item (they'll be merged later).
   - Can still contain empty leaves and empty blocks. *)

type text_tree =
  (* Text *)
  | Text of formatting * string
  | Emoji of string
  | User of formatting * Slack.User_ID.t
  | Channel of formatting * Slack.Channel_ID.t
  | Link of { formatting: formatting; url: string; text: string option }
  | Color of int
  (* Concatenation *)
  | Empty
  | Seq of text_tree * text_tree

type intermediate_block =
  | Paragraph of text_tree
  | Preformatted of text_tree
  | Quote of text_tree
  | Item of int * text_tree (* int is the indentation level *)

let split_blocks (message: t): intermediate_block list =
  let previous_blocks_rev: intermediate_block list ref = ref [] in
  let current_block: intermediate_block ref = ref (Paragraph Empty) in
  let add_to_current_block (text: text_tree) =
    match !current_block with
      | Paragraph x ->
          current_block := Paragraph (Seq (x, text))
      | Preformatted x ->
          current_block := Preformatted (Seq (x, text))
      | Quote x ->
          current_block := Quote (Seq (x, text))
      | Item (indent, x) ->
          current_block := Item (indent, Seq (x, text))
  in
  let start_block (block: intermediate_block) =
    previous_blocks_rev := !current_block :: !previous_blocks_rev;
    current_block := block
  in
  let rec add (formatting: formatting) (level: int) (message: t) =
    match message with
      (* Leaves *)
      | Text s ->
          add_to_current_block (Text (formatting, s))
      | Emoji s ->
          add_to_current_block (Emoji s)
      | User u ->
          add_to_current_block (User (formatting, u))
      | Channel c ->
          add_to_current_block (Channel (formatting, c))
      | Link { url; text } ->
          add_to_current_block (Link { formatting; url; text })
      | Color c ->
          add_to_current_block (Color c)
      (* Text Formatting *)
      | Code x ->
          add { formatting with code = true } level x
      | Bold x ->
          add { formatting with bold = true } level x
      | Italic x ->
          add { formatting with italic = true } level x
      | Strike x ->
          add { formatting with strike = true } level x
      (* Blocks *)
      | Paragraph x ->
          start_block (Paragraph Empty);
          add formatting level x
      | Preformatted x ->
          start_block (Preformatted Empty);
          add formatting level x
      | Quote x ->
          start_block (Quote Empty);
          add formatting level x
      | List l ->
          let add_item item =
            start_block (Item (level, Empty));
            add formatting (level + 1) item
          in
          List.iter add_item l
      (* Concatenation *)
      | Seq l ->
          List.iter (add formatting level) l
  in
  add default_formatting 0 message;
  List.rev (!current_block :: !previous_blocks_rev)

(* Final representation.
   - Items with the same indentation level are merged into lists.
   - Text is represented using lists instead of trees.
   - No empty leaves, no empty blocks. *)

type text =
  | Text of formatting * string
  | Emoji of string
  | User of formatting * Slack.User_ID.t
  | Channel of formatting * Slack.Channel_ID.t
  | Link of { formatting: formatting; url: string; text: string option }
  | Color of int

type block =
  | Paragraph of text list
  | Preformatted of text list
  | Quote of text list
  | List of int * text list list (* int is the indentation level *)

let finalize_text (text: text_tree): text list =
  let result_rev: text list ref = ref [] in
  let add text = result_rev := text :: !result_rev in
  let rec add_tree (text: text_tree) =
    match text with
      (* Text *)
      | Text (formatting, s) ->
          if s <> "" then add (Text (formatting, s))
      | Emoji s ->
          if s <> "" then add (Emoji s)
      | User (formatting, u) ->
          add (User (formatting, u))
      | Channel (formatting, c) ->
          add (Channel (formatting, c))
      | Link { formatting; url; text } ->
          let text = if text = Some "" then None else text in
          add (Link { formatting; url; text })
      | Color c ->
          add (Color c)
      (* Concatenation *)
      | Empty ->
          ()
      | Seq (a, b) ->
          add_tree a;
          add_tree b
  in
  add_tree text;
  List.rev !result_rev

let finalize_blocks (blocks: intermediate_block list): block list =
  let[@tail_mod_cons] rec convert: intermediate_block list -> block list = function
    | [] ->
        []
    | Paragraph x :: tail -> (
        match finalize_text x with
          | [] ->
              (convert[@tailcall]) tail
          | x ->
              Paragraph x :: (convert[@tailcall]) tail
      )
    | Preformatted x :: tail -> (
        match finalize_text x with
          | [] ->
              (convert[@tailcall]) tail
          | x ->
              Preformatted x :: (convert[@tailcall]) tail
      )
    | Quote x :: tail -> (
        match finalize_text x with
          | [] ->
              (convert[@tailcall]) tail
          | x ->
              Quote x :: (convert[@tailcall]) tail
      )
    | Item (indent, first_item) :: tail ->
        let rec group_items acc = function
          | [] ->
              List.rev acc, []
          | Item (item_indent, item) :: tail when item_indent = indent ->
              group_items (item :: acc) tail
          | remainder ->
              List.rev acc, remainder
        in
        let other_items, tail = group_items [] tail in
        let items = first_item :: other_items in
        (* Note: empty items are kept, since we will in fact see a bullet. *)
        let items = List.map finalize_text items in
        List (indent, items) :: (convert[@tailcall]) tail
  in
  convert blocks

module RT = Slack.Rich_text

let convert_text (text: text): RT.element =
  match text with
    | Text ({ bold; italic; strike; code }, s) ->
        RT.text s
          ?bold: (if bold then Some true else None)
          ?italic: (if italic then Some true else None)
          ?strike: (if strike then Some true else None)
          ?code: (if code then Some true else None)
    | Emoji s ->
        RT.emoji s
    | User ({ bold; italic; strike; code = _ }, u) ->
        RT.user u
          ?bold: (if bold then Some true else None)
          ?italic: (if italic then Some true else None)
          ?strike: (if strike then Some true else None)
    | Channel ({ bold; italic; strike; code = _ }, c) ->
        RT.channel c
          ?bold: (if bold then Some true else None)
          ?italic: (if italic then Some true else None)
          ?strike: (if strike then Some true else None)
    | Link { formatting = { bold; italic; strike; code }; url; text } ->
        RT.link ?text url
          ?bold: (if bold then Some true else None)
          ?italic: (if italic then Some true else None)
          ?strike: (if strike then Some true else None)
          ?code: (if code then Some true else None)
    | Color c ->
        RT.color c

let convert_text_list (text: text list): RT.element list =
  List.map convert_text text

let convert_block (block: block): RT.top =
  match block with
    | Paragraph x ->
        RT.section (convert_text_list x)
    | Preformatted x ->
        RT.preformatted (convert_text_list x)
    | Quote x ->
        RT.quote (convert_text_list x)
    | List (level, l) ->
        RT.list (List.map convert_text_list l)
          ?indent: (if level > 0 then Some level else None)

let convert (message: t): Slack.Chat.block list =
  message
  |> split_blocks
  |> finalize_blocks
  |> List.map convert_block
  |> RT.make
  |> (fun x -> [ Slack.Chat.Rich_text x ])
