<p align="center">
  <img src="docs/images/banner.png" alt="Snowflake Data Factory · DataHouz" width="100%">
</p>

<p align="center">
  <img alt="Snowflake" src="https://img.shields.io/badge/Snowflake-Scripting-29B5E8?logo=snowflake&logoColor=white">
  <img alt="Streamlit" src="https://img.shields.io/badge/Streamlit-in%20Snowflake-FF4B4B?logo=streamlit&logoColor=white">
  <img alt="Tests" src="https://img.shields.io/badge/tests-39%2F39%20OK-3DDC97">
  <img alt="Reproductible" src="https://img.shields.io/badge/reproductible-m%C3%AAme%20seed%20%3D%20m%C3%AAmes%20donn%C3%A9es-0A1B36">
  <img alt="Licence" src="https://img.shields.io/badge/licence-MIT-lightgrey">
  <img alt="Langue" src="https://img.shields.io/badge/docs-fran%C3%A7ais-06121E">
</p>

<p align="center">
  <a href="#-le-problème-du-client">Problème</a> ·
  <a href="#-larchitecture">Architecture</a> ·
  <a href="#-démarrage-rapide">Démarrage</a> ·
  <a href="#-résultats-mesurés">Résultats</a> ·
  <a href="#-les-tests">Tests</a> ·
  <a href="#-coûts-et-nettoyage">Coûts</a> ·
  <a href="#-limites-et-pistes">Limites</a>
</p>

---

## 🎯 Le problème du client

**ShopNord** *(entreprise fictive)* vend en ligne et dans 60 magasins, en France, en Belgique, en Suisse, au Québec, en Côte d'Ivoire, au Sénégal et au Maroc. Sa nouvelle plateforme Data part en production dans six semaines.

> « On ne peut pas valider une plateforme avec 200 lignes faites à la main, et on n'a pas le droit d'utiliser nos vraies données clients. Il nous faut des millions de données réalistes, cohérentes entre elles, identiques pour toute l'équipe, et une façon simple de les régénérer. »
> — *Head of Data, ShopNord*

<p align="center"><img src="docs/images/enonce.png" alt="L'énoncé de la mission" width="85%"></p>

**Les 7 critères de succès**

| # | Critère | Comment on le prouve |
|---|---|---|
| 1 | 7 tables reliées, zéro donnée réelle | Clients, produits, magasins, campagnes, commandes, lignes, parcours web ; e-mails sur `example.com` |
| 2 | Zéro erreur d'intégrité | Contrôles T02 à T06 : clés, orphelins, règles de temps, montants au centime |
| 3 | Des comportements réalistes | Contrôles T07 : Black Friday, week-ends, produits stars |
| 4 | Reproductible | Contrôle T08 : même seed → même empreinte ; autre seed → autre empreinte |
| 5 | Des anomalies contrôlées | Contrôle T09 : anomalies retrouvées = anomalies injectées |
| 6 | 2 millions de commandes sur le plus petit warehouse | Journal `OPS.GEN_STEPS` : durée et nombre de lignes de chaque étape |
| 7 | Une application sans SQL pour l'équipe | App Streamlit in Snowflake, 6 pages |

---

## 🏗️ L'architecture

<p align="center"><img src="docs/images/architecture.png" alt="Architecture de la Data Factory" width="100%"></p>

Tout se passe **dans Snowflake** : aucune donnée ne sort, aucun serveur à gérer.

```mermaid
flowchart LR
    P[/"Paramètres<br/>taille · seed · date · taux d'anomalies"/] --> G["OPS.GENERATE_DATASET<br/>(procédure)"]
    REF[("REF<br/>calendrier pondéré, pays,<br/>catégories, prix")] --> G
    G --> CORE[("CORE<br/>7 tables propres")]
    CORE --> RAW[("RAW_SIM<br/>copies « sources »<br/>+ anomalies comptées")]
    CORE --> QA[("QA<br/>39 contrôles")]
    RAW --> QA
    G -. journal .-> OPS[("OPS<br/>runs, étapes, durées,<br/>query_id")]
    CORE --> APP["App Streamlit<br/>Data Factory"]
    QA --> APP
    OPS --> APP
```

