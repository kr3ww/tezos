# N4 — Rejeu de rotation de clé séquenceur (steal)

> **Domaine** boundary/governance · **Sévérité max** 🔴 · **Axes** Gov1+Gov5 (lentille gouvernance) · **Statut** ✅ OPUS — 1 finding confirmé 🟡 — **déjà tracké : Linear [L2-1359](https://linear.app/tezos/issue/L2-1359) (Backlog, ouvert ; team-rated low)** (workflow `wz61enluu`, 2026-06-18)
> Pipeline : Haiku trouve → Opus 4.8 vérifie → findings ci-dessous.

## Objectif
Vérifier que la rotation de la clé séquenceur (précompile EVM `change_sequencer_key`) ne peut être rejouée (cross-chain / temporel) ni détournée par une race L1↔EVM.

## Invariant à prouver
La signature de rotation lie chain_id + nonce/timestamp + rollup_address + clé ; elle n'est valide qu'une fois, sur cette chaîne ; l'exclusion mutuelle L1↔EVM est symétrique.

## Modèle de menace
La signature porte sur **la seule nouvelle clé publique** — sans chain_id/nonce/timestamp/rollup_address (`change_sequencer_key.rs:133-141`), contrairement aux blueprints qui lient `number`+`chain_id` (`sequencer_blueprint.rs:137-154`). → **rotation rejouable** (autre chaîne, plus tard) ; le log ré-émet la signature en clair. Race : l'EVM refuse si L1 pendant, mais l'application L1 **efface silencieusement** un key-change EVM légitime (`upgrade.rs:230-261`).

## Zones de code
- **kernel** : `revm/src/precompiles/change_sequencer_key.rs:133-141` (payload signé = clé seule), `sequencer_blueprint.rs:137-154` (réf : domaine signé correct), `upgrade.rs:230-261` (exclusion mutuelle asymétrique L1/EVM).

## Checklist d'attaque
- [ ] Le payload signé inclut-il chain_id, nonce/timestamp, rollup_address ? Sinon rejouable.
- [ ] Rejeu cross-chain (même clé valide sur testnet/mainnet) / temporel (re-soumission ultérieure).
- [ ] La signature ré-émise en clair dans le log facilite-t-elle le rejeu ?
- [ ] Race L1↔EVM : une rotation EVM légitime peut-elle être effacée par une rotation L1 concurrente (`upgrade.rs:230`) → DoS de gouvernance / fenêtre d'attaque ?

## Findings confirmés

| Sév | Titre | kernel (fichier:ligne) | Scénario | Impact | Statut |
|-----|-------|------------------------|----------|--------|--------|
| 🟡 | Signature de rotation liée à la **seule clé publique** → rejouable | `change_sequencer_key.rs:133-134` (msg signé = `publicKey`) · `:113-124` (garde insuffisante) · `:163-167` (log ré-émet la sig en clair) | capturer une signature de rotation **légitime** (émise en clair dans `ChangeSequencerKeyEvent`) puis la rejouer sur une autre chaîne / plus tard | prise de contrôle du séquenceur (conditionné à une sig légitime de la clé courante) | CONFIRMÉ |

**F1 — détail.** `change_sequencer_key.rs:133-134` vérifie `sequencer_key.verify_signature(&signature, &call.publicKey)` : le message signé **est uniquement la nouvelle clé publique** — aucun `chain_id`, `rollup_address`, `nonce` ni `timestamp` (grep = 0 occurrence). À comparer au blueprint séquenceur (`sequencer_blueprint.rs:137-154`) qui lie `number` + `chain_id`. Conséquences : (1) **rejeu cross-chain** (même clé séquenceur active sur 2 chaînes) ; (2) **rejeu temporel** (la garde `:113-124` ne bloque qu'un upgrade *pending*, pas une re-soumission après application) ; (3) la signature est ré-émise **en clair** dans le log → capturable publiquement.
**Témoin** : capturer `(publicKey, signature)` d'une rotation légitime (log), puis appeler `change_sequencer_key(publicKey, signature)` à l'identique sur une autre chaîne (ou plus tard, sans upgrade pending) → `verify_signature` réussit car le message signé est identique et aucun domaine n'est vérifié.
**Fix proposé** : lier la signature à un domaine — `chain_id` + `rollup_address` + `nonce`/`timestamp` (séparation de domaine), comme le blueprint.

### Suivi Linear (export local, 2026-06-18)
- **L2-1359** — *"change_sequencer_key: rotation signature has no domain separation (no chain-id / nonce) — harden against replay"* — **match exact** (mêmes lignes `:133-141`, même fix demandé). **Statut : Backlog (ouvert, non résolu)**. **Sévérité équipe : low / defense-in-depth** — le rejeu cross-chain est jugé atténué en pratique car chaque réseau utilise une clé séquenceur distincte. ⟹ Finding **connu** ; mon analyse confirme le mécanisme, l'exploitabilité réelle est faible (cohérent avec le rating équipe).
- **L2-1394** (Backlog) — même **classe** (domain separation absente) sur le **blueprint signé** ; reconnaît L2-1359 comme finding sœur.
- **L2-1646** (**In Progress**) — `change_sequencer_key` accepte de **faux résultats de vérification** pour clés secp256k1/P256 → bug **distinct et potentiellement plus sérieux** dans le même précompile, déjà pris en charge. À suivre en priorité vs ce finding-ci.
- L2-1683 (Duplicate, validation de courbe des clés), L2-1390 (Canceled, asymétrie d'horloge d'activation).

**Conclusion** : pas un nouveau bug. Connu (L2-1359, ouvert, low). Aucune correction de domain-separation présente dans l'export. La priorité réelle du précompile est plutôt **L2-1646** (faux résultats de vérif, In Progress).

## Candidats écartés
_(la sonde n'a remonté que ce candidat ; confirmé)_

## Vecteurs de test
Rejouer une signature `change_sequencer_key` capturée ; soumission concurrente L1 + EVM.
