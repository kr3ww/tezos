# F-02 — Note technique self-contained

> **⚠️ Mise à jour 2026-05-29 (cont. 74).** La piste « Lyapunov/amortized sur
> le second-max déficit » marquée *non-épuisée* en §6.7/§6.9 est désormais
> **épuisée et réfutée comme route** : un probe sur le VRAI code proto
> (`test/swrr_proto_probe.ml`, exécute `Swrr_sampler.select_bakers_at_cycle_end`,
> reconstruction validée contre `SWRR_credit`, 0 écart / 3576 distributions)
> donne `A^{(2)}/S0 ≤ 1.23`, `A^{(1)}/S0 ≤ 1.55`, plafond `|c|/S0 ≤ 1.23` —
> **⚠️ CORRIGÉ cont. 92** : ces chiffres venaient d'un balayage sous-exploré
> (`D≤8`, `S0≤252`) ; la sonde étendue (famille adversariale « k gros quasi-cap
> + beaucoup de minuscules », `D` jusqu'à 33) donne `plafond ≈1.46·S0`,
> `A^{(1)}≈1.77·S0`, `A^{(2)}≈1.46·S0` (croît avec D, cohérent avec la borne
> `H(D)` du cont. 77). Le garde-fou `#{c+s≥2·S0}=0` tient toujours. Voir
> `P_CHARACTERIZATION.md §5.3`. Et
> surtout **I2 au seuil S0 est FAUX sur l'orbite** (`max #{c+s≥S0} = 2`) tandis
> que **I2 au seuil 2·S0 tient avec marge** (`max #{c+s≥2·S0} = 0`). Donc la
> route DeltaInv « I2 ⟹ I1 » au seuil S0 (§6.2-6.3) est MORTE sur les états
> atteignables ; tout invariant local (y compris le Lyapunov A^{(2)}) est
> confirmé buter. **La seule route vivante reste celle de §6.10/§6.12 :
> caractérisation des win-count vectors atteignables / mots équilibrés
> (Tijdeman) pour l'Hypothèse au seuil 2·S0.** Tout screen futur DOIT tourner
> sur le code proto (cf. CONFORMANCE_POLICY.md), pas un reimpl — les chiffres
> de §4/§6 issus de reimpls sont à re-mesurer via le probe.



**Audience** : ingénieur Nomadic Labs travaillant sur SWRR / proto_alpha, sans contexte préalable du projet de formalisation.

**Source** : note écrite 2026-05-26 par Z. Dargaye à partir de `src/proto_alpha/lib_protocol/test/formal/swrr/`. Pour les détails formels, voir `findings/DIVERGENCE_FINDINGS.md §F-02`, `theories/DeltaInv.v` et `SWRRSpec.tex` Lemme 3.1 + Remarque 4.1.

---

## 0. Prérequis : qu'est-ce que SWRR ?

**SWRR** (Stake-Weighted Round Robin) est l'algorithme de sélection des bakers déterministe utilisé dans `proto_alpha`, qui remplace l'ancien alias-sampler (sampling probabiliste seedé par VDF).

### Objets manipulés

Notations utilisées dans toute la suite :

- $D$ : ensemble des délégués actifs au cycle courant ; $|D| = n$.
- $s_d \in \mathbb{Z}_{\geq 0}$ : **stake** du délégué $d$ pour ce cycle (entier ; représente le `stake_weight` proto-side, en mutez × pondération AI).
- $c_d \in \mathbb{Z}$ : **crédit SWRR** du délégué $d$. Peut être négatif. Persisté inter-cycle dans `Storage.Contract.SWRR_credit`.
- $S_0 = \sum_{d \in D} s_d$ : **stake total actif** (= proto's `total_stake_weight` ; entrée de `Swrr_sampler.select_bakers_at_cycle_end`).
- $R$ : **blocs par cycle** (10800 sur mainnet).

### L'algorithme en un tick

Un cycle SWRR consiste à itérer $R$ fois la transition **`tick`** suivante, depuis l'état d'entrée du cycle :

1. **Credit-increment phase** : pour chaque $d \in D$, $c_d \leftarrow c_d + s_d$.
2. **Select-and-deduct phase** : le délégué $i^* = \arg\max_d c_d$ est élu baker pour ce niveau (avec un ordre total $\prec_D$ pour le départage en cas d'égalité — cf. §0.4). On déduit le stake total : $c_{i^*} \leftarrow c_{i^*} - S_0$.

Au terme du cycle, le tableau `Selected_bakers[0..R-1]` est précomputé et stocké ; pour `round > 0`, le baker est dérivé par décalage cyclique `(level + 3·round) mod R`.

Implémentation : `lib_protocol/swrr_sampler.ml::select_bakers_at_cycle_end` (lignes 131-246, fonction `loop`).

### Pourquoi le crédit peut être négatif

Après élection, le winner reçoit $c \leftarrow c - S_0$. Comme typiquement $c + s < S_0$ (le delegate ne possède pas un tiers du stake total ; cf. §0.3), ce $c - S_0$ est négatif. Le crédit accumule une "dette" qui empêche le winner d'être ré-élu immédiatement et garantit que les autres délégués finiront par accumuler assez de crédit pour gagner à leur tour.

### Genèse propre (clean genesis)

À l'entrée du tout premier cycle SWRR, tous les crédits sont à zéro : $\forall d \in D, c_d = 0$. Notion formalisée par `is_valid_cycle_entry` dans `SwrrSpec.v`, qui exige aussi $S_0 > 0$ et la borne `max_stake_third` (§0.3).

### Notion d'**atteignable** (reachable)

Un état $st$ est **atteignable depuis** un état d'entrée valide $st_{\text{entry}}$ si une suite finie de ticks (de 0 à $R-1$ ticks) appliqués à $st_{\text{entry}}$ produit $st$. Formalisé par `reachable_in_cycle order st_entry st` (où `order` est le départage $\prec_D$).

### 0.3 Bornes structurelles d'entrée

Deux hypothèses sur l'état d'entrée sont supposées dans le Lemme 3.1 :

- **`max_stake_third`** : $\forall d \in D, \; 3 \cdot s_d \leq S_0$. Aucun délégué ne détient un tiers ou plus du stake total. Aligné sur la borne BFT de Tenderbake (`< 1/3` Byzantine bound).
- **`stake_multiplicity_bound`** (Notation 2.5 dans `SWRRSpec.tex`) : pour tout délégué $i$,
  $$ 3 \cdot \mathrm{mult}(s_i) \cdot s_i \;\leq\; S_0 $$
  où $\mathrm{mult}(s) = |\{j \in D : s_j = s\}|$ est le nombre de délégués qui partagent le stake $s$. Forme équivalente : pour chaque valeur de stake $s$, le total des contributions des délégués qui ont ce stake (i.e., $\mathrm{mult}(s) \cdot s$) est borné par $S_0/3$. Plus fort que `max_stake_third` ; implique cette dernière en posant $\mathrm{mult} = 1$. Sur mainnet, toutes les `bakingPower` distinctes ⟹ $\mathrm{mult} = 1$ partout, donc se réduit à `max_stake_third`.

### 0.4 Tie-break $\prec_D$

L'algorithme abstrait suppose un ordre total $\prec_D$ sur $D$ pour départager les égalités d'argmax. Le proto réalise concrètement ce $\prec_D$ par "premier dans `credit_list`" (strict `>` dans la boucle de `select_bakers_at_cycle_end`), où `credit_list` est l'accumulateur qui mute à chaque tick (winner en tête ; losers dans l'ordre inversé du fold). C'est donc un ordre dépendant de l'état, non spécifié au niveau abstrait.

---

## 1. F-02 — qu'est-ce que c'est exactement ?

**F-02** est l'identifiant d'audit dans `findings/DIVERGENCE_FINDINGS.md` correspondant à l'**Hypothèse de Section `credit_bound`** dans `theories/SwrrSpec.v`.

### 1.1 L'énoncé mathématique (Lemme 3.1 de SWRRSpec.tex)

> **Lemme 3.1 (Credit bound)**. Soit $st_{\text{entry}}$ un état d'entrée valide d'un cycle (clean genesis + `max_stake_third` + `stake_multiplicity_bound`). Pour tout état $st$ atteignable depuis $st_{\text{entry}}$ via un nombre fini de ticks, et pour tout délégué $d \in D$ :
> $$ -S_0 < c_d < S_0 $$
> (strict bilatéral).

### 1.2 La forme Rocq

```rocq
(* Dans theories/SwrrSpec.v, à l'intérieur d'une Section qui ouvre l'algorithme *)
Hypothesis credit_bound :
  forall st_entry st,
    is_valid_cycle_entry st_entry ->
    reachable_in_cycle st_entry st ->
    credit_bound_inv st.

(* où credit_bound_inv st := forall d, In d st -> -S0 < c_d < S0 *)
```

**Note importante sur `Section Hypothesis`** : un `Hypothesis` dans une Section Rocq devient une **précondition explicite** du type de chaque théorème qui en dépend, une fois la Section fermée. Ce n'est PAS un axiome global. `Print Assumptions credit_bound` retourne "Closed under the global context" (terminologie de Rocq) parce que l'hypothèse est déchargée dans la signature, mais le théorème dépend bien de cette précondition (à vérifier par `Check <theorem>` après `End Section`).

### 1.3 Pourquoi F-02 est load-bearing pour SWRR

Deux théorèmes principaux de `SwrrSpec.v` dépendent de `credit_bound` :

- **P1 (Proportionalité, `thm:proportionality`)** : un baker de stake $s$ est sélectionné $\lfloor s \cdot R / S_0 \rfloor$ ± 1 fois par cycle. La preuve dépend du fait que $c_d$ reste borné — sinon un délégué pourrait accumuler une dette de crédit illimitée et ne plus jamais être sélectionné.

- **P3 (Dispersion temporelle, `thm:dispersion`)** : si un même délégué est sélectionné aux niveaux $L$ et $L+1$, alors $s_i \geq S_0 / 3$. La preuve passe par `winner-argmax + sum-zero + credit_bound` : sans la borne sur $c_d$, on ne peut pas exclure les configurations qui permettent des wins consécutifs avec petit stake.

Sans F-02, on perd la garantie de fairness qui est le cœur de SWRR.

---

## 2. Historique des tentatives de preuve

Le projet a essayé plusieurs angles avant d'arriver à la version actuelle. Cette section les détaille parce qu'il est important que les futurs contributeurs ne reproposent pas les routes déjà éliminées.

### 2.1 Phase initiale (cont. 10-33, ~2026-04 à 2026-05-22) : forme D-stratifiée

**Stratégie** : prouver le Lemme 3.1 séparément pour chaque cardinalité $D = 2, 3, 4, 5, \ldots$ en décomposant le pas inductif (`at_most_one_A2_succ_step`) en cas par paire de délégués.

**Surface intermédiaire** : `at_most_one_A2_D_ge_4` (forme axiomatique D ≥ 4), puis raffinée en `alpha_alpha_caseA_combinatorial_narrow` avec **5 préconditions** baked-in :
1. $n \geq 1$ (au moins un tick déjà appliqué) ;
2. Contexte d'inversion `st_pre = state_at_step (n−1) st_clean` ;
3. `tick st_pre = Some (w_prev, st)` ;
4. Exclusion `w_prev ∉ {d_w_old, d_1_old, d_2_old}` (W1 wire-up) ;
5. Exclusion case-B-at-(n−1) sur `d_other_pre` (W2 wire-up).

**Stratégies algébriques essayées sur cette forme** (6 angles, tous bloqués) :

| Angle | Description | Outcome |
|---|---|---|
| (1) `nia` + cross-residue + sum_credits | Tactique non-linéaire Coq avec sum-zero | "Cannot find witness" |
| (2) Lyapunov monotone per-tick | Screen sur Σc², Σ\|c\|, Σs·\|c\|, Φ_A : 12 candidats × 1219 scénarios | Aucun monotone, dynamique quasi-périodique |
| (3) C1+C2 triple cross-residue + winner-argmax | Énumération configurations algébriquement valides à D=5 | **53924 configurations valides ; aucune atteignable depuis genèse propre** (358K runs / 0 CEs) |
| (4) Wins-counter / gcd-divisibility | Argument via $K_n = $ nombre de wins de $d$ après $n$ ticks | Witness k-consistent canonique ; gcd ne donne pas d'exclusion |
| (5) W1 step-(n−1) reachability inversion | Sub-lemma `alpha_alpha_caseA_winner_residue_half_bound` + `..._loser_not_prev_winner` + `..._winner_not_prev_winner` | Succès partiel, mais nécessite préconditions 4+5 |
| (6) W2 d_other case-B exclusion | Sub-lemma `alpha_alpha_caseA_d_other_caseB_arith` | Pareil |

### 2.2 Retraite cont. 41 (2026-05-24) : passage à uniform-D

**Memo invoqué** : `feedback_d_stratification_non_converging.md` :

> Pour une propriété quantifiée universellement sur un paramètre structurel non-borné (longueur de liste, profondeur, $D$), fermer un stratum à la fois N'ATTEINT JAMAIS l'axiom-free : chaque fermeture per-stratum laisse un résidu axiomatique $D \geq \text{next}$, le paramètre est non-borné, et la complexité de décomposition explose combinatoirement.

**Action** : la forme étroite D-stratifiée (~1115 LoC) a été retirée (commit `4f4318c6d6` ; SwrrSpec.v 6515 → 1852 LoC, −71.6 %). Remplacée par une Hypothèse de Section **uniforme en $D$** :

```rocq
Hypothesis credit_bound :
  forall st_entry st,
    is_valid_cycle_entry st_entry ->
    reachable_in_cycle st_entry st ->
    credit_bound_inv st.
```

C'est la **version actuelle**.

### 2.3 Tentatives parallèles refutées empiriquement

Plusieurs Hypothèses alternatives ont été essayées comme surfaces de fermeture plus simples. **Toutes ont été refutées par screening empirique** ; cette section les documente pour que les futurs contributeurs ne reproposent pas les mêmes shapes.

#### 2.3.1 R-01 — `stake_weighted_P1` (cumulative directional B ≤ 0, cont. 23)

**Conjecture proposée** :

$$S_0 \cdot W(n) \;\geq\; n \cdot \sum_d s_d^2$$

où $W(n) = $ somme des stakes des winners sur les $n$ premiers ticks (la "winner stake mass"). Équivalent à $B(n) := n \cdot \Sigma s^2 - S_0 \cdot W(n) \leq 0$.

**Motivation** : équivalente via la relation de Nemkovych à $B(\text{state\_at\_step }n\text{ }st_\text{entry}) \leq 0$, la forme cumulative de la per-tick `sigma_csq_sublevel_set` (R-02 ci-dessous).

**Screen empirique** : `experiments/a2_sweep/stake_weighted_p1_screen.ml` (4166 trajectoires / 333280 ticks).

**Résultat — refuté sur toutes les préconditions disponibles** :

| Précondition | Violations / 333280 ticks |
|---|---|
| `max_stake_third` | 172707 (~52 %) |
| `stake_multiplicity_bound` | 37307 (~22 %) |
| `distinct_stakes` | **10783 (~9.7 %)** |

**Contre-exemple minimal sous précondition la plus forte** :
- $S_0 = 15$, stakes $(1, 2, 3, 4, 5)$, $n = 4$, tiebreak identity (ordre lex sur les ids).
- Trace depuis genèse propre $c = (0, 0, 0, 0, 0)$ :

  | Tick | Crédits après credit-increment | Winner (stake) | Crédits après deduct |
  |---|---|---|---|
  | 1 | $(1, 2, 3, 4, 5)$ | $d_4$ (s=5) | $(1, 2, 3, 4, -10)$ |
  | 2 | $(2, 4, 6, 8, -5)$ | $d_3$ (s=4) | $(2, 4, 6, -7, -5)$ |
  | 3 | $(3, 6, 9, -3, 0)$ | $d_2$ (s=3) | $(3, 6, -6, -3, 0)$ |
  | 4 | $(4, 8, -3, 1, 5)$ | $d_1$ (s=2) | $(4, -7, -3, 1, 5)$ |

- Winners par ordre décroissant de stake (sous tiebreak identity depuis genèse propre).
- $W(4) = 5 + 4 + 3 + 2 = 14$, donc $S_0 \cdot W(4) = 210 < 220 = n \cdot \Sigma s^2$ (gap = 10).
- Le plus petit-stake $d_0$ (s=1) n'a pas encore gagné au tick 4, créant le déficit transitoire.

**Lecture structurelle** : $B(n)$ n'est **pas** sign-controlled sur les trajectoires atteignables. Il oscille autour de 0, borné en magnitude par $\sqrt{2} \cdot S_0^2$ (Cauchy-Schwarz sur la borne empirique $\Sigma c^2 \leq 2 S_0^2$), mais aucune contrainte cumulative directionnelle.

**Leçon (memo `feedback_verify_property_before_proving.md`)** : cette Hypothèse avait été landée AVANT le screen, en violation de la discipline "screen first". Futur : toute proposition de type "borne cumulative cross-term avec contrôle de signe" doit être screenée avant d'être committée comme Section Hypothesis.

**Disposition** : rolled-back en commits `3debfd0137` + `4693655cf6`.

#### 2.3.2 R-02 — `sigma_csq_sublevel_set` (per-tick Σc² monotonicity, cont. 23)

**Conjecture proposée** : à tout état atteignable avec $\Sigma c^2 \geq S_0^2/2$, le tick suivant ne fait pas croître $\Sigma c^2$.

```rocq
Hypothesis sigma_csq_sublevel_set :
  forall (st : state) (w : delegate) (st' : state),
    wf_state st ->
    max_stake_third_bound st ->
    sum_credits st = 0 ->
    2 * sum_csquared st >= total_stake st * total_stake st ->
    tick order st = Some (w, st') ->
    sum_csquared st' <= sum_csquared st.
```

**Motivation au moment du landing** : per-tick conditionnel, structurellement plus simple que la forme F-02 narrow (h-1 inversion + 4-way combinatorial). Empiriquement supporté par `lyapunov_boundedness_screen.ml` (624M ticks, bucket $[0.50, 0.75) \cdot S_0^2$ avg-Δ = −34, bucket $[2.00, \infty) \cdot S_0^2$ EMPTY). Fournissait l'unique dérivation axiom-free (modulo cette Hypothèse) du chain Option B : `phi_a_bound ≤ 4 S_0`, `credit_bound_via_phi_a` $|c_d| \leq 2 S_0$.

**Screen empirique** : `experiments/a2_sweep/sigma_csq_b_signcond_screen.ml` (293 LoC), 4166 trajectoires / 333280 ticks, deux signaux à chaque pré-tick high-regime ($2 \cdot \Sigma c^2 \geq S_0^2$) :

- (A) F-04 elle-même — est-ce que $\Delta(\Sigma c^2) \leq 0$ ?
- (B) Cible intermédiaire — est-ce que $B(st) \leq 0$ ?

**Résultat — refuté à tous les seuils de précondition** :

| Précondition | High-regime ticks | (A) F-04 viol Δ>0 | (B) B>0 viol |
|---|---|---|---|
| `max_stake_third` | 223709 | 79440 (~36 %) | 125064 (~56 %) |
| `multiplicity_bound` | 48736 | 17628 (~36 %) | 25227 (~52 %) |
| `distinct_stakes` | 11350 | **3561 (~31 %)** | 6006 (~53 %) |

**Contre-exemple minimal sous `distinct_stakes`** :
- $S_0 = 15$, stakes $(1, 2, 3, 4, 5)$, $n = 8$, tiebreak identity.
- Trace depuis genèse propre :

  | Tick | Crédits post credit-increment | Winner | Crédits post deduct |
  |---|---|---|---|
  | 1 | $(1, 2, 3, 4, 5)$ | $d_4$ | $(1, 2, 3, 4, -10)$ |
  | 2 | $(2, 4, 6, 8, -5)$ | $d_3$ | $(2, 4, 6, -7, -5)$ |
  | 3 | $(3, 6, 9, -3, 0)$ | $d_2$ | $(3, 6, -6, -3, 0)$ |
  | 4 | $(4, 8, -3, 1, 5)$ | $d_1$ | $(4, -7, -3, 1, 5)$ |
  | 5 | $(5, -5, 0, 5, 10)$ | $d_4$ | $(5, -5, 0, 5, -5)$ |
  | 6 | $(6, -3, 3, 9, 0)$ | $d_3$ | $(6, -3, 3, -6, 0)$ |
  | 7 | $(7, -1, 6, -2, 5)$ | $d_0$ | $(-8, -1, 6, -2, 5)$ |

- À pre-tick-8 : $c = (-8, -1, 6, -2, 5)$, $\Sigma c^2 = 64 + 1 + 36 + 4 + 25 = 130 \geq S_0^2/2 = 112.5$ ✓, $B = +25$.
- Tick 8 : credit-increment → $c = (-7, 1, 9, 2, 10)$, winner $d_4$ (max = 10), deduct → $c = (-7, 1, 9, 2, -5)$, $\Sigma c^2 = 49 + 1 + 81 + 4 + 25 = 160$.
- **$\Delta = +30$** ⟹ Hypothèse réfutée.

**Sweep de seuil** : raising le seuil à $\Sigma c^2 \geq S_0^2$ laisse encore ~14 % de violations. Le bucket devient EMPTY seulement à $K \geq 1.5 \cdot S_0^2$, mais aucune borne séparée $\Sigma c^2 \leq 1.5 \cdot S_0^2$ n'est prouvée (max observé : $1.287 \cdot S_0^2$).

**Lecture structurelle** : la décomposition algébrique per-tick (axiom-free) :

$$\Delta(\Sigma c^2) \;=\; 2 \cdot B + \Sigma s^2 - 2 \cdot S_0 \cdot (c_w + s_w) + S_0^2$$

(où $B = \sum_d c_d \cdot s_d$ est le produit scalaire credit-stake) nécessite **soit** $B \leq 0$ (anti-correlation), **soit** un floor de concentration $c_w + s_w \geq 2 S_0/3$ pour donner $\Delta \leq 0$ sous `max_stake_third`. Le screen montre que le conditionnel "$B \leq 0$ quand $2 \Sigma c^2 \geq S_0^2$" est empiriquement faux (6006 CEs sous `distinct_stakes`). Le floor de concentration sous averaging seul donne seulement $c_w + s_w \geq S_0 / D$, insuffisant pour $D \geq 3$.

**Leçon (memo R-02)** : avg-Δ dans un bucket $\Sigma c^2 / S_0^2$ n'est **pas** un signal suffisant pour une Hypothèse $\forall$-tick — l'énoncé est universel, un seul CE suffit à le refuter. Per-tick max-Δ (ou ∃-tick violation count) est le bon signal empirique pour des Hypothèses $\forall$-tick, à ajouter au template de screening.

**Disposition** : la Hypothèse + les 12 théorèmes gated dessus + l'infrastructure $B = \text{sum\_cross\_cs}$ (~770 LoC) ont été supprimées cont. 44 (commit `8f6e5f7989`). PhiABound.v renommé SwrrInfra.v après nettoyage à 80 % du contenu.

#### 2.3.3 F-05 path 1 — `stride_inv_winner_loser_residual` (Waldspurger pairwise invariant, cont. 11-17)

**Conjecture proposée** : $|c_i \cdot s_j - c_j \cdot s_i| \leq S_0 \cdot (s_i + s_j)$ pour tout couple $(i, j)$ à tout état atteignable.

C'est le port en coordonnées SWRR de l'invariant pairwise de **Waldspurger & Weihl 1995** ("Stride Scheduling", MIT/LCS/TM-528) et **Nieh & Vaill 2001** ("VTRR: Virtual-Time Round-Robin", USENIX ATC). Empiriquement validée à 65 831 970 tick checks / 0 violations sur S0 ∈ [3, 100], D ∈ [2, 12], 5 tiebreaks dont proto-style.

**Implémentation Rocq** : `theories/StrideInv.v` (1166 LoC), axiom-free pour les structures de base (`stride_inv` prédicat, `stride_inv_clean_genesis`, `stride_inv_from_clean_genesis_constructor`).

**Pourquoi RETIRÉ cont. 44** : la fermeture du chain est gated sur une Section Hypothesis `stride_inv_credit_bound` qui est **logiquement équivalente à F-02** (par construction du prédicat + Nemkovych conservation). Le commentaire StrideInv.v:82-88 documente cette équivalence. Donc :
- Pas de gain research-grade ;
- La conclusion ($|c_d| \leq (D-2) s_d + S_0$ non-strict) est strictement plus faible que le $|c_d| < S_0$ strict de la chain DeltaInv (§3).

Net : chemin alternatif redondant. Supprimé pour clarté.

**Observation préservée comme F-05 ouverte** : depuis genèse propre, SWRR est périodique de période exacte $P = S_0$ (i.e., `state_at_step S0 st_entry = st_entry`). Vérifié sur 1.1 M cycle boundaries × 5 tiebreaks / 0 CEs. C'est la propriété cycle-zero de Waldspurger ("At the end of the cycle, every counter is zero"). Reste un open problem structurel ; ne ferme pas F-02 directement (cf. F-06 ci-dessous).

#### 2.3.4 F-06 — cycle-periodicity comme surface de décharge (cont. 44)

**Route candidate explorée** : utiliser l'observation empirique F-05 (`state_at_step order S_0 st_entry = st_entry` depuis genèse propre) comme Hypothèse pour axiomfree-fermer `at_most_zero_case_T_globally` (Prop résiduelle, §3).

**Pourquoi ça ne marche pas** : la périodicité contraint la **clôture** de l'orbite (état au bord $n = S_0$) mais **pas son intérieur**. Une Hypothèse de forme "$state\_at\_step\, S_0\, st_\text{entry} = st_\text{entry}$" est satisfaite par des trajectoires avec des excursions intérieures arbitrairement grandes ($\Delta_d$ arbitrairement négatif pour $0 < n < S_0$). Une contrainte boundary-only ne peut pas algébriquement exclure les violations inner-cycle $\Delta \geq -1$.

Trade-off serait Hypothèse-pour-Hypothèse de même grade research : F-05 cycle-periodicity a le même contenu structurel-reachability que F-02 / `at_most_zero_case_T_globally`, transposé à une surface boundary qui ne décharge pas axiomatiquement la Prop inner-cycle.

**Marqué comme route ruled-out** dans `DIVERGENCE_FINDINGS.md §F-06` pour que les sessions futures ne reproposent pas la même route.

**Leçon générale** : une Hypothèse boundary-only (qui contraint `state_at_step P` pour P fixé) ne peut pas remplacer une Hypothèse inner-trajectory (qui contraint tout état atteignable) sans contenu structurel additionnel.

**MISE À JOUR cont. 76 (2026-05-30) — correction du dossier.** La périodicité a ici été seulement *supposée* comme Hypothèse pour servir de surface de décharge (route écartée à juste titre : boundary ⇏ intérieur — ça reste vrai, et donc **ça ne ferme PAS le prix 2·S0**). Mais la périodicité, en tant que FAIT, n'avait jamais été *prouvée* — et la classer « même grade research que F-02 » était une erreur. Elle est en réalité strictement plus faible : un corollaire GRATUIT de la borne basse déjà prouvée `credit_lower_bound` + l'intégralité des compteurs de wins. Théorème axiom-free `theories/SwrrSpec.v::orbit_periodic_at_total_stake` (cont. 76) : depuis une entrée propre, après `S0 = total_stake` ticks, `k_d(S0) = s_d` pour tout `d` (donc tous les crédits reviennent à 0). Preuve : Nemkovych à `n = S0` donne `c_i(S0) = S0·(s_i − k_i)` ; `credit_lower_bound` donne `c_i(S0) > −S0` ⟹ `s_i − k_i > −1` ⟹ (entiers) `k_i ≤ s_i` ; et `Σ k_i = S0 = Σ s_i` force `k_i = s_i` partout. `Print Assumptions` → Closed ; `Check` : la seule variable de section portée est `order` (pas `at_most_one_near2S0_inv`, pas `R`). **Conséquence pour la route §6.10/§6.12** : l'orbite est désormais un *mot cyclique fini* de longueur `S0` où la lettre `d` apparaît exactement `s_d` fois — l'objet fondateur de la théorie des mots équilibrés / discrépance de Tijdeman, et le bon substrat pour la borne sup résiduelle `A^{(2)} < 2` (qui reste, elle, le mur d'atteignabilité ; cf. probe cont. 75 sup déficit 1.23).

---

## 3. Version actuelle : DeltaInv chain

Après retraite de la forme D-stratifiée et refutation des Hypothèses alternatives, le travail s'est concentré sur le **chain DeltaInv** dans `theories/DeltaInv.v`. Cette section explique la chain et l'état de fermeture actuel.

### 3.1 Le concept Δ

Pour chaque délégué $d$ et chaque tick $n$, on définit :

$$\Delta_d(n) \;:=\; \left\lfloor \frac{n \cdot s_d}{S_0} \right\rfloor - k_d(n)$$

où $k_d(n) = |\{i \in [0, n) : \text{winner}(i) = d\}|$ est le nombre de wins de $d$ sur les $n$ premiers ticks. **$\Delta_d$ mesure le déficit-floor entre les wins observés et le quota stake-proportionnel attendu.**

Identité algébrique fondamentale (axiom-free, lemme `lookup_credit_via_delta` dans DeltaInv.v) :

$$c_d \;=\; r_d - \Delta_d \cdot S_0$$

où $r_d = (n \cdot s_d) \bmod S_0$ est le **résidu modulaire** ($0 \leq r_d < S_0$). C'est l'identité pivot : prouver une borne sur $\Delta_d$ se traduit immédiatement en une borne sur $c_d$.

### 3.2 Le bracket invariant

L'invariant cible est :

$$\Delta_d(n) \in \{0, 1\} \quad \text{pour tout } n, d$$

Si $\Delta_d \in \{0, 1\}$, alors via l'identité $c_d = r_d - \Delta_d \cdot S_0$ avec $0 \leq r_d < S_0$ :
- $\Delta_d = 0 \Rightarrow c_d = r_d \in [0, S_0) \subset (-S_0, S_0)$ ;
- $\Delta_d = 1 \Rightarrow c_d = r_d - S_0 \in [-S_0, 0)$ ; reste à exclure $c_d = -S_0$ (i.e., $\Delta_d = 1 \wedge r_d = 0$) pour avoir le strict bilatéral.

C'est la décomposition en **clauses** :
- **Clause 1** : $\Delta_d \leq 1$ (upper bound).
- **Clause 2** : $\Delta_d \geq 0$ (lower bound).
- **Clause 3** : si $\Delta_d = 1$ alors $r_d > 0$ (boundary clause, pour exclure $c_d = -S_0$ exactement).

### 3.3 La chain en 6 phases

| Phase | Cont. | Contenu | État de fermeture |
|---|---|---|---|
| **Phase 7** | 41 | Définition `bracket_inv_delta_globally st_entry := forall n, bracket_inv_delta_at n st_entry`. Composition avec `bracket_inv_implies_credit_bound` (provient de SwrrSpec.v) pour donner `credit_bound_inv` à tout état atteignable. | axiom-free, all-D |
| **Phase 8** | 41 | Clause 1 axiom-free all-D via analyse modulaire (`r_residue`). Clause 2 axiom-free à $D \leq 3$ sous `no_zero_stakes_at`. | axiom-free conditionnel |
| **Phase 9 partie A** | 43 A | Split du prédicat monolithique en deux Props plus claires : `at_most_zero_case_T_globally` (clause 2 globale) + `at_most_zero_boundary_globally` (clause 3 globale). D=2 axiom-free closure de clause 3 sans `no_zero_stakes_at`. | axiom-free conditionnel |
| **Phase 9 partie B** | 43 B | **UNIFORM-D** axiom-free closure de clause 3 via lemme `credit_strict_lower` : strict $c_d > -S_0$ à tout état atteignable, sans restriction sur $D$, sans `no_zero_stakes_at`. La clé : ré-examen de la preuve §9.5 a révélé que l'hypothèse `length ≤ 2` était introduite mais jamais utilisée ; l'argument inductif (loser : IH + `wf_state` $s_d \geq 0$ ; winner : `winner_credit_plus_stake_pos` axiomfree all-D sous `sum_credits = 0`) est uniformément valide. | **axiom-free unconditional, uniform-D** |
| **Phase 10** | 43 B | Theorem `credit_bound_discharged` : matche la signature de `credit_bound` modulo le seul résidu Prop `at_most_zero_case_T_globally`. Lemma `reachable_in_cycle_implies_state_at_step` fait le pont entre les deux formes d'état (atteignable vs `state_at_step n`). | axiom-free |
| **Phase 11** | 44 | Surface alternative single-state `at_most_one_above_threshold` : "au plus un délégué a $c + s \geq S_0$ à chaque état atteignable". Sémantique : par `pick_winner_max`, ce délégué unique (s'il existe) est nécessairement le winner du tick courant. Théorème axiom-free `at_most_zero_case_T_globally_via_threshold` montre que cette nouvelle Hypothèse implique la précédente. | axiom-free |
| **Phase 12** | 44 | Théorème iff entre les deux surfaces, axiom-free, uniform-D, sans `no_zero_stakes_at` ni `max_stake_third`. Établit que les deux Hypothèses sont **strictement équivalentes** sous clean genesis + wf. Conséquence d'audit : le choix de quelle Hypothèse instancier `credit_bound_discharged` avec est une décision de présentation pure ; coût formel identique. Fermeture future de l'une libère automatiquement l'autre. | axiom-free |

### 3.4 État de la fermeture (post cont. 44, 2026-05-25)

Le théorème top-level fourni par DeltaInv.v est :

```rocq
Theorem credit_bound_discharged :
  forall st_entry,
    is_valid_cycle_entry order st_entry ->
    (forall d, In d st_entry -> d_credit d = 0) ->        (* clean genesis *)
    at_most_zero_case_T_globally st_entry ->              (* ← seul résidu Prop *)
    forall st,
      reachable_in_cycle order st_entry st ->
      credit_bound_inv st.
```

où le seul résidu `at_most_zero_case_T_globally` se définit comme :

```rocq
Definition at_most_zero_case_T_globally (st_entry : state) : Prop :=
  forall n d, In d st_entry -> delta_d n st_entry (d_id d) >= 0.
```

**Trois niveaux de fermeture disponibles** :

1. **Inconditionnelle, $D \leq 3$, sous `no_zero_stakes_at`** : FULLY AXIOM-FREE via `credit_bound_discharged` composé avec `at_most_zero_case_T_globally_at_D3_no_zero` (Phase 9.3). Couvre l'essentiel des configurations production-pertinentes.

2. **Conditionnelle, uniform-D** : `credit_bound_discharged` ou `credit_bound_discharged_via_threshold` (Phase 11.5) modulo Prop `at_most_zero_case_T_globally` ou `at_most_one_above_threshold_globally` (iff). Le résidu Prop est empiriquement validé sur ~12.6 M scénarios (cf. §4).

3. **Strict lower bound $c_d > -S_0$** : `credit_strict_lower` (Phase 9.6) — AXIOM-FREE all-D sans aucune hypothèse de reachability. C'est la moitié inférieure stricte du bracket bilatéral, fermée inconditionnellement.

### 3.5 Quatre angles de fermeture analysés (cont. 44), tous bloqués

Pour fermer `at_most_one_above_threshold_globally` axiomatiquement uniform-D :

- **(a) Composition stride_inv** : la borne stride est satisfaite par les états CE algébriquement-consistants ; ne force pas $K \leq 1$.
- **(b) Backward induction sur la trace** : loser ratchet propage l'ensemble above-threshold à travers les ticks ; IH `at_most_one ∧ c<S_0` ne se préserve pas.
- **(c) Lower-bound algébrique plus serrée** (décomposition $m_0 / m_{1c} / m_{1nc}$) : donne $K \leq m_{1nc} + 1$ ; combiné avec l'identité de conservation $\Sigma \Delta + \Sigma r$, $K = 2$ à $D = 4$ reste admissible.

**Contre-exemple documentant la fausseté de la Lemme LOCALE** (single-tick form) : $D = 4$, $S_0 = 10$, stakes $(3, 3, 3, 1)$, crédits $(8, 8, -9, -7)$. Satisfait `wf` + $\Sigma c = 0$ + $B4$ strict ($3 \cdot 3 < 10$) + $C5$ strict ($-9 > -10$) + stride_inv mais viole `at_most_one_above_threshold` ($d_1, d_2$ distincts above threshold). **Non atteignable depuis genèse propre** (incompatibilité Nemkovych : $n \equiv 6 \pmod 9$ et $n \equiv 3 \pmod 9$ simultanément impossible).

→ Les trois angles butent sur le **même obstacle structurel de reachability** que l'`at_most_zero_case_T_globally` original. Fermer l'une ou l'autre Hypothèse axiomatiquement uniform-D requiert du contenu de reachability équivalent à F-02. L'avantage présentation de Phase 11 (single-state, per-state-testable, sémantiquement interprétable) vient **gratis** — gain strict en présentation, coût formel zéro.

---

## 4. Validation empirique (5 couches post cont. 65)

Bien que la fermeture axiom-free uniform-D reste research-grade, la conjecture est **massivement validée empiriquement**.

| # | Couche | Volume | Outcome |
|---|---|---|---|
| 1 | **Model** `experiments/a2_sweep/credit_neg_s0_screen.ml` | 11.6 M scénarios à $D \in \{2, 3, 4\}$, $S_0 \in [3, 200]$, $4 \cdot S_0$ ticks/scénario, 4 tiebreaks (identity, reverse, parity-then-id, proto-style), toutes compositions positives | 0 CEs |
| 2 | **Mainnet** sweep proto-style 10800-tick sur le validator set live (226 actifs) | 10800 ticks | 0 events A2, $\max\|c\| = 369.4 G < S_0 = 411.6 G$ |
| 3 | **Proto** TC_F02 (cont. 60, `test/test_swrr_proto_conformance.ml`) | 11 cycle-boundaries × 3 délégués = 33 checks | 0 violations |
| 4 | **Model** TC_F02b intra-cycle (cont. 61) | 5 scénarios × 10 cycles × $R = 12$ ticks = 600 post-tick checks | 0 violations |
| 5 | **Proto** TC_C13 under-perturbation (cont. 62) | 5 cycle-boundary probes sous régime alternating-deactivation/reactivation | 0 violations |

**Couche 1 (modèle massif)** : énumération adversaire de toutes les compositions positives de $S_0$ depuis genèse propre. Suite à la screen `credit_neg_s0_screen.ml`, on a aussi `nodup_sweep_extended.ml` qui balaie 358K runs à $S_0 \in [51, 80]$, $D \in [4, 13]$, 5 tiebreaks — 0 CEs sous `max_stake_third_bound`.

**Couche 2 (mainnet)** : applique l'algorithme SWRR proto-style sur la distribution réelle des `bakingPower` du mainnet (226 délégués actifs). La distribution mainnet satisfait trivialement `max_stake_third_bound` (top baker ~10 % de $S_0$).

**Couche 3 (proto cycle-boundary)** : direct PROTO-LAYER empirical validation, bake 10 cycle-ends en `proto_alpha`, lit `Storage.Contract.SWRR_credit` à chaque cycle boundary, asserte strict $-S_0 < c < S_0$. Complète l'inférence indirecte précédente via TC_C1 v1/v2/v3 + TC_C10a/b (conformance position-par-position du modèle extrait avec le proto).

**Couche 4 (model intra-cycle)** : drive `SwrrModel.tick` par-step pour 5 scénarios diversifiés (TC_C1 shape, power-law D=4, equal-stakes D=3, equal-stakes D=4 R%D=0, max-stake-third D=4), asserte F-02 à tout post-tick state. Transfère au proto via la conformance position-par-position.

**Couche 5 (proto under-perturbation)** : exerce le path de deactivation-reset (Def 3.6) + reactivation via `Op.delegation` à travers 2 cycles de chaque. F-02 robuste sous perturbations de cycle confirmé.

### 4.1 Observation TC_F02b — signal pour un futur renforcement d'hypothèse

La quantité $\max(|c|) / S_0$ a été instrumentée par tick à travers les 600 post-tick states. **Observation** : les scénarios à stakes égaux SATURENT à exactement $(D-1)/D$ au premier tick depuis genèse propre :

| Scénario | $D$ | Max ratio observé | Saturation à |
|---|---|---|---|
| `tc_c1_shape` 1M : 2M : 4M | 3 | 0.428 | tick 0, delegate 2, $c = -3 \text{M}$ |
| Power-law $D=4$ 1 : 2 : 4 : 8M | 4 | 0.466 | tick 0, delegate 3, $c = -7 \text{M}$ |
| Equal $D=3$ 1M : 1M : 1M | 3 | **0.666 = 2/3** | tick 0, delegate 0, $c = -2 \text{M}$ |
| Equal $D=4$ $R \div D$ clean | 4 | **0.750 = 3/4** | tick 0, delegate 0, $c = -3 \text{M}$ |
| Max-stake-third $D=4$ | 4 | 0.666 | tick 1, delegate 1, $c = -4 \text{M}$ |

**Mécanisme** : à tick 0 depuis genèse propre, le lowest-id wins le tie sous l'ordre `default_int_order` du modèle ; il reçoit $c = s - S_0 = S_0/D - S_0 = -(D-1) S_0/D$.

**Signal candidat pour renforcement de l'IH** : si on peut prouver $|c_d|/S_0 \leq (D-1)/D$ ou une borne globale $< 1$, on a une hypothèse inductive plus forte qui pourrait débloquer la fermeture axiom-free uniform-D. Cependant, le sweep TC_F02b n'a couvert que 5 distributions de stake ; il faut caractériser le régime high-skew avant de poser cette observation comme hypothèse formelle.

**Sanity check sur un scénario high-skew $D = 3$, $(s_0, s_1, s_2) = (1, 1, 10)$, $S_0 = 12$** (tiebreak lex, plus-petit-id gagne) :

| Tick | $c$ post credit-increment | Winner | $c$ post deduct | $\max\|c\|/S_0$ |
|---|---|---|---|---|
| 1 | $(1, 1, 10)$ | $d_2$ | $(1, 1, -2)$ | $2/12 \approx 0.17$ |
| 2 | $(2, 2, 8)$ | $d_2$ | $(2, 2, -4)$ | $4/12 \approx 0.33$ |
| 3 | $(3, 3, 6)$ | $d_2$ | $(3, 3, -6)$ | $0.5$ |
| 4 | $(4, 4, 4)$ | $d_0$ (tie, lex) | $(-8, 4, 4)$ | $8/12 \approx 0.67$ |
| 5 | $(-7, 5, 14)$ | $d_2$ | $(-7, 5, 2)$ | $7/12 \approx 0.58$ |
| 6 | $(-6, 6, 12)$ | $d_2$ | $(-6, 6, 0)$ | $0.5$ |
| 7 | $(-5, 7, 10)$ | $d_2$ | $(-5, 7, -2)$ | $7/12 \approx 0.58$ |
| 8 | $(-4, 8, 8)$ | $d_1$ (tie, lex) | $(-4, -4, 8)$ | $8/12 \approx 0.67$ |
| 9 | $(-3, -3, 18)$ | $d_2$ | $(-3, -3, 6)$ | $0.5$ |
| ... | $d_2$ continue jusqu'à | ... | ... | ... |
| 12 | $(0, 0, 12)$ | $d_2$ | $(0, 0, 0)$ | $0$ ← cycle-periodicity $P = S_0$ |

**Ratio max sur le cycle complet $= 8/12 = 2/3 = (D-1)/D$ pour $D = 3$.** Ce scénario asymétrique high-skew ne dépasse PAS la borne du sous-cas symétrique. Donc **la borne $(D-1)/D$ pourrait être plus robuste que le simple sous-cas symétrique**, mais ce n'est pas formellement établi : il faudrait un sweep adversaire élargi (TC_F02b extension à plus de distributions, $D$ plus grand, ratios extrêmes type $1{:}1{:}1{:}100$, ou patterns multi-egal) pour soit (a) trouver un contre-exemple, soit (b) renforcer la confiance qu'une borne globale $< 1$ existe.

**Pour formaliser cette observation comme hypothèse inductive**, deux pré-requis : (1) caractériser la borne globale exacte (peut-être $(D-1)/D$, peut-être plus haut) ; (2) prouver qu'elle se préserve sous `tick`. La preuve de préservation requiert probablement un argument multi-cas bracket-aware avec sum-zero — estimation 200–400 LoC. C'est un travail de recherche à part entière, mais qui aurait un payoff direct sur F-02.

---

## 5. Pourquoi on est sur la version actuelle — récapitulatif

1. **La forme D-stratifiée a fondamentalement échoué** : impossible d'atteindre l'axiom-free per-stratum sur un paramètre non-borné. Retirée cont. 41.

2. **Les Hypothèses alternatives plus simples ont été refutées empiriquement** : R-01 (stake-weighted cumulative), R-02 (Σc² per-tick monotonicity), F-04 (parent de R-02), F-05 path 1 (stride_inv logiquement équivalent à F-02), F-06 (cycle-periodicity boundary-only). Tous les contre-exemples documentés ci-dessus.

3. **Le chain DeltaInv fournit une fermeture closed-form** modulo une Prop unique `at_most_zero_case_T_globally`, axiom-free à $D \leq 3$ sous `no_zero_stakes_at`. La surface alternative single-state Phase 11 est gratuitement disponible via l'iff Phase 12.

4. **L'Hypothèse résiduelle est massivement validée empiriquement** : 5 couches, ~12.6 M scénarios totaux + 638 checks proto/model intra-cycle/under-perturbation, 0 violations. Production-safe sous la distribution mainnet courante.

5. **L'ouverture de recherche est circonscrite** : fermer `at_most_zero_case_T_globally` (équivalemment `at_most_one_above_threshold_globally`) axiomatiquement uniform-D. Trois angles analysés et bloqués sur le même obstacle structurel de reachability. Le signal TC_F02b `(D-1)/D` est un candidat de renforcement d'IH à explorer.

---

## 6. Analyse fine du pas inductif (exploration 2026-05-26)

Cette section consolide une exploration de la structure du pas inductif de F-02 : preuve directe de la borne inférieure, double induction pour la borne supérieure, et reformulation en win-counts. Elle identifie précisément la frontière $D \leq 4$ / $D \geq 5$ et l'unique piste non-épuisée.

### 6.1 Preuve directe de $c_d > -S_0$ (sans machinerie Δ)

La borne inférieure admet une preuve directe beaucoup plus simple que le chain DeltaInv §9.6. C'est essentiellement l'argument qu'un ingénieur reconstruit naturellement.

**Lemme**. Sous clean genesis, $\forall n, \forall d, \; c_d^{(n)} > -S_0$. Axiom-free, uniform-D, sans `no_zero_stakes_at`, sans `max_stake_third`.

**Preuve** (induction sur $n$) :

- **Base** : clean genesis $c_d^{(0)} = 0 > -S_0$ (puisque $S_0 > 0$).
- **Pas** : IH $\forall d, c_d^{(n)} > -S_0$ + conservation $\sum c_d^{(n)} = 0$ (P4).
  - Credit-increment : $c'_d = c_d^{(n)} + s_d > -S_0 + s_d \geq -S_0$ (car $s_d \geq 0$). ⟹ tous les $c'_d > -S_0$.
  - Conservation post-c-inc : $\sum_d c'_d = 0 + S_0 = S_0 > 0$.
  - **Sous-claim $c'_w > 0$** (winner) : si $c'_w \leq 0$, alors tous $c'_d \leq 0$, donc $\sum c'_d \leq 0 \neq S_0$. Contradiction. Donc $c'_w > 0$.
  - Winner post-deduct : $c_w^{(n+1)} = c'_w - S_0 > -S_0$. ✓
  - Losers : $c_d^{(n+1)} = c'_d > -S_0$. ✓

C'est exactement le contenu de `credit_strict_lower` mais en ~15 LoC sans passer par $\Delta_d / r_d$. **Recommandation** : ajouter `credit_strict_lower_direct` en Rocq comme variante lisible (les trois ingrédients — P4, sum+argmax, IH preservation — sont déjà des primitives axiom-free).

### 6.2 Double induction pour la borne supérieure : (I1) + (I2)

Pour $c_d < S_0$, l'induction directe ne se préserve pas (le loser monte de $s_d$ par tick sans compensation). Il faut induire simultanément deux invariants :

- **(I1)** $\forall d, c_d^{(n)} < S_0$ (strict upper)
- **(I2)** $|\{d : c_d^{(n)} + s_d \geq S_0\}| \leq 1$ (`at_most_one_above_threshold`)

**Fait clé : (I2) fait tout le travail structurel ; (I1) en découle.** Si (I2) tient au state $n$, l'unique délégué above-threshold $d^*$ (s'il existe) est forcément le winner (son $c' = c_{d^*} + s_{d^*} \geq S_0 > c'_d$ pour tout autre, donc argmax unique). Alors :
- $d^*$ (winner) post-deduct : $c_{d^*}^{(n+1)} = c_{d^*}^{(n)} + s_{d^*} - S_0 < S_0 + S_0/3 - S_0 = S_0/3$ (via (I1)+`max_stake_third`). ✓
- Losers : $c_d^{(n+1)} = c'_d < S_0$ (pas above-threshold par (I2)). ✓

⟹ **(I1) au state $n+1$ découle de (I1)+(I2) au state $n$**, axiom-free. Le seul vrai problème est de préserver (I2).

### 6.3 Préservation de (I2) : ferme à $D \leq 4$, gap à $D \geq 5$

(I2) au state $n+1$ = "au plus un loser avec $c_d^{(n)} + 2 s_d \geq S_0$" (le winner redescend toujours, montré §6.2).

Supposons DEUX losers $d_1, d_2$ violant : $c_{d_i}^{(n)} \geq S_0 - 2 s_{d_i} \geq S_0/3$ (sous `max_stake_third`).

Le winner $w$ de tick $n+1$ : $c'_w \geq c'_{d_i} \geq S_0 - s_{d_i} \geq 2S_0/3$, donc $c_w^{(n)} \geq S_0/3$.

⟹ **trois délégués distincts** ($d_1, d_2, w$) à $c^{(n)} \geq S_0/3$, somme $\geq S_0$. Les $D - 3$ restants : somme $\leq -S_0$, chacun $> -S_0$ (par §6.1).

| $D$ | $D-3$ restants | Verdict |
|---|---|---|
| 3 | 0 (les trois SONT tous) : somme $\geq S_0 \neq 0$ | **contradiction** ✓ |
| 4 | 1 restant, doit être $\leq -S_0$ mais $> -S_0$ | **contradiction** ✓ |
| $\geq 5$ | $\geq 2$ restants splittent $\leq -S_0$, chacun $> -S_0$ | **faisable — gap** 🟡 |

**Le gap à $D \geq 5$ est exactement le résidu research-grade F-02.** L'obstruction : assez de délégués "réservoir" (chacun $> -S_0$) pour absorber le déficit sans contradiction.

### 6.4 Pourquoi renforcer l'IH échoue (régression infinie)

Définissons $A_k^{(n)} = \{d : c_d^{(n)} \geq S_0 - k s_d\}$. (I2) = $|A_1| \leq 1$. Préserver (I2) demande de contrôler $|A_2|$ ; préserver "$|A_2| \leq c$" demande $|A_3|$ ; etc. **Le seuil baisse de $s_d$ par tick remonté.** Quand $k \to \infty$, $S_0 - k s_d \to -\infty$, donc $A_k \to$ tous les délégués ⟹ $|A_k| \leq 1$ FAUX pour $k$ grand.

**Régression infinie** — même piège structurel que la D-stratification (cf. §2.2), transposé à la dimension "seuil". Un invariant LOCAL ne peut pas se renforcer ; il faut un invariant GLOBAL sur tous les ticks (= `at_most_zero_case_T_globally`).

### 6.5 Observation : collision de crédit inter-stakes

Depuis clean genesis, **deux délégués de stakes DIFFÉRENTS peuvent atteindre le même crédit** à un tick $0 < t < R$.

Relation structurelle (Nemkovych) : $c_d^{(t)} = t s_d - k_d S_0$. Collision $c_i = c_j$ ssi $t(s_i - s_j) = (k_i - k_j) S_0$ (diophantienne).

**Exemple** : $D = 5$, $S_0 = 12$, stakes $(3, 1, 3, 3, 2)$ (toutes $< S_0/3 = 4$). Au tick 6, $d_0$ (stake 3) et $d_1$ (stake 1) ont tous deux $c = -6$.

**Conséquence pour le proof** : la collision inter-stakes ne crée PAS de tie d'argmax (car $c_i + s_i \neq c_j + s_j$ si $s_i \neq s_j$), mais elle montre que **l'analyse "par classe de stake" est insuffisante** — les trajectoires credit-space se croisent même entre stakes différents. C'est pourquoi DeltaInv raisonne en **win-counts $\Delta_d$** plutôt qu'en crédits bruts : les crédits ont des collisions inter-stakes parasites, les win-counts vs quota sont l'invariant "propre".

**Trois équivalences à ne pas confondre** :
| Critère | Nom | Rôle |
|---|---|---|
| même $s_d$ | classe de stake (multiplicité) | `stake_multiplicity_bound` |
| même $c_d$ | collision de crédit | (rien — invisible pour le tiebreak) |
| même $c_d + s_d$ | **ensemble ex-aequo argmax** | **détermine qui gagne + above-threshold** |

### 6.6 Reformulation win-count : la file de déficit

Posons le **déficit relatif au quota du tick suivant** :
$$D_d^{(n)} = \frac{(n+1) s_d}{S_0} - k_d^{(n)} = \frac{c_d^{(n)} + s_d}{S_0}$$

**Trois faits propres** :
1. **Conservation** : $\sum_d D_d^{(n)} = (n+1) - n = 1$. Le déficit total vaut exactement 1.
2. **above-threshold** ⟺ $D_d \geq 1$.
3. **(I2)** = "au plus un délégué détient l'unité de déficit".

**Dynamique** (winner = argmax $D_d$) :
| Acteur | $\Delta D_d$ par tick | Sous `max_stake_third` |
|---|---|---|
| Winner | $\frac{s_w}{S_0} - 1$ | chute de $\geq 2/3$ |
| Loser | $\frac{s_d}{S_0}$ | monte de $\leq 1/3$ |

- **Winner redescend toujours** : $D_w^{(n)} < 4/3$ (via (I1)+M), chute $\geq 2/3$ ⟹ $D_w^{(n+1)} < 2/3 < 1$. ✓
- **Loser franchit** ssi $D_d^{(n)} \geq 1 - s_d/S_0 \geq 2/3$. ⟹ même gap (seuil abaissé).

La fermeture par conservation + $D_d > -1$ donne $D \leq 3$ ; en ajoutant le winner haut, $D \leq 4$. **Isomorphe à l'analyse en crédits — même frontière.**

**Le contenu manquant** : borner le nombre de délégués "réservoir profond" ($D_d \approx -1$ ⟺ $c_d \approx -S_0$ ⟺ sur-sélectionnés de presque 1 = winners récents fréquents). Tentative de comptage : sur-sélection totale = sous-sélection totale (sum-zero) ; si $m$ délégués sur-sélectionnés de $\geq \beta$, sous-sélection totale $\geq m\beta$ ; mais la sous-sélection par délégué n'est bornée que par $< 1$ = **la conjecture elle-même**. Circulaire.

### 6.7 La reformulation la plus propre — et la piste non-épuisée

> **F-02 ⟺ "la file de déficit ne dépasse jamais 1 membre"**, où le déficit total est conservé à 1, le winner (tête) chute de $\geq 2/3$, les losers montent de $\leq 1/3$. L'obstruction est de borner le **deuxième-max déficit $< 1$** (le max peut être $\geq 1$ : c'est le winner courant).

C'est l'énoncé "**second-max deficit $< 1$**" sous dynamique glouton-argmax + $\sum D_d = 1$. C'est une propriété de **fairness gloutonne** : la sélection argmax garde la file courte. La littérature stride-scheduling (Waldspurger & Weihl 1995) capture la borne PAIRWISE mais pas la borne stricte single-delegate.

**Piste non-épuisée** (pas dans les 4 angles cont. 44) : argument de Lyapunov/amortized sur le **second-max déficit** sous la dynamique propre (winner $-2/3$, losers $+1/3$, $\sum = 1$). Probabilité de fermeture incertaine, mais c'est la première piste vraiment nouvelle.

### 6.8 Observations multi-class (cohérence interne des préconditions)

- **`stake_multiplicity_bound` interdit 2 multi-classes pures** : si 2 délégués à $S_0/6$ + tous les autres à un stake uniforme $t$, alors $(D-2) t = 2S_0/3$ mais la contrainte demande $3(D-2)t \leq S_0$, soit $2S_0 \leq S_0$ — faux. **Au moins un singleton est requis.**
- **Drainage de multi-class** : les members d'une multi-class (même stake + même crédit) sont synchronisés et se désynchronisent un par un via le lex quand ils deviennent ex-aequo argmax. Empiriquement, ils catch-up et gagnent AVANT d'atteindre le seuil (sous `stake_multiplicity_bound`, leur rate de climbing est dominé). Donc **`at_most_one_above_threshold` semble tenir même au pire-cas multi-class** — pas besoin de reformuler la conjecture en "multi-class drainante".
- **Cas de base trivial** : à tick 1, $c'_d = s_d$. above-threshold ssi $s_d \geq S_0$ — impossible sous `max_stake_third`, et au plus un délégué possible même sans (deux à $\geq S_0$ donneraient somme $> S_0$). (I2) tient trivialement à tick 1.

### 6.9 Synthèse de la frontière

| Composant | Statut |
|---|---|
| $c_d > -S_0$ (borne inférieure) | ✅ axiom-free uniform-D, **preuve directe §6.1** |
| (I1) découle de (I2) | ✅ axiom-free (via `max_stake_third`) |
| Winner ne franchit jamais le seuil | ✅ axiom-free |
| (I2) loser-case à $D \leq 4$ | ✅ axiom-free (sum-zero + 3-délégués-à-$S_0/3$) |
| (I2) loser-case à $D \geq 5$ | 🟡 **gap = résidu F-02** |
| Renforcement IH local | ❌ régression infinie |
| Reformulation win-count | ✅ propre, mais bute sur le même contenu |
| Piste Lyapunov second-max déficit | ❓ non-épuisée, mais probablement même mur (cf. §6.10) |

### 6.10 Méta : pourquoi TOUS les angles convergent au même mur

Observation centrale de l'exploration 2026-05-26 : **la circularité n'est pas accidentelle, elle est structurelle.** Tout angle tenté jusqu'ici est un certificat LOCAL ; tous échouent pour la même raison.

**Le schéma de circularité** :

> invariant LOCAL (par-state ou par-tick) → admet un **contre-exemple algébrique** (état type-valide : $\sum c = 0$ + bornes prouvées respectées) → ce CE est **non-atteignable** depuis clean genesis (Nemkovych-incompatible) → l'exclure requiert du contenu de **reachability GLOBALE** → la reachability n'est pas capturable localement → retour à F-02.

**Les angles tentés et leur mode d'échec commun** :

| Angle | Forme | Mode d'échec |
|---|---|---|
| F-04 / R-02 ($\Sigma c^2$ Lyapunov per-tick) | invariant local | CE per-tick (avg-Δ masquait), refuté empiriquement |
| R-01 (stake_weighted cumulative $B \leq 0$) | invariant cumulatif | $B$ pas sign-controlled, refuté |
| F-05 path 1 (stride pairwise Waldspurger) | invariant pairwise | gated sur hypothèse $\equiv$ F-02, borne non-stricte |
| F-06 (cycle-periodicity boundary) | contrainte au bord $n=S_0$ | ne contraint pas l'intérieur du cycle |
| Renforcement IH local ($A_2, A_3, \ldots$) | invariant local gradué | régression infinie (§6.4) |
| Win-count second-max déficit | invariant local (reformulé) | même mur — Lyapunov per-tick re-déguisé |
| 4 angles cont. 44 (stride-compo / backward-induction / lb algébrique) | locaux | tous butent sur la même reachability |

**CEs récurrents** (tous algébriquement valides, tous non-atteignables) :
- $(-22, -21, 22, 21)$ stakes $(6,7,8,9)$ $S_0=30$ — CE du pas inductif (§6.3).
- $(8, 8, -9, -7)$ stakes $(3,3,3,1)$ $S_0=10$ — CE R-02 (Nemkovych : $n \equiv 6$ et $n \equiv 3 \pmod 9$ impossible).
- 53924 configs (α,α) case-A à $D=5$ — 0 atteignable sur 358K runs depuis genèse.

**La leçon** : la frontière atteignable/non-atteignable est l'unique information qui ferme F-02, et elle est intrinsèquement globale (trajectoire déterministe depuis $c=0$). Aucun outil local ne la capture. **Ne PAS re-tenter un invariant local** sous une nouvelle forme — c'est garanti de buter au même endroit.

**La seule direction non-circulaire** : caractériser EXACTEMENT l'ensemble des win-count vectors $(k_d^{(n)})$ atteignables (combinatoire via la relation de Nemkovych $c_d = n s_d - k_d S_0$ + la contrainte que chaque tick incrémente le $k$ de l'argmax-déficit), puis prouver la borne sur cet ensemble caractérisé. Ce n'est PAS un invariant inductif — c'est une caractérisation de reachability. Dur, mais hors de la boucle.

### 6.11 Prompt de reprise (session fraîche)

État au gel (2026-05-26) : exploration complète, aucune closure nouvelle, compréhension de la frontière nettement améliorée. Position projet pragmatique défendable (hypothèse research-grade + décharge closed-form + axiom-free $D\leq3$ + 5 couches empiriques).

**Si reprise de F-02 en session fraîche** :
- NE PAS re-tenter : tout invariant local (stride, $\Sigma c^2$, stake_weighted, second-max déficit, renforcement IH gradué, **Φ = excès au-dessus de la moyenne**, **descente à seuil fixe sur le compte de hauts**) — voir §6.10 et §6.12, garantis de buter.
- Seule piste non-circulaire : **caractérisation des win-count vectors atteignables** (§6.10 dernier paragraphe). Effort important, payoff incertain.
- Alternative légitime : **figer la position actuelle** (research-grade hypothesis, parfaitement défendable) et passer à du discrétionnaire (F-03, Tier-4 coverage, Monolith generator).
- Gain facile disponible : coder `credit_strict_lower_direct` (§6.1, ~20 LoC axiom-free, lisibilité).

### 6.12 Session 2026-05-27 — déroulé de la preuve à la main, localisation du mur, fantôme

Session menée selon une méthode explicite : **dérouler « jamais 2 above » à la main** (pas en Rocq, pour ne pas réutiliser machinalement les lemmes nommés de StrideInv/SwrrInfra/DeltaInv et retomber dans les ornières), depuis la sémantique brute, jusqu'au point coincé ; **regarder le contexte** ; demander **« pourquoi l'atteignabilité rend ça vrai »**. Aucune closure nouvelle, mais le mur est localisé concrètement et le résidu reformulé proprement.

**(1) La preuve déroulée.** Objets : crédits $c_d$, stakes $s_d$, $S=\sum_d s_d$, $3s_d\le S$. **Priorité** $\pi_d := c_d+s_d$ (ce que le gagnant maximise). **above** $\iff \pi_d \ge S$. Deux faits élémentaires re-dérivés (pas importés) :
- **C (conservation)** : $\sum_d c_d=0$ à tout tick ⟹ $\sum_d \pi_d = S$, donc la moyenne des priorités est $S/D$, **fixe**.
- **L (borne basse)** : post-win $c_W = (\text{priorité max}) - S \ge S/D - S$ (argmax $\ge$ moyenne, via C), puis remonte ⟹ **$c_d > -S$ partout** (et $\ge -S(D-1)/D$).

IH portée : **(I1)** tous $c_d<S$ ; **(I2)** ≤1 above. I1 se préserve gratuitement et **tue le cas parasite « le gagnant reste above »** (sinon il faudrait $c_W\ge 4S/3$). Pas : le gagnant redescend toujours, donc *above à $n+1$ = #{non-gagnants franchisseurs, $c_e+2s_e\ge S$}*. Cas A (l'unique above = le gagnant) et Cas B (zéro above) : **mauvais ssi ≥2 franchisseurs**.

**(2) Le mur, exact.** Deux franchisseurs $d_1,d_2$ + le gagnant $w$ = **trois délégués DISTINCTS** ($d_i\ne w$ par définition de franchisseur ; $d_1\ne d_2$) à priorité $\ge 2S/3$, somme $\ge 2S$. Par C, les $D-3$ autres somment (en priorité) à $\le S-2S=-S$, chacun $>-S$ (L). **Ferme $D\le4$** (pas assez de réservoirs : à $D=4$, un seul $>-S$ ne peut sommer $\le -S$). **Mur à $D\ge5$** : $D-3\ge2$ réservoirs absorbent.

**Cible exacte du résidu (ne pas sur-renforcer)** : « aucun état atteignable n'a deux non-gagnants $d_1,d_2$ avec $c_{d_i}+2s_{d_i}\ge S$ ». PAS « jamais 3 délégués à priorité $\ge 2S/3$ » (sans doute atteignable avec petits stakes — un délégué à priorité $2S/3$ n'est franchisseur que si $s\ge S/3$ — donc trop fort, risque de prouver un faux). L'« absorption » des réservoirs n'est pas un choix : elle est **forcée par C** dès que les 3 hauts existent.