| Schéma | Rôle |
|---|---|
| `REF` | Les **règles du monde** : calendrier avec le poids de chaque jour (Black Friday, Noël, soldes, week-ends), heures, pays et villes, catégories et fourchettes de prix, modèles de campagnes |
| `CORE` | Les **7 tables propres** et parfaitement reliées : la référence pour les tests fonctionnels et de performance |
| `RAW_SIM` | Les mêmes données **telles qu'elles arriveraient des systèmes sources**, avec 7 types d'erreurs injectées et **comptées** dans `ANOMALY_LOG` |
| `QA` | Les **contrôles** : résultat attendu, résultat observé, statut |
| `OPS` | Le **journal** : chaque étape, son `query_id`, sa durée, son nombre de lignes |
| `APP` | L'application Streamlit in Snowflake |

### Les choix d'architecte

- **Un hasard reproductible.** `RANDOM(seed)` ne garantit pas les mêmes valeurs d'une exécution à l'autre (parallélisme). Chaque tirage utilise donc `HASH(seed, table, identifiant, champ)` comme générateur de `UNIFORM`, `NORMAL` et `ZIPF` : le hasard devient une fonction de la ligne.
- **La saisonnalité par « cases ».** Le calendrier est découpé en 100 000 cases, chaque jour en reçoit un nombre proportionnel à son poids ; une commande tire une case. Une jointure d'égalité, parallélisée, sans boucle.
- **Des montants jamais tirés au hasard.** Les lignes portent le prix et la remise ; le total d'une commande est la **somme** de ses lignes, au centime (`NUMBER(12,2)`, jamais `FLOAT`).
- **Une seule règle de temps.** Le jour suit le calendrier ; le client est tiré (loi de Zipf) **parmi les clients déjà inscrits ce jour-là** : jamais de commande avant l'inscription, et une croissance conforme au calendrier.
- **Pas de couches médaillon.** On ne transforme pas de la donnée : on la **fabrique**. Quatre couches seraient de la décoration.
- **Moindre privilège.** `DH_M06_OWNER` possède tout ; `DH_M06_APP` lit et lance une génération (procédure `EXECUTE AS OWNER`), mais ne peut rien supprimer. Pas d'`ACCOUNTADMIN` au quotidien.
- **Coûts maîtrisés.** Warehouse XSMALL (arrêt après 60 s) ; le warehouse MEDIUM du benchmark ne redémarre **jamais** tout seul (`AUTO_RESUME = FALSE`).

---

## 📁 Le dépôt

```
snowflake-data-factory/
├── sql/
│   ├── 00_preflight.sql            vérifications en lecture seule
│   ├── 01_setup.sql                rôles, warehouses, base TRANSIENT, schémas, droits
│   ├── 02_reference.sql            presets et « règles du monde » (REF)
│   ├── 03_generate_procedure.sql   journal, 24 étapes, OPS.GENERATE_DATASET
│   ├── 04_raw_sim.sql              requêtes de détection des 7 anomalies
│   ├── 05_validation.sql           QA : OPS.RUN_TESTS (39 contrôles) et scénario d'erreur
│   ├── 06_monitoring.sql           vues des runs, étapes, phases, tailles
│   ├── 07_export.sql               export Parquet sur stage interne
│   ├── 08_benchmark.sql            protocole de mesure manuel (chauffe, 3 runs, médiane)
│   ├── 09_deploy_app.sql           stage de l'app et CREATE STREAMLIT
│   └── 99_cleanup.sql              suppression complète, commentée : jamais automatique
├── app/                            application Streamlit in Snowflake (6 pages)
├── tests/T11_droits_manuel.sql     épreuve en direct des droits du rôle de l'app
├── demo/demo_queries.sql           requêtes pour une démonstration en direct
└── docs/
    ├── DEMO.md                     déroulé d'une démonstration
    ├── RESULTS.md                  résultats attendus et mesurés
    └── images/                     bannière, énoncé, architecture, captures
```

---

## 🚀 Démarrage rapide

