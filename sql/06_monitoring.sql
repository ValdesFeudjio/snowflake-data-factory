-- ============================================================================
-- MISSION 06 · 06 · OBSERVABILITÉ : runs, étapes, tailles de tables, opérateurs
-- Sources IMMÉDIATES uniquement (journal OPS, INFORMATION_SCHEMA, GET_QUERY_OPERATOR_STATS).
-- SNOWFLAKE.ACCOUNT_USAGE n'est pas utilisé ici : ses vues arrivent avec un délai
-- (jusqu'à 45 min pour QUERY_HISTORY, davantage pour d'autres vues).
-- ============================================================================
USE ROLE DH_M06_OWNER;
USE WAREHOUSE WH_M06_XS;
USE DATABASE DH_M06_FACTORY;

-- Les runs : paramètres, durée totale, volumes, empreinte, contrôles
CREATE OR REPLACE VIEW OPS.V_RUNS AS
SELECT RUN_ID, PRESET, SEED, AS_OF, ANOMALY_RATE, WAREHOUSE_NAME, STATUS,
       STARTED_AT, ENDED_AT,
       DATEDIFF(millisecond, STARTED_AT, ENDED_AT) / 1000 AS DURATION_S,
       ROWS_CORE, FINGERPRINT_CORE, FINGERPRINT_RAW, TESTS_OK, TESTS_TOTAL, ERROR_MESSAGE
FROM OPS.GEN_RUNS;

-- Les étapes : durée de chaque étape et part du temps total du run
CREATE OR REPLACE VIEW OPS.V_STEPS AS
SELECT s.RUN_ID, s.STEP_NO, s.PHASE, s.TARGET, s.QUERY_ID, s.STARTED_AT, s.ENDED_AT,
       DATEDIFF(millisecond, s.STARTED_AT, s.ENDED_AT) / 1000 AS DURATION_S,
       s.ROWS_PRODUCED, s.STATUS, q.DESCRIPTION
FROM OPS.GEN_STEPS s
LEFT JOIN OPS.STEP_SQL q ON q.STEP_NO = s.STEP_NO;

-- La durée par phase (génération des tables propres, copies sources, anomalies, contrôles)
CREATE OR REPLACE VIEW OPS.V_PHASES AS
SELECT RUN_ID, PHASE, COUNT(*) AS NB_ETAPES, SUM(DURATION_S) AS DURATION_S, SUM(ROWS_PRODUCED) AS ROWS_PRODUCED
FROM OPS.V_STEPS GROUP BY RUN_ID, PHASE;

-- Les tailles des tables (lignes et octets compressés) des schémas CORE et RAW_SIM
CREATE OR REPLACE VIEW OPS.V_TABLE_SIZES AS
SELECT TABLE_SCHEMA, TABLE_NAME, ROW_COUNT, BYTES, ROUND(BYTES / POWER(1024, 2), 1) AS MO, LAST_ALTERED
FROM DH_M06_FACTORY.INFORMATION_SCHEMA.TABLES
WHERE TABLE_SCHEMA IN ('CORE', 'RAW_SIM') AND TABLE_TYPE = 'BASE TABLE';

GRANT SELECT ON VIEW OPS.V_RUNS        TO ROLE DH_M06_APP;
GRANT SELECT ON VIEW OPS.V_STEPS       TO ROLE DH_M06_APP;
GRANT SELECT ON VIEW OPS.V_PHASES      TO ROLE DH_M06_APP;
GRANT SELECT ON VIEW OPS.V_TABLE_SIZES TO ROLE DH_M06_APP;

-- ---------------------------------------------------------------------------
-- Requêtes utiles (lecture seule)
-- ---------------------------------------------------------------------------
-- Le dernier run et ses étapes
SELECT * FROM OPS.V_RUNS ORDER BY RUN_ID DESC LIMIT 5;
SELECT STEP_NO, PHASE, TARGET, ROWS_PRODUCED, DURATION_S, QUERY_ID
FROM OPS.V_STEPS WHERE RUN_ID = (SELECT MAX(RUN_ID) FROM OPS.GEN_RUNS WHERE STATUS = 'SUCCES') ORDER BY STEP_NO;

-- Où passe le temps d'une étape ? (générateur, jointures, écriture…)
-- Remplacer <QUERY_ID> par le query_id de l'étape (colonne QUERY_ID ci-dessus).
-- Disponible pour les requêtes des 14 derniers jours (à vérifier dans la doc de GET_QUERY_OPERATOR_STATS).
-- SELECT OPERATOR_TYPE,
--        ROUND(SUM(EXECUTION_TIME_BREAKDOWN:overall_percentage::FLOAT), 1) AS PCT_DU_TEMPS,
--        SUM(OPERATOR_STATISTICS:output_rows::NUMBER) AS LIGNES_PRODUITES
-- FROM TABLE(GET_QUERY_OPERATOR_STATS('<QUERY_ID>'))
-- GROUP BY OPERATOR_TYPE ORDER BY PCT_DU_TEMPS DESC;