**(3) Descente d'un cran ($n\to n-1$), déroulée — échoue.** Carte arrière sur les priorités : non-gagnant $\pi_d^{(n-1)}=\pi_d^{(n)}-s_d$ ; gagnant $\pi_W^{(n-1)}=\pi_W^{(n)}+S-s_W$ ; $W$ = argmax à $n-1$. Le dernier gagnant $W$ est un réservoir à $n$ (vient de crasher) ; en remontant il **se dé-crashe** et redevient l'argmax. Résultat : l'état $n-1$ a **QUATRE délégués à priorité $\ge S/3$** (les 3 hauts redescendus de $\le s_h$ + $W$ dé-crashé) + un réservoir plus profond. **Cohérent, aucune contradiction.** Deux **modes d'échec** localisés :
- **(a) érosion du seuil** : $2S/3 \to S/3$ par cran remonté (les hauts perdent leur stake $\le S/3$) → en ~2 crans le seuil tombe à 0, condition « haut » vide. Saveur de la régression §6.4.
- **(b) dé-crash** : remonter ajoute un haut (le gagnant dé-crashé), donc le **compte de hauts croît à l'envers** (3→4). En avant, le gagnant crashe à un **minimum extrême** — saveur R-02.
Une descente à seuil fixe / sur le compte de hauts se **dilue** et n'atteint jamais la genèse.

