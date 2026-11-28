-- ============================================================================
-- MISSION 06 · 04 · RAW_SIM : explorer les données « sources » et retrouver les anomalies
-- RAW_SIM est construit par OPS.GENERATE_DATASET (étapes 11 à 27 de OPS.STEP_SQL) :
--   copies de CORE + SOURCE_SYSTEM + INGESTED_AT, puis 7 types d'anomalies injectées
--   et comptées dans RAW_SIM.ANOMALY_LOG.
-- Ce fichier contient les requêtes de DÉTECTION (utilisées par le test T09 et par la démo).
-- Elles serviront de point de départ aux missions sur la qualité des données.
-- Lecture seule.
-- ============================================================================
USE ROLE DH_M06_APP;
USE WAREHOUSE WH_M06_XS;
USE DATABASE DH_M06_FACTORY;

-- Le dernier run réussi et ce qu'il a injecté
SET RUN_ID = (SELECT MAX(RUN_ID) FROM OPS.GEN_RUNS WHERE STATUS = 'SUCCES');
SELECT ANOMALY_TYPE, TARGET, NB_ROWS, RULE FROM RAW_SIM.ANOMALY_LOG WHERE RUN_ID = $RUN_ID ORDER BY TARGET, ANOMALY_TYPE;

-- 1. Commandes en double (même ORDER_ID reçu deux fois)
SELECT COUNT(*) - COUNT(DISTINCT ORDER_ID) AS DOUBLONS FROM RAW_SIM.ORDERS;
SELECT ORDER_ID, SOURCE_SYSTEM, INGESTED_AT FROM RAW_SIM.ORDERS
QUALIFY COUNT(*) OVER (PARTITION BY ORDER_ID) > 1 ORDER BY ORDER_ID, INGESTED_AT LIMIT 10;

-- 2. Commandes datées dans le futur (après la date de référence du run)
SELECT COUNT(*) AS DATES_FUTURES FROM RAW_SIM.ORDERS
WHERE ORDER_TS >= DATEADD(day, 1, (SELECT AS_OF FROM OPS.GEN_RUNS WHERE RUN_ID = $RUN_ID))::TIMESTAMP_NTZ;

-- 3. Clients sans e-mail
SELECT COUNT(*) AS EMAILS_NULS FROM RAW_SIM.CUSTOMERS WHERE EMAIL IS NULL;

-- 4. Codes pays inconnus du référentiel (« Fr », « fr »…)
SELECT COUNTRY_CODE, COUNT(*) AS NB FROM RAW_SIM.CUSTOMERS
WHERE COUNTRY_CODE NOT IN (SELECT COUNTRY_CODE FROM REF.COUNTRIES) GROUP BY 1 ORDER BY NB DESC;

-- 5. Quantités négatives
SELECT COUNT(*) AS QUANTITES_NEGATIVES FROM RAW_SIM.ORDER_ITEMS WHERE QUANTITY < 0;

-- 6. Lignes vers un produit inconnu du catalogue
SELECT COUNT(*) AS PRODUITS_INCONNUS FROM RAW_SIM.ORDER_ITEMS i
LEFT JOIN CORE.PRODUCTS p ON p.PRODUCT_ID = i.PRODUCT_ID WHERE p.PRODUCT_ID IS NULL;

-- 7. Événements arrivés avec au moins 3 jours de retard
SELECT COUNT(*) AS EVENEMENTS_EN_RETARD FROM RAW_SIM.CUSTOMER_EVENTS
WHERE DATEDIFF(hour, EVENT_TS, INGESTED_AT) >= 72;
