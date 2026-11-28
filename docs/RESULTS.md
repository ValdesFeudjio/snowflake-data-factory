# Résultats attendus et mesurés

Ce qu'on **doit** observer, et ce qu'on **a** observé. Exécution de référence : **28 novembre 2026**, compte d'essai Enterprise (AWS), warehouse **XSMALL**, preset **DEMO**, seed **42**, date de référence = la veille, taux d'anomalies 0,005. Les données dépendent de la date de référence : relancez sur votre compte pour obtenir vos propres valeurs.

## Volumes

| Table | Attendu | Pourquoi | Mesuré |
|---|---|---|---|
| `CORE.STORES` | 61 exactement | 1 boutique en ligne + 60 magasins | 61 |
| `CORE.CUSTOMERS` | 100 000 exactement | preset | 100 000 |
| `CORE.PRODUCTS` | 20 000 exactement | preset | 20 000 |
| `CORE.CAMPAIGNS` | entre 18 et 27 | 9 modèles × 3 années, filtrés sur la période de 730 jours | 19 |
| `CORE.ORDERS` | 2 000 000 exactement | preset | 2 000 000 |
| `CORE.ORDER_ITEMS` | ≈ 4,34 millions | 1 à 6 lignes par commande (loi 40 / 28 / 16 / 9 / 5 / 2 %) | 4 342 323 |
| `CORE.CUSTOMER_EVENTS` | ≈ 9 millions | 5 événements avant chaque commande en ligne + visites sans achat | 9 272 942 |

## Réalisme (T07) et règles de temps (T05)

| Contrôle | Seuil | Mesuré |
|---|---|---|
| Black Friday / jour médian | > 2 | **5,45** |
| Part des commandes le week-end | 30 à 40 % | **35,1 %** |
| CA des 20 % meilleurs produits | > 50 % | **91,5 %** |
| Croissance octobre N-1 → octobre N | ≈ +15 % (conception : +30 % sur deux ans) | **+15,7 %** |
| Commandes datées avant l'inscription du client | 0 | **0** |

## Intégrité (T02 à T06)

Toutes les valeurs observées valent **0** dans `CORE`.

## Anomalies (T09), taux 0,005

Pour chacun des 7 types, le nombre retrouvé dans `RAW_SIM` est égal au nombre injecté inscrit dans `RAW_SIM.ANOMALY_LOG`. Exemple mesuré : 9 881 doublons, 21 775 quantités négatives, 506 e-mails vides.

## Reproductibilité (T08)

4 runs DEMO avec le seed 42 → **une seule empreinte** ; le seed 43 → une autre empreinte.

## Durées (XSMALL, DEMO)

| Étape | Lignes | Durée |
|---|---|---|
| `OPS.DAY_SLOTS` (calendrier en cases) | 99 995 | 0,9 s |
| `CORE.CUSTOMERS` | 100 000 | 1,2 s |
| `OPS.ORDERS_BASE` | 2 000 000 | **2,9 s** |
| `OPS.ITEMS_BASE` puis `CORE.ORDER_ITEMS` | 4 342 323 | 2,8 s + 2,7 s |
| `CORE.ORDERS` | 2 000 000 | 1,7 s |
| `CORE.CUSTOMER_EVENTS` | 9 272 942 | 4,4 s |
| **Phase GEN** (tables propres) | 15 735 345 | **19,0 s** |
| Phase RAW (copies sources) | | 10,6 s |
| Phase ANOMALY | | 5,2 s |
| Phase QA (39 contrôles) | | 6,4 s |
| **Run complet**, journal compris | | **≈ 61 s** |

Pour des médianes rigoureuses (chauffe, 3 exécutions) : `sql/08_benchmark.sql`.

## Historique des corrections

| Date | Constat | Correction |
|---|---|---|
| 24/11/2026 | L'empreinte variait entre deux runs identiques : montants en `FLOAT`, somme parallèle non déterministe | Montants en `NUMBER(12,2)` |
| 24/11/2026 | Numéros de runs non croissants | Séquence `ORDER` |
| 24/11/2026 | Produit cartésien sur l'étape des lignes de commande (invisible en SMALL) | Étape découpée en `OPS.ITEMS_BASE` puis `CORE.ORDER_ITEMS` |
| 28/11/2026 | Croissance d'environ ×2,3 par an au lieu de +15 % : les commandes tombées avant l'inscription du client étaient retirées plus tard | Le jour suit le calendrier ; le client est tiré parmi les clients déjà inscrits ce jour-là |