**(4) Φ (excès au-dessus de la moyenne) réfuté.** $\Phi=\sum_d(\pi_d-S/D)^+$, conçu pour « ne voir que le haut » (neutraliser (b)). Test décisif — 5-cycle équilibré $D=5$, $s_d=1$, $S=5$ (moyenne 1, above $\iff \pi\ge5$) :

| état | $\pi$ | Φ | above |
|---|---|---|---|
| 0 | $(1,1,1,1,1)$ | 0 | 0 |
| 1 | $(-3,2,2,2,2)$ | 4 | 0 |
| 2 | $(-2,-2,3,3,3)$ | 6 | 0 |
| 3 | $(-1,-1,-1,4,4)$ | 6 | 0 |
| 4 | $(0,0,0,0,5)$ | 4 | 1 |

Φ $=0\to4\to6\to6\to4\to0$ : **croît depuis genesis, non-monotone, gros ($1.2S$) pour des états parfaitement sûrs**. Non-monotone ⟹ inutilisable comme certificat d'inatteignabilité. Même mode que R-02 : les états sûrs *sont* étalés (le crash fabrique l'étalement à chaque tick). Le « ne voir que le haut » ne neutralise pas (b) car le crash alimente Φ via la remontée des autres au-dessus de la moyenne.

**(5) Le fantôme — proposition de fin de session, et le bon contenant.** Idée : porter la **trajectoire entière** (crédits + priorités + suite des gagnants $W_0..W_{t-1}$) comme **état fantôme** ; le caractériser ; en déduire ≤1 above. Par construction le fantôme ne parle que de trajectoires réelles → échappe au mur des invariants d'état.
- **Précision** : l'effet du fantôme sur l'état *courant* s'effondre sur $(k_d,t)$ via Nemkovych ($c_d=t\,s_d-k_d\,S$, $k_d$=#wins). L'état ne dépend PAS de l'ordre des wins. Donc le contenu que le fantôme a **en plus** = **l'ordre des wins**, qui ne change pas l'état courant mais **décide l'atteignabilité** de ce $(k_d)$.
- **Honnêteté** : « caractériser le fantôme » = la caractérisation combinatoire dure de §6.10, **pas un raccourci**. Si le résumé porté est juste $(k_d)$ + « ≤1 en retard d'un tour », l'induction est isomorphe à celle déjà faite → même mur.
- **Pourquoi c'est néanmoins le bon contenant** : c'est le **seul endroit où vit un invariant temporel/relationnel** (« suite des gagnants équilibrée », « écart entre wins consécutifs de $d$ borné », « derniers-temps-de-win étalés ») — qu'aucun prédicat d'état ne peut exprimer, et où vit l'atteignabilité.
- **Formulation propre du résidu** : la suite des gagnants du glouton « plus grand déficit » a-t-elle une **discrépance unilatérale du second ordre** — au plus un délégué à déficit-prochain-tick $(t{+}1)p_d-k_d \ge 1$, sous $\max_d p_d\le 1/3$ — sachant $\sum_d$ (déficit) $=1$ ? C'est exactement le cadre **président tournant / mots équilibrés (Tijdeman)**. Issue : soit théorème connu (porter la preuve, `max_stake_third` devient l'ingrédient essentiel), soit réfutable (et la route I2 meurt — voir gate correctness ci-dessous).

