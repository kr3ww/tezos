# 11 — Trou de metering au décodage Micheline

> **Domaine** mir-vs-proto (jambe kernel) · **Sévérité max** 🟡 (🔴 si atteignable sur input attaquant non facturé en amont) · **Axes** B10 · **Statut** ✅ OPUS — 0 finding (5 réfutés ; chemin non métré facturé en amont) — workflow `wypa9o05n`, 2026-06-19
> Pipeline : Haiku trouve → Opus 4.8 vérifie → findings ci-dessous.

## Objectif
Combler/valider le trou de metering au décodage Micheline binaire (coût compté `unmetered` sur un chemin).

## Invariant à prouver
Tout décodage Micheline est facturé au moins autant que `cost_DECODING_MICHELINE_bytes` de L1, sur tout chemin atteignable depuis un input.

## Modèle de menace
Décodage non facturé sur données contrôlées par l'attaquant = sous-facturation gas / DoS.

## Zones de code
- **L1** : `script_repr_costs_generated.ml:23` (`cost_DECODING_MICHELINE_bytes`, 20 mg/octet floor 10), point d'appel du décode d'opération.
- **mir** : `serializer.rs:43` (`micheline_expr_size` appelle `decode_raw_prefix` avec `Gas::unmetered()`, TODO L2-1352), `gas.rs:1083` (`micheline_decoding_bytes = max(10, 20*len)`), `decode.rs:79/118`.

## Checklist d'attaque
- [ ] Où `micheline_expr_size` (non métré) est-il utilisé (décodage opérations/blocs kernel) ? Gas facturé en amont au point d'entrée ?
- [ ] Formule métrée `decode_raw` = `max(10, 20*len)` ⟷ L1 — confirmer alignement.
- [ ] `decode_raw_prefix` facture sur la longueur **totale** vs L1 (queue non consommée facturée d'un seul côté ?).

## Findings confirmés
**Aucun.** 5 candidats réfutés par Opus : le chemin `decode_raw_prefix` non métré (`micheline_expr_size`) est facturé en amont au point d'entrée ; formule de décode alignée ; pas de gros décode gratuit atteignable. (TODO L2-1352 noté côté code mais sans exploit.)

## Candidats écartés
5 candidats réfutés. Détail : transcript workflow `wypa9o05n`.

## Vecteurs de test
Gros Micheline binaire passé via le chemin `micheline_expr_size` ; mesure du gas facturé vs L1.
