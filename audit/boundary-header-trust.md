# 29 — Frontière de confiance des headers cross-runtime

> **Domaine** boundary · **Sévérité max** 🔴 · **Axes** E1 · **Statut** ✅ OPUS — 0 finding (7 réfutés ; pivot d'identité sain) — workflow `wmqmyak3c`, 2026-06-18
> Pipeline : Haiku trouve → Opus 4.8 vérifie → findings ci-dessous.

## Objectif
Vérifier que l'identité et le contexte d'exécution (sender/source/amount/gas) ne peuvent jamais être forgés ou injectés par l'utilisateur à travers la frontière HTTP cross-runtime. **Pivot de sécurité unique** : tout l'édifice d'identité repose sur la garde `x-tezos-` de `build_http_request`.

## Invariant à prouver
Aucun header `X-Tezos-*` fourni par l'utilisateur n'atteint le serve d'un runtime ; le gateway écrase systématiquement.

## Modèle de menace
Bypass de la garde header = usurpation de `SENDER`/`SOURCE` Michelson = **vol direct** via aliases d'autrui.

## Zones de code
- **kernel** : `runtime_gateway.rs:194-206` (`build_http_request`, rejet `x-tezos-*` user, préfixe 8 octets `eq_ignore_ascii_case`), `:784/802` (`inject_tezos_headers`, `insert`), `tezosx-types/src/lib.rs:57` (`ERR_FORBIDDEN_TEZOS_HEADER`), `tezosx-tezos-runtime/src/headers.rs:62` (`parse_request_headers`), `tezosx-ethereum-runtime/src/headers.rs`.

## Checklist d'attaque
- [ ] Garde lit `name.as_bytes()` **avant** `builder.header()` qui pourrait normaliser (`http::HeaderName`) : `\tx-tezos-sender`, casse mixte, espace insécable, unicode-lookalike normalisé après la garde ?
- [ ] Ordre `build_http_request` (user) → `inject_tezos_headers` (gateway) garantit l'écrasement, y compris multi-valeurs (`append` vs `insert`) ?
- [ ] Path `call` générique (`:1107`) : URL/body arbitraire vers `from_host` — user peut-il cibler une route privilégiée du serve (classification/origin) en forgeant l'URL ?
- [ ] `parse_request_headers` : `X-Tezos-Source` absent → `is_crac=false`. Omettre le source fait-il passer un CRAC pour une op directe (contourne depth/receipt CRAC) ?
- [ ] `X-Tezos-Source-Runtime` hors `{tezos, ethereum}` → `RuntimeId::try_from` (valeurs limites).
- [ ] Symétrie : le runtime Ethereum a-t-il la même garde dans sa propre `serve` ?

## Findings confirmés
**Aucun.** 7 candidats réfutés par Opus : bypass de la garde `x-tezos-` (normalisation HTTP / casse / append vs insert), ordre d'écrasement des headers, ciblage de route via le path `call`, omission de `X-Tezos-Source`, symétrie de la garde côté serve EVM — tous écartés. Le pivot d'identité est jugé sain sur le périmètre auditable.

## Candidats écartés
7 candidats réfutés. Détail : transcript workflow `wmqmyak3c`.

## Vecteurs de test
Headers forgés avec variations de préfixe/casse/whitespace ; URL ciblant une route serve privilégiée ; CRAC sans X-Tezos-Source.
