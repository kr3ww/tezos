%{
  open Slash_command_AST
%}

%token LPAR
%token RPAR
%token <string> WORD
%token <Slack.User_ID.t> USER_ID
%token <Slack.Channel_ID.t> CHANNEL_ID
%token HERE ME
%token SILENCED FIXED BY ASSIGNED TO
%token NOT AND OR
%token TRUE FALSE
%token EOF

%left OR
%left AND
%nonassoc NOT

%type <Slash_command_AST.filter> filter_eof
%start filter_eof
%%

filter_eof:
| filter EOF
  { $1 }
| EOF
  { True }

filter:
| WORD
  { Has_alert_ID (State.Alert_ID.parse $1) }
| USER_ID
  { Has_recipient (User (User_ID $1)) }
| ME
  { Has_recipient (User Me) }
| CHANNEL_ID
  { Has_recipient (Channel (Channel_ID $1)) }
| HERE
  { Has_recipient (Channel Here) }
| SILENCED
  { Silenced }
| FIXED
  { Fixed }
| FIXED BY USER_ID
  { Fixed_by (User_ID $3) }
| FIXED BY ME
  { Fixed_by Me }
| ASSIGNED
  { Assigned }
| ASSIGNED TO USER_ID
  { Assigned_to (User_ID $3) }
| ASSIGNED TO ME
  { Assigned_to Me }
| TRUE
  { True }
| FALSE
  { False }
| NOT filter
  { Not $2 }
| filter AND filter
  { And ($1, $3) }
| filter OR filter
  { Or ($1, $3) }
| LPAR filter RPAR
  { $2 }
