# 15 — UNPACK : strictness du décodage (soundness)

> **Domaine** mir-vs-proto · **Sévérité max** 🔴 · **Axes** B9 · **Statut** ✅ OPUS — 1 finding 🟡 (nesting depth UNPACK non borné) **déjà connu L2-1662 (Backlog, won't-fix)** ; 7 réfutés — workflow `wqnm8uh42`, 2026-06-18
> Pipeline : Haiku trouve → Opus 4.8 vérifie → findings ci-dessous.

## Objectif
Garantir que tout binaire **rejeté par L1** est aussi rejeté par mir (un décodeur adverse trop permissif = soundness break).

## Invariant à prouver
`unpack_mir(bytes)` réussit ⟹ `unpack_L1(bytes)` réussit (même valeur). Aucun binaire accepté par mir et rejeté par L1.

## Modèle de menace
UNPACK acceptant un binaire que L1 rejette = **un nœud honnête refuse l'op, mir l'accepte** → split. Zone la plus dangereuse de la sérialisation.

## Zones de code
- **L1** : `script_string.ml` (`of_string`), `script_ir_translator.ml` (`parse_data` strict), `data-encoding` (binary reader strictness), decoders annot/address.
- **mir** : `serializer/decode.rs:436` (`validate_str` : `0x20..=0x7e` + `\n`, CR rejeté), `:459` (`validate_ann`, max 255 → `OversizedAnnotation`), `:100` (`TrailingBytes`), `:106` (`decode_raw_prefix` ne rejette pas le résidu), `michelson_address.rs:123` (entrypoint/default), `address_hash.rs:153` (padding `0x00`).

## Checklist d'attaque
- [ ] String charset : `0x20..=0x7e` + `\n` (CR `0x0d` rejeté maintenant) ⟷ `Script_string.of_string` (tab `0x09` ?).
- [ ] Annotation max 255 octets → `OversizedAnnotation` ⟷ L1 (lambda annot 256 rejeté / 255 accepté `interpreter.rs:8806`).
- [ ] Trailing bytes : `decode_raw` rejette le résidu ; `decode_raw_prefix` non → le seul appelant (`micheline_expr_size`) est-il sûr ?
- [ ] Tag inconnu (`UnknownTag`), primitive inconnue (`UnknownPrim`), EOF (`UnexpectedEOF`) ⟷ comportement L1 (None vs erreur permanente).
- [ ] Address : UNPACK accepte octets entrypoint hors charset annotation mais rejette `default` explicite (`interpreter.rs:8618`) ; padding `0x00` obligatoire.
- [ ] Profondeur/taille de nesting : mir itératif sans limite — un Micheline très profond/large rejeté par L1 (`max_micheline_node_count`/depth) l'est-il par mir ?
- [ ] Zarith non-canonique (cf. fiche 13) au décodage UNPACK.

## Findings confirmés
| Sév | Titre | L1 | mir | Input témoin | Statut |
|-----|-------|----|-----|--------------|--------|
| Sév | Titre | mir | L1 | Impact | Statut |
|-----|-------|-----|----|--------|--------|
| 🟡 | UNPACK accepte une profondeur de nesting non-Lambda > 10 000 que L1 rejette | `serializer/decode.rs` (driver itératif sans borne ; tests deep_recursion DEPTH=100_000) + `typecheck_value` | parse `> 10000` → `Typechecking_too_many_recursive_calls` | UNPACK `Some`(mir) vs `None`(L1) → divergence sémantique/état | ⚠️ **CONNU : L2-1662 (Backlog — won't-fix)** |

**Détail.** mir n'a pas de borne de profondeur pour le nesting non-Lambda (option/pair/or/list) — seul le path lambda a `MAX_LAMBDA_TYPECHECK_DEPTH=10_000`. L1 rejette parse/typecheck/value à `stack_depth > 10000`. → même binaire packé : `UNPACK` rend `Some` côté mir, `None` côté L1 → branches/états divergents. **Décision équipe (L2-1662, commentaire 2026-06-18) : won't-fix** (« we accept all L1 programs so we are happy » ; à documenter en interne). Connexes : L2-1413 (*Done*, fix du crash stack-overflow → décodeur itératif, à l'origine de cette permissivité), L2-1672 (*In Progress*, pas de cap `michelson_maximum_type_size = 2001`).

**Vérifié sain** : `UnknownTag`/`UnknownPrim`/`UnexpectedEOF` → `None` des deux côtés (aligné L1, pas de bug).

## Candidats écartés
7 candidats réfutés (charset string 0x20-0x7e+\n, annotations 255, trailing bytes, address/default/padding). Détail : transcript `wqnm8uh42`.

## Vecteurs de test
Fuzzing différentiel UNPACK ; corpus de binaires limites (CR/tab dans string, annot 256, trailing bytes, tag inconnu, Micheline très profond, zarith trailing-zero).
