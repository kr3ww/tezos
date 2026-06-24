# N2 — EVM : reset transient/warm entre transactions (EIP-1153)

> **Domaine** kernel/EVM · **Sévérité max** 🔴 · **Axes** E1 (lentille EVM/revm) · **Statut** ✅ OPUS — mécanisme `commit_tx` no-op **CONFIRMÉ** (départage) mais **by-design/connu** (transient L2-1364 Canceled, warm/cold L2-983 Done) → **pas actionnable** ; 11 réfutés — workflows `wst2c6kas`/`wdhhedyk0`, 2026-06-19
> Pipeline : Haiku trouve → Opus 4.8 vérifie → findings ci-dessous.

## Objectif
Vérifier que le transient storage (TLOAD/TSTORE, EIP-1153) et l'état warm/cold (access lists) sont remis à zéro entre deux transactions du même bloc.

## Invariant à prouver
À la frontière de chaque tx EVM, le transient storage est vidé et les accès redeviennent cold — conformément à l'EVM.

## Modèle de menace
`TezosXJournal`/`JournalInner` est partagé au niveau **bloc** ; le chemin UserInput appelle `commit_inner()` et **non `finalize()`** (finalize n'apparaît que dans `commit_evm_journal_from_external`). Si `commit_inner` ne vide pas le transient storage entre tx, c'est une **violation d'un invariant EVM dur** → un lock de réentrance / solde éphémère TSTORE persiste d'une tx à l'autre → **mint/steal applicatif déterministe**, hors CRAC.

## Zones de code
- **kernel** : `revm/src/journal.rs` (`TezosXJournal`/`JournalInner`, `tload`/`tstore`, `commit_inner`, `commit_tx` no-op, `finalize`), `revm/src/lib.rs` (`run_transaction` chemin UserInput → `commit_inner`), `commit_evm_journal_from_external`.

## Checklist d'attaque
- [ ] `commit_inner` (chemin UserInput) vide-t-il le transient storage entre tx ? Sinon TSTORE fuit.
- [ ] `commit_tx` no-op : qui réinitialise warm/cold (access list) entre tx ?
- [ ] `finalize` vs `commit_inner` : laquelle est la vraie frontière de tx ? Divergence de chemin (UserInput vs external/CRAC) ?
- [ ] Transient storage et CRAC imbriqués : un cross-call ré-entrant voit-il le transient d'un parent ?
- [ ] Conformité aux vecteurs EIP-1153 (TSTORE/TLOAD reset).

## Findings confirmés

| Sév | Titre | kernel | Réf upstream | Statut |
|-----|-------|--------|--------------|--------|
| (by-design) | `commit_tx` no-op → warm/cold + transient (EIP-1153) **non réinitialisés entre deux crossings CRAC frères** d'une même op Michelson | `revm/src/journal.rs:393-399` (no-op) ; crossings partagent un `JournalInner` (`evm_journal.rs:45`) sans reset intermédiaire | revm `commit_tx` bump `transaction_id` + clear transient/warm | ⚠️ **CONNU / BY-DESIGN** (L2-1364 Canceled, L2-983 Done) |

**Détail.** Mécanisme **confirmé** — verdict initial non-déterministe (1 réfuté / 1 confirmé) **tranché par un départage Opus = CONFIRMÉ**. Entre deux `%call_evm` réussis d'une même op Michelson (qui partagent le `JournalInner`), `commit_tx` étant un no-op, ni `transaction_id` ni le transient ne sont réinitialisés → le 2ᵉ crossing voit les accès **warm** (gas cold→warm sous-facturé) et le **transient EIP-1153** du 1ᵉʳ. (Reset uniquement à l'échec d'un crossing via `discard_tx`, ou en fin d'op via `finalize`.)

**MAIS by-design / connu — pas actionnable :**
- **Transient EIP-1153** → **L2-1364 (Canceled)** : retiré comme « Model A » (op Michelson top-level = **une** transaction EVM → un seul lifetime transient partagé par les CRACs frères ; reproduit live, fermé by-design, francois.thire 2026-05-22).
- **Warm/cold (access-list)** → **L2-983 (Done)** : persistance **intentionnelle** pendant un CRAC.
- Seul angle non tracké : la **conséquence gas** (cold→warm entre deux crossings présentés comme 2 tx) — mais bute sur l'argument Model A, et c'est du **gas** (catégorie mise de côté).

> ⚠️ Leçon process : le départage Opus a coté ça « High » sur le terrain pur EVM-équivalence ; c'est le **croisement Linear** qui a révélé la décision de conception (Model A). Sans lui, on aurait remonté un faux « High ».

## Candidats écartés
11 candidats réfutés (autres angles : finalize vs commit_inner, transient + CRAC imbriqué hors crossings frères). Détail : transcripts `wst2c6kas`/`wdhhedyk0`.

## Vecteurs de test
Deux tx dans un bloc : tx1 TSTORE, tx2 TLOAD → doit lire 0 ; lock de réentrance via transient survivant entre tx.