**(6) Gate correctness à ne pas oublier.** « Jamais 2 above » (I2) est **strictement plus forte** que la borne-crédit balayée empiriquement (11.6M) — témoin statique : deux délégués à crédit $0.7S$, stakes $0.3S$ → crédits $<S$ mais 2 above. Et c'est une preuve-*route* : I2 ⟹ I1 ; si I2 est faux sur l'orbite, la route meurt même si F-02 (borne-crédit) tient. **Avant gros investissement : confirmer empiriquement que I2 tient sur l'orbite**, distinctement de la borne-crédit.

**Prochaine étape naturelle** : (i) littérature chairman-assignment/balanced-words — la borne unilatérale du glouton sous $\max p\le 1/3$ est-elle connue ? ; (ii) confirmer I2 sur l'orbite (ciblé). Si (i) donne un théorème, on porte sa technique (probablement temporelle, vivant dans le fantôme). Sinon, position de repos toujours défendable (§6.11).

**RÉSOLUTION cont. 77 (2026-05-30) — (i) tranchée, (ii) déjà faite (probe cont. 75).** (ii) : I2@2·S0 ✅ (probe : `#{c+s≥2S0}=0`), I2@S0 ❌ (max 2). (i) : la règle EST l'ordonnancement **proportionate-fair uniprocesseur / "emptiest-bucket-first"** (= max-déficit, `p=1`) ; littérature = Adler–Berenbrink–Friedetzky–Goldberg–Goldberg–Paterson, SPAA 2003 (+ Pfair/EPDF Baruah, Surplus Fair Scheduling). Borne SERRÉE, robuste au tie-break, du déficit = **harmonique `H(D)`** (`Xᵢ ≥ −(H(n)+p−1)`, `p=1`) ⟹ `c ≤ H(D)·S0`. Or `H(3)=1.83<2` mais `H(4)=2.083>2`, mainnet `H(216)≈5.95` : **la borne littérature dépasse `2·S0` pour `D≥4`** — donc PAS de théorème portable donnant `<2`. Le pire-cas `H(D)` (Thm 2) exige un ratio de poids extrême (un bucket de poids≈1) que `max_stake_third` INTERDIT ; donc `<2` est un phénomène-`max_stake_third` hors de la théorie générale (proto 1.23<2, non prouvé). Bonus : leur borne FACILE `Xᵢ≤A+1=1` (surplus≤1) = exactement notre `credit_lower_bound` prouvé ; et notre `at_most_one_near2S0_at_D5` (D≤5) bat déjà le portage de leur Thm 1 (`<2` seulement D≤3) car il utilise le cap. **Verdict : la branche (i) → « sinon, position de repos défendable §6.11 », avec une caractérisation du mur désormais ancrée littérature (`H(D)` = plafond robuste au tie-break ; seul le cap le ramène sous 2, étape non prouvée).** Détail : `notes/DYNAMICAL_ATTACK.md` cont. 77.

