%{
  open Slash_command_AST
%}

%token LPAR
%token RPAR
%token <string> WORD
%token <Slack.User_ID.t * string option> USER
%token <Slack.Channel_ID.t * string option> CHANNEL
%token NOT AND OR
%token EOF

%left OR
%left AND
%nonassoc NOT

%type <Slash_command_AST.t> command
%start command
%%

command:
| argument command
  { $1 :: $2 }
| EOF
  { [] }

argument:
| LPAR argument RPAR
  { $2 }
| WORD
  { Word { l = String.lowercase_ascii $1; o = $1 } }
| USER
  { let user_id, name = $1 in User { user_id; name } }
| CHANNEL
  { let channel_id, name = $1 in Channel { channel_id; name } }
| NOT argument
  { Not $2 }
| argument AND argument
  { And ($1, $3) }
| argument OR argument
  { Or ($1, $3) }
