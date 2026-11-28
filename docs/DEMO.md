# Déroulé d'une démonstration (environ 20 minutes)

## La veille

1. Installer les scripts `00` → `07`, puis déployer l'app (`09`), comme dans le [README](../README.md#-démarrage-rapide).
2. `CALL OPS.GENERATE_DATASET('SMALL', 42, CURRENT_DATE() - 1, 0.005);` deux fois : T08a doit passer à OK.
3. `CALL OPS.TEST_ERROR_SCENARIO();` : T10 doit passer à OK.
4. Un run DEMO avec le seed 43, puis un run DEMO avec le seed 42 : T08b passe à OK et le jeu de démonstration est prêt. Résultat attendu : **39 / 39**.
5. Ouvrir l'app une fois et parcourir les 6 pages ; ouvrir `demo/demo_queries.sql` dans une feuille Snowsight.
6. `ALTER WAREHOUSE WH_M06_XS SUSPEND;`

## Pendant la démonstration

| # | Action | Ce qu'on montre |
|---|---|---|
| 1 | `demo_queries.sql` §4.2 : `GENERATOR` | Fabriquer 10 lignes, puis 10 millions, avec la même requête |
| 2 | §4.3 : `RANDOM(42)` contre `HASH(...)` | Le hasard reproductible ; UNIFORM, NORMAL et ZIPF en histogrammes |
| 3 | §4.4 : le calendrier et ses cases | Le poids du Black Friday, la jointure d'égalité |
| 4 | App › Générer : DEMO, seed 42 | Les étapes passent au vert une à une, avec leurs lignes et leurs durées |
| 5 | App › Mesures › `query_id` → Query Profile | Les durées sont mesurées, pas annoncées |
| 6 | App › Explorer, puis §4.8 | Une commande, ses lignes, son parcours web ; le total recalculé à la main |
| 7 | App › Distributions | Black Friday, week-ends, Pareto |
| 8 | App › Qualité | 39 contrôles ; anomalies retrouvées = injectées |
| 9 | App › Générer : seed 42, puis 43 ; Historique | Même empreinte, puis une autre |
| 10 | App › Qualité › scénario d'erreur | Refus clair, rien d'écrit, échec journalisé |

## Après

- `ALTER WAREHOUSE WH_M06_XS SUSPEND;`
- Crédits consommés : Snowsight › Admin › Cost Management.
- Pour revenir au jeu de démonstration : relancer DEMO avec le seed 42 et la même date (même empreinte).
