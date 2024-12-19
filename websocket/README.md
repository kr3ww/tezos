# OCaml Websocket library for Cohttp

This library is vendored from https://github.com/vbmithr/ocaml-websocket because
Tezos uses a vendored version of Cohttp.

This library was originally vendored as a git subtree with:

```sh
git subtree add --prefix websocket git@github.com:vbmithr/ocaml-websocket.git master --squash
```

## Syncing with upstream

Syncing with upstream means pulling the changes, squashing them and creating a
merge commit for the subtree. This can be achieved with the following command,
from the root of the repository:

```sh
git subtree pull --prefix websocket git@github.com:vbmithr/ocaml-websocket.git master --squash
```

> Note: you can replace `master` with any commit reference.

Then, resolve conflicts like with git merge. (Removed code can be resolved with
"ours" strategy.)
