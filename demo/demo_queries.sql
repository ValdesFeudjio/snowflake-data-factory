-- ============================================================================
-- MISSION 06 · FEUILLE DE DÉMO (requêtes de démonstration, à ouvrir dans une feuille Snowsight)
-- Une requête = un moment du script. Lecture seule : rien n'est modifié.
-- Prérequis : la veille, le runbook est joué (00 → 09) et un run DEMO seed 42 a réussi.
-- Les chiffres se LISENT à l'écran : aucun n'est écrit ici à l'avance.
-- ============================================================================
USE ROLE DH_M06_APP;
USE WAREHOUSE WH_M06_XS;
USE DATABASE DH_M06_FACTORY;

-- ----------------------------------------------------------------------------
-- 4.2 · GENERATOR : fabriquer des lignes vides
-- ----------------------------------------------------------------------------
SELECT ROW_NUMBER() OVER (ORDER BY SEQ8()) AS ID
FROM TABLE(GENERATOR(ROWCOUNT => 10));

-- « Dix millions ? Même requête, je change juste le nombre. » (on compte, on n'affiche pas)
SELECT COUNT(*) AS NB_LIGNES
FROM TABLE(GENERATOR(ROWCOUNT => 10000000));

-- ----------------------------------------------------------------------------
-- 4.3 · Le hasard reproductible
-- ----------------------------------------------------------------------------
-- A. RANDOM(42) : à exécuter DEUX fois, et comparer (aucune garantie d'obtenir les mêmes valeurs)
SELECT ROW_NUMBER() OVER (ORDER BY SEQ8()) AS ID,
       UNIFORM(1, 100, RANDOM(42)) AS VALEUR
FROM TABLE(GENERATOR(ROWCOUNT => 5));

-- B. HASH(seed, table, id, champ) : à exécuter DEUX fois, mêmes valeurs à chaque fois
WITH g AS (SELECT ROW_NUMBER() OVER (ORDER BY SEQ8()) AS ID FROM TABLE(GENERATOR(ROWCOUNT => 5)))
SELECT ID, UNIFORM(1, 100, HASH(42, 'ORDERS', ID, 'day')) AS VALEUR
FROM g ORDER BY ID;

-- C. Trois lois sur 100 000 tirages : UNIFORM plat, NORMAL en cloche, ZIPF en traîne
--    (graphique Snowsight : barres, X = TRANCHE, Y = NB)
WITH g AS (SELECT ROW_NUMBER() OVER (ORDER BY SEQ8()) AS ID FROM TABLE(GENERATOR(ROWCOUNT => 100000)))
SELECT 'UNIFORM' AS LOI, UNIFORM(1, 10, HASH(42, 'DEMO', ID, 'u')) AS TRANCHE, COUNT(*) AS NB
FROM g GROUP BY 1, 2
UNION ALL
SELECT 'NORMAL', LEAST(GREATEST(ROUND(NORMAL(5.5, 1.5, HASH(42, 'DEMO', ID, 'n'))), 1), 10), COUNT(*)
FROM g GROUP BY 1, 2
UNION ALL
SELECT 'ZIPF', ZIPF(1.2, 10, HASH(42, 'DEMO', ID, 'z')), COUNT(*)
FROM g GROUP BY 1, 2
ORDER BY LOI, TRANCHE;

-- ----------------------------------------------------------------------------
-- 4.4 · Le calendrier et ses « cases »
-- ----------------------------------------------------------------------------
-- Le poids d'un jour ordinaire et celui du Black Friday (le rapport se lit à l'écran)
SELECT DAY, DAYNAME(DAY) AS JOUR, EVENT_LABEL, W_DOW, W_MONTH, W_EVENT, ROUND(WEIGHT, 3) AS POIDS
FROM REF.CALENDAR
WHERE DAY IN ('2025-02-11', '2025-11-28', '2025-12-01', '2025-12-25')
ORDER BY DAY;

-- Le nombre de cases par jour, dans le dernier run (les plus gros jours en tête)
SELECT DAY, COUNT(*) AS NB_CASES
FROM OPS.DAY_SLOTS
GROUP BY DAY
ORDER BY NB_CASES DESC
LIMIT 10;

-- ----------------------------------------------------------------------------
-- 4.8 · Vérifier à la main, avant de faire confiance
-- ----------------------------------------------------------------------------
-- 1. Le nombre de commandes
SELECT COUNT(*) AS NB_COMMANDES FROM CORE.ORDERS;

-- 2. Les plus grosses journées (le Black Friday doit sortir en tête)
SELECT ORDER_TS::DATE AS JOUR, DAYNAME(JOUR) AS JOUR_SEMAINE, COUNT(*) AS NB_COMMANDES
FROM CORE.ORDERS
GROUP BY 1, 2
ORDER BY NB_COMMANDES DESC
LIMIT 5;

-- … et un mardi de février, pour comparer
SELECT ORDER_TS::DATE AS JOUR, COUNT(*) AS NB_COMMANDES
FROM CORE.ORDERS
WHERE ORDER_TS::DATE = '2025-02-11'
GROUP BY 1;

-- 3. Une commande, et son total recalculé à la main à partir de ses lignes
--    (choisir une commande en ligne à plusieurs lignes)
SET CMD = (SELECT MIN(ORDER_ID) FROM CORE.ORDERS WHERE CHANNEL = 'WEB' AND NB_LINES >= 3);
SELECT LINE_NO, PRODUCT_ID, QUANTITY, LIST_PRICE, DISCOUNT_RATE, UNIT_PRICE, LINE_AMOUNT
FROM CORE.ORDER_ITEMS WHERE ORDER_ID = $CMD ORDER BY LINE_NO;
SELECT o.TOTAL_AMOUNT                           AS TOTAL_DE_LA_COMMANDE,
       (SELECT SUM(LINE_AMOUNT) FROM CORE.ORDER_ITEMS WHERE ORDER_ID = $CMD) AS SOMME_DES_LIGNES
FROM CORE.ORDERS o WHERE o.ORDER_ID = $CMD;

-- 4. Les erreurs volontaires de RAW_SIM, comparées au journal
SET RUN_ID = (SELECT MAX(RUN_ID) FROM OPS.GEN_RUNS WHERE STATUS = 'SUCCES');
SELECT ANOMALY_TYPE, TARGET, NB_ROWS AS INJECTEES
FROM RAW_SIM.ANOMALY_LOG WHERE RUN_ID = $RUN_ID ORDER BY TARGET, ANOMALY_TYPE;

SELECT
  (SELECT COUNT(*) - COUNT(DISTINCT ORDER_ID) FROM RAW_SIM.ORDERS)       AS DOUBLONS_TROUVES,
  (SELECT COUNT(*) FROM RAW_SIM.ORDER_ITEMS WHERE QUANTITY < 0)         AS QUANTITES_NEGATIVES_TROUVEES,
  (SELECT COUNT(*) FROM RAW_SIM.CUSTOMERS WHERE EMAIL IS NULL)          AS EMAILS_VIDES_TROUVES;
-- Les 7 détections complètes sont dans sql/04_raw_sim.sql.