---

## 7. Annexe — Glossaire technique

| Terme | Définition |
|---|---|
| **$D$** | Ensemble des délégués actifs au cycle courant. $\|D\| = n$. |
| **$s_d$** | Stake du délégué $d$ pour le cycle. Entier $\geq 0$. Représente `stake_weight` proto-side. |
| **$c_d$** | Crédit SWRR du délégué $d$. Entier (peut être négatif). Persisté dans `Storage.Contract.SWRR_credit`. |
| **$S_0$** | $\sum_d s_d$. Stake total actif. Proto's `total_stake_weight`. |
| **$R$** | Blocs par cycle. 10800 sur mainnet. |
| **`tick`** | Transition d'un pas SWRR. Phase 1 : $c_d \mathrel{+}= s_d$. Phase 2 : $i^* = \arg\max c$, $c_{i^*} \mathrel{-}= S_0$. |
| **`state_at_step n st`** | Résultat de $n$ ticks consécutifs appliqués à $st$. |
| **`reachable_in_cycle st_entry st`** | $\exists n \in [0, R), \; st = \text{state\_at\_step}\, n\, st_\text{entry}$. |
| **`is_valid_cycle_entry st`** | Clean genesis : tous les crédits sont zéro + `max_stake_third` + `stake_multiplicity_bound`. |
| **`wf_state st`** | $\forall d, s_d \geq 0$, ids uniques, $S_0 > 0$. |
| **`max_stake_third`** | $\forall d, 3 s_d \leq S_0$. Borne BFT de Tenderbake. |
| **`stake_multiplicity_bound`** | $\forall d, 3 \cdot \text{mult}(s_d) \cdot s_d \leq S_0$. Plus fort que `max_stake_third`. |
| **`no_zero_stakes_at st`** | $\forall d, s_d > 0$ (i.e., pas de délégué actif au stake 0). |
| **$\prec_D$** | Ordre total abstrait sur $D$ pour départage des ties. Concrètement réalisé par "premier dans `credit_list`" proto-side. |
| **`Selected_bakers c`** | `FallbackArray` de longueur $R$ stockant les bakers précomputés pour le cycle $c$. Storage : `Storage.Stake.Selected_bakers`. |
| **`get_baker level round`** | Lookup `Selected_bakers[(cycle_position + 3·round) mod R]`. |
| **$\Delta_d(n)$** | $\lfloor n \cdot s_d / S_0 \rfloor - k_d(n)$. Déficit-floor (ENTIER) entre wins observés et quota proportionnel. Coordonnée de DeltaInv ; $c_d < S_0 \iff \Delta_d \geq 0$. |
| **$D_d^{(n)}$** (§6.6) | $\frac{(n+1) s_d}{S_0} - k_d(n) = \frac{c_d + s_d}{S_0}$. Déficit RÉEL relatif au quota du tick suivant. ⚠️ Ne pas confondre avec $D$ = ensemble des délégués. $\sum_d D_d = 1$ ; above-threshold $\iff D_d \geq 1$. |
| **$r_d(n)$** | $(n \cdot s_d) \bmod S_0$. Résidu modulaire. |
| **$k_d(n)$** | Wins du délégué $d$ sur les $n$ premiers ticks. $\sum_d k_d = n$. |
| **`credit_bound_inv st`** | $\forall d \in st, -S_0 < c_d < S_0$. |
| **`at_most_zero_case_T_globally st_entry`** | $\forall n, \forall d, \Delta_d(n) \geq 0$. Prop résiduelle de DeltaInv Phase 10. |
| **`at_most_one_above_threshold st`** | À tout state, au plus un délégué satisfait $c + s \geq S_0$. Surface alternative single-state Phase 11. |
| **Section `Hypothesis`** | Précondition Rocq qui est déchargée dans la signature de chaque théorème dépendant à la fermeture de la Section. `Print Assumptions` retourne "Closed under the global context" même si le théorème dépend de l'Hypothèse — vérifier avec `Check <theorem>` après `End Section`. |

