-- ============================================================================
-- MISSION 06 · 08 · BENCHMARK (À LANCER À LA MAIN, JAMAIS AUTOMATIQUEMENT)
-- Objectif : des durées réelles et reproductibles, avec leurs conditions.
--   ① génération seule (sans écriture) · ② génération + écriture (CTAS) ·
--   ③ validation (les contrôles) · ④ total de la procédure
-- Protocole : 1 run de chauffe non compté, puis 3 runs, on garde la MÉDIANE.
-- Conditions notées : warehouse et taille, cache de résultats désactivé,
-- aucune autre requête en parallèle, preset, seed, date.
-- ============================================================================
USE ROLE DH_M06_OWNER;
USE DATABASE DH_M06_FACTORY;
ALTER SESSION SET USE_CACHED_RESULT = FALSE;     -- aucune réponse servie par le cache de résultats

-- Le benchmark de la génération seule (étape par étape, sans écrire de table)
CREATE TABLE IF NOT EXISTS OPS.BENCH_RESULTS (
  BENCH_AT TIMESTAMP_LTZ, RUN_ID NUMBER, STEP_NO NUMBER, TARGET STRING, MODE STRING,
  WAREHOUSE_NAME STRING, QUERY_ID STRING, DURATION_S FLOAT
);

CREATE OR REPLACE PROCEDURE OPS.BENCH_GENERATION_ONLY(RUN_ID NUMBER)
RETURNS NUMBER
LANGUAGE SQL
EXECUTE AS OWNER
AS
$$
DECLARE
  v_t0 TIMESTAMP_LTZ; v_t1 TIMESTAMP_LTZ; v_sql STRING; v_qid STRING; v_wh STRING; v_n NUMBER DEFAULT 0;
  v_step NUMBER; v_target STRING;
BEGIN
  SELECT CURRENT_WAREHOUSE() INTO :v_wh;
  LET rs RESULTSET := (SELECT STEP_NO, TARGET, SQL_TEXT FROM OPS.GEN_STEPS WHERE RUN_ID = :RUN_ID AND PHASE = 'GEN' ORDER BY STEP_NO);
  LET c CURSOR FOR rs;
  FOR rec IN c DO
    v_step := rec.STEP_NO; v_target := rec.TARGET;
    v_sql := 'SELECT HASH_AGG(*) FROM (' || rec.SQL_TEXT || ')';   -- calcule toutes les lignes, n'écrit rien
    v_t0 := CURRENT_TIMESTAMP();
    EXECUTE IMMEDIATE :v_sql;
    v_qid := LAST_QUERY_ID();
    v_t1 := CURRENT_TIMESTAMP();
    INSERT INTO OPS.BENCH_RESULTS
      SELECT CURRENT_TIMESTAMP(), :RUN_ID, :v_step, :v_target, 'GENERATION_SEULE', :v_wh, :v_qid,
             DATEDIFF(millisecond, :v_t0, :v_t1) / 1000;
    v_n := v_n + 1;
  END FOR;
  RETURN v_n;
END;
$$;

-- ---------------------------------------------------------------------------
-- A. DEMO sur XSMALL (celui de la démonstration)
-- ---------------------------------------------------------------------------
USE WAREHOUSE WH_M06_XS;
ALTER WAREHOUSE WH_M06_XS RESUME IF SUSPENDED;
CALL OPS.GENERATE_DATASET('SMALL', 1, CURRENT_DATE() - 1, 0.005);    -- chauffe : non comptée
CALL OPS.GENERATE_DATASET('DEMO', 42, CURRENT_DATE() - 1, 0.005);    -- mesure 1
CALL OPS.GENERATE_DATASET('DEMO', 42, CURRENT_DATE() - 1, 0.005);    -- mesure 2 (et preuve de reproductibilité : T08a)
CALL OPS.GENERATE_DATASET('DEMO', 42, CURRENT_DATE() - 1, 0.005);    -- mesure 3
SET RUN_LAST = (SELECT MAX(RUN_ID) FROM OPS.GEN_RUNS WHERE STATUS = 'SUCCES' AND PRESET = 'DEMO');
CALL OPS.BENCH_GENERATION_ONLY($RUN_LAST);                            -- génération seule, sur les tables du dernier run
ALTER WAREHOUSE WH_M06_XS SUSPEND;