**Prérequis** : un compte Snowflake (l'essai gratuit suffit, édition Standard ou supérieure) et un utilisateur qui hérite de `USERADMIN`, `SECURITYADMIN` et `SYSADMIN`. Pour l'app : la [Snowflake CLI](https://docs.snowflake.com/en/developer-guide/snowflake-cli/index).

**1. Installer**, dans une feuille SQL Snowsight ou avec la CLI, dans cet ordre :

```bash
for f in 00_preflight 01_setup 02_reference 03_generate_procedure 05_validation 06_monitoring 07_export; do
  snow sql -c <votre_connexion> -f sql/$f.sql
done
```

> ⚠️ `05_validation.sql` doit passer **avant** le premier appel de la procédure, qui lance les contrôles à la fin de chaque génération.

**2. Générer** un premier jeu (environ 1 minute pour le preset DEMO) :

```sql
USE ROLE DH_M06_OWNER;
USE WAREHOUSE WH_M06_XS;
USE DATABASE DH_M06_FACTORY;

CALL OPS.GENERATE_DATASET('SMALL', 42, CURRENT_DATE() - 1, 0.005);   -- 50 000 commandes
CALL OPS.GENERATE_DATASET('DEMO',  42, CURRENT_DATE() - 1, 0.005);   -- 2 000 000 de commandes

SELECT * FROM QA.V_LAST_RUN_TESTS;    -- les 39 contrôles du dernier run
```

| Preset | Clients | Produits | Commandes | Usage |
|---|---|---|---|---|
| `SMALL` | 10 000 | 2 000 | 50 000 | développement |
| `DEMO` | 100 000 | 20 000 | 2 000 000 | démonstration |
| `BENCHMARK` | voir `02_reference.sql` | | | tests de charge, **lancés à la main** |

**3. Déployer l'application** (depuis la racine du dépôt) :

```bash
snow sql -c <votre_connexion> -q "USE ROLE DH_M06_OWNER; CREATE STAGE IF NOT EXISTS DH_M06_FACTORY.APP.APP_STAGE DIRECTORY=(ENABLE=TRUE);"
for f in streamlit_app.py environment.yml datahouz_ui.py; do
  snow stage copy app/$f @DH_M06_FACTORY.APP.APP_STAGE/ --overwrite --no-auto-compress -c <votre_connexion> --role DH_M06_OWNER
done
snow stage copy app/.streamlit/config.toml @DH_M06_FACTORY.APP.APP_STAGE/.streamlit/ --overwrite --no-auto-compress -c <votre_connexion> --role DH_M06_OWNER
snow sql -c <votre_connexion> -f sql/09_deploy_app.sql
```

Puis Snowsight › **Projects › Streamlit › DATA_FACTORY**.

<table>
  <tr>
    <td><img src="docs/images/1_generer.png" alt="Générer"><p align="center"><b>Générer</b> · chaque étape, ses lignes, sa durée</p></td>
    <td><img src="docs/images/2_distributions.png" alt="Distributions"><p align="center"><b>Distributions</b> · saisons, week-ends, Pareto</p></td>
  </tr>
  <tr>
    <td><img src="docs/images/4_qualite.png" alt="Qualité"><p align="center"><b>Qualité</b> · les contrôles et le scénario d'erreur</p></td>
    <td><img src="docs/images/3_mesures.png" alt="Mesures"><p align="center"><b>Mesures</b> · durées et query_id par étape</p></td>
  </tr>
</table>

---

## 📊 Résultats mesurés

Exécution du **28 novembre 2026** · compte d'essai Enterprise · AWS · warehouse **XSMALL** · preset DEMO · seed 42.

| Mesure | Valeur |
|---|---|
| Tables `CORE` | **15 735 345 lignes** (7 tables) |
| 2 000 000 de commandes (`OPS.ORDERS_BASE`) | **2,9 s** |
| Phase de génération des tables propres | 19,0 s |
| Copies « sources » + anomalies | 10,6 s + 5,2 s |
| 39 contrôles | 6,4 s |
| Run complet, journal compris | **environ 1 minute** |
| Contrôles | **39 / 39 OK** |
| Reproductibilité | 4 runs avec le seed 42 → **une seule empreinte** ; seed 43 → une autre |
| Black Friday / jour médian | **5,45** |
| Part des commandes le week-end | **35,1 %** |
| Chiffre d'affaires des 20 % meilleurs produits | **91,5 %** |
| Croissance d'une année sur l'autre (octobre) | **+15,7 %** (conception : +30 % sur deux ans) |
| Commandes datées avant l'inscription du client | **0** |

Détail et protocole : [docs/RESULTS.md](docs/RESULTS.md). Une durée mesurée vaut pour ce warehouse, ce jour-là : relancez `08_benchmark.sql` sur votre compte.

---

## ✅ Les tests

`OPS.RUN_TESTS` tourne automatiquement à la fin de chaque génération et écrit dans `QA.TEST_RESULTS`. **Un contrôle qui n'a pas tourné reste gris, jamais vert.**

| Famille | Ce qu'on vérifie |
|---|---|
| T01 · Volumes | Magasins, clients, produits, commandes, lignes par commande, événements web conformes au preset |
| T02 · Clés | Aucun doublon de clé dans les 7 tables |
| T03 · Champs obligatoires | Aucune valeur nulle interdite |
| T04 · Intégrité | Aucun orphelin : commande → client, magasin, campagne ; ligne → commande, produit ; événement → client, commande |
| T05 · Temps | Pas de commande avant l'inscription, pas de magasin pas encore ouvert, pas de retour avant livraison, pas de date future, pas de produit vendu avant son lancement |
| T06 · Montants | Total de la commande = somme des lignes ; prix payé ≤ prix catalogue ; aucune marge négative |
| T07 · Réalisme | Black Friday > 2 × jour médian ; week-end entre 30 et 40 % ; 20 % des produits > 50 % du CA |
| T08 · Reproductibilité | Même seed → même empreinte (`HASH_AGG`) ; autre seed → autre empreinte |
| T09 · Anomalies | Pour chacun des 7 types : retrouvées dans `RAW_SIM` = inscrites dans `ANOMALY_LOG` |
| T10 · Erreurs | Un preset inconnu est refusé proprement, rien n'est écrit, l'échec est journalisé |
| T11 · Droits | Le rôle de l'app lit les 7 tables et ne possède aucun droit d'écriture direct ; épreuve en direct : `tests/T11_droits_manuel.sql` |
| T12 · Journal | Chaque étape a son `query_id`, sa durée et son nombre de lignes |

---|---|
| T01 | Volumes conformes au preset |
| T02 à T06 | Clés uniques, champs obligatoires, aucun orphelin, règles de temps, montants au centime |
| T07 | Réalisme : Black Friday > 2 × jour médian, week-end entre 30 et 40 %, Pareto > 50 % |
| T08 | Reproductibilité : même seed → même empreinte (`HASH_AGG`), autre seed → autre empreinte |
| T09 | Anomalies : retrouvées dans `RAW_SIM` = inscrites dans `ANOMALY_LOG`, pour chacun des 7 types |
| T10 | Scénario d'erreur : une taille inconnue est refusée proprement, rien n'est écrit, l'échec est journalisé |
| T11 | Droits : le rôle de l'app lit et génère, mais ne peut rien supprimer (`tests/T11_droits_manuel.sql`) |

---

## 💰 Coûts et nettoyage

- Un run DEMO dure environ 1 minute sur XSMALL, soit **environ 0,02 crédit**. Toute une session d'installation, de correction et de tests (une vingtaine de runs, du 28 novembre 2026) a consommé **0,42 crédit**.
- Le benchmark MEDIUM est **manuel** : `08_benchmark.sql` explique comment l'allumer, le mesurer et l'éteindre.
- Après usage : `ALTER WAREHOUSE WH_M06_XS SUSPEND;`
- **Tout supprimer** : `sql/99_cleanup.sql`. Il est entièrement commenté exprès : à décommenter et lancer **seulement sur décision**.

---

## 🧭 Limites et pistes

- **Des données plausibles, pas copiées sur les vraies.** Pour reproduire la forme exacte d'une base réelle, il faut des outils d'apprentissage de distribution, et l'accord du DPO.
- **Des clients très fidèles.** La loi de Zipf concentre beaucoup de commandes sur les plus anciens clients : à plafonner pour certains usages.
- **Une durée vaut pour un warehouse, un jour.** Relancer le benchmark sur votre compte.
- **Pistes** : ranger le générateur dans un pipeline CI, brancher des Dynamic Tables ou dbt sur `RAW_SIM`, ajouter une historisation des clients (SCD 2).

---

## 🎬 Pour aller plus loin

- Les autres projets et vidéos : [github.com/ValdesFeudjio](https://github.com/ValdesFeudjio) · [youtube.com/@datahouz](https://www.youtube.com/@datahouz)
- Documentation Snowflake : [GENERATOR](https://docs.snowflake.com/en/sql-reference/functions/generator) · [UNIFORM](https://docs.snowflake.com/en/sql-reference/functions/uniform) · [ZIPF](https://docs.snowflake.com/en/sql-reference/functions/zipf) · [HASH_AGG](https://docs.snowflake.com/en/sql-reference/functions/hash_agg) · [Streamlit in Snowflake](https://docs.snowflake.com/en/developer-guide/streamlit/about-streamlit)

---

<p align="center">
  <sub>Un projet <b>DataHouz</b> · par <a href="https://www.linkedin.com/in/valdes-feudjio/">Valdes Feudjio</a>, Senior Data Engineer, j'accompagne les entreprises dans leurs projets Data &amp; IA.<br>
  ShopNord est une entreprise fictive ; toutes les données sont synthétiques.<br>
  DataHouz est une marque indépendante. Snowflake et Streamlit sont des marques de leurs propriétaires respectifs.</sub>
</p>