---

## 8. Pointeurs pour aller plus loin

- **Énoncé mathématique** : `SWRRSpec.tex` Lemme 3.1 + Remarque 4.1.
- **Formalisation Rocq** :
  - `theories/SwrrSpec.v` : déclaration de `credit_bound`, théorèmes P1-P4 + Nemkovych.
  - `theories/DeltaInv.v` : la chain de fermeture (Phase 7 → 12).
  - `theories/SwrrInfra.v` : primitives axiom-free partagées (anciennement PhiABound.v).
- **Audit doc** : `findings/DIVERGENCE_FINDINGS.md §F-02` (entrée complète avec section "Discharge route via DeltaInv (Phase 7 → Phase 10)" + "Alternative Hypothesis surface via DeltaInv Phase 11 + Phase 12"). Section §R-01 et §R-02 pour les Hypothèses refutées. Section §F-05, §F-06 pour les routes adjacentes.
- **Screens empiriques** : `experiments/a2_sweep/credit_neg_s0_screen.ml` (couche 1), `mainnet_sweep.ml` (couche 2), `nodup_sweep_extended.ml` (sweep adversaire original).
- **Tests proto-layer** : `test/test_swrr_proto_conformance.ml` — TC_F02 (cont. 60), TC_F02b (cont. 61), TC_C13 (cont. 62).
- **Implémentation proto** : `lib_protocol/swrr_sampler.ml` (en particulier `select_bakers_at_cycle_end` lignes 131-246 pour la boucle, `get_baker` lignes 255-270 pour le lookup).

Pour toute question, contact : Z. Dargaye (Nomadic Labs).