-- Les médianes des 3 mesures DEMO, étape par étape et par phase (② et ③)
SELECT STEP_NO, TARGET, MEDIAN(DURATION_S) AS MEDIANE_S, MIN(DURATION_S) AS MIN_S, MAX(DURATION_S) AS MAX_S, MAX(ROWS_PRODUCED) AS LIGNES
FROM OPS.V_STEPS
WHERE RUN_ID IN (SELECT RUN_ID FROM OPS.GEN_RUNS WHERE PRESET = 'DEMO' AND SEED = 42 AND STATUS = 'SUCCES' ORDER BY RUN_ID DESC LIMIT 3)
GROUP BY STEP_NO, TARGET ORDER BY STEP_NO;

SELECT PHASE, MEDIAN(DURATION_S) AS MEDIANE_S
FROM OPS.V_PHASES
WHERE RUN_ID IN (SELECT RUN_ID FROM OPS.GEN_RUNS WHERE PRESET = 'DEMO' AND SEED = 42 AND STATUS = 'SUCCES' ORDER BY RUN_ID DESC LIMIT 3)
GROUP BY PHASE;

-- ④ le total de la procédure
SELECT MEDIAN(DURATION_S) AS TOTAL_MEDIAN_S, MIN(DURATION_S), MAX(DURATION_S)
FROM OPS.V_RUNS WHERE PRESET = 'DEMO' AND SEED = 42 AND STATUS = 'SUCCES'
  AND RUN_ID IN (SELECT RUN_ID FROM OPS.GEN_RUNS WHERE PRESET = 'DEMO' AND SEED = 42 AND STATUS = 'SUCCES' ORDER BY RUN_ID DESC LIMIT 3);

-- ① la génération seule, comparée à la génération + écriture du même run
SELECT b.TARGET, b.DURATION_S AS GENERATION_SEULE_S, s.DURATION_S AS GENERATION_ET_ECRITURE_S
FROM OPS.BENCH_RESULTS b JOIN OPS.V_STEPS s ON s.RUN_ID = b.RUN_ID AND s.STEP_NO = b.STEP_NO
WHERE b.RUN_ID = $RUN_LAST ORDER BY b.STEP_NO;

-- Le chiffre qui pourra apparaître dans le titre : la génération + écriture des 2 000 000 de commandes
-- (étape CORE.ORDERS) ou le total de la procédure. On annonce celui qu'on mesure, et on dit lequel.

-- ---------------------------------------------------------------------------
-- B. Les crédits consommés (fenêtre des 3 dernières heures).
--    Exige un rôle avec le droit MONITOR USAGE ou ACCOUNTADMIN (à vérifier sur le compte).
-- ---------------------------------------------------------------------------
-- SELECT WAREHOUSE_NAME, SUM(CREDITS_USED) AS CREDITS
-- FROM TABLE(DH_M06_FACTORY.INFORMATION_SCHEMA.WAREHOUSE_METERING_HISTORY(DATEADD('hour', -3, CURRENT_TIMESTAMP())))
-- WHERE WAREHOUSE_NAME LIKE 'WH_M06%' GROUP BY 1;

-- ---------------------------------------------------------------------------
-- C. BENCHMARK sur MEDIUM : SEULEMENT APRÈS ACCORD (coût : 4 crédits par heure).
--    Estimer d'abord : durée DEMO sur XS × 10 (volume) ÷ 4 (taille) ≈ durée attendue sur MEDIUM.
-- ---------------------------------------------------------------------------
-- ALTER WAREHOUSE WH_M06_BENCH RESUME;
-- USE WAREHOUSE WH_M06_BENCH;
-- CALL OPS.GENERATE_DATASET('BENCHMARK', 42, CURRENT_DATE() - 1, 0.005);
-- ALTER WAREHOUSE WH_M06_BENCH SUSPEND;
-- (Ensuite, régénérer un DEMO sur XS pour revenir au jeu de démonstration.)
