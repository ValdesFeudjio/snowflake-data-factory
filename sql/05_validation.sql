-- ============================================================================
-- MISSION 06 · 05 · LES CONTRÔLES (QA)
--   QA.TEST_RESULTS : une ligne par contrôle et par run : attendu, obtenu, statut.
--   Statuts : OK · ECHEC · NON_EXECUTE (jamais « OK » si le contrôle n'a pas pu tourner).
--   OPS.RUN_TESTS(RUN_ID)        : appelée à la fin de chaque génération.
--   OPS.TEST_ERROR_SCENARIO()    : le scénario d'erreur (preset inconnu) pour le contrôle T10.
-- À exécuter AVANT le premier appel de OPS.GENERATE_DATASET.
-- ============================================================================
USE ROLE DH_M06_OWNER;
USE WAREHOUSE WH_M06_XS;
USE DATABASE DH_M06_FACTORY;

CREATE TABLE IF NOT EXISTS QA.TEST_RESULTS (
  RUN_ID NUMBER, TEST_ID STRING, FAMILLE STRING, TEST_NAME STRING,
  EXPECTED STRING, OBSERVED STRING, STATUS STRING, EXECUTED_AT TIMESTAMP_LTZ
);

CREATE OR REPLACE PROCEDURE OPS.RUN_TESTS(RUN_ID NUMBER)
RETURNS NUMBER
LANGUAGE SQL
EXECUTE AS OWNER
AS
$$
DECLARE
  v_preset STRING; v_seed NUMBER; v_as_of DATE; v_rate FLOAT; v_fp NUMBER;
  v_nc NUMBER; v_np NUMBER; v_no NUMBER; v_end TIMESTAMP_NTZ; v_bf DATE; v_n NUMBER;
BEGIN
  SELECT r.PRESET, r.SEED, r.AS_OF, r.ANOMALY_RATE, r.FINGERPRINT_CORE, p.NB_CUSTOMERS, p.NB_PRODUCTS, p.NB_ORDERS
    INTO :v_preset, :v_seed, :v_as_of, :v_rate, :v_fp, :v_nc, :v_np, :v_no
    FROM OPS.GEN_RUNS r JOIN REF.PRESETS p ON p.PRESET = r.PRESET
    WHERE r.RUN_ID = :RUN_ID;
  v_end := DATEADD(day, 1, v_as_of)::TIMESTAMP_NTZ;
  SELECT MAX(DAY) INTO :v_bf FROM REF.CALENDAR
    WHERE EVENT_LABEL = 'Black Friday' AND DAY <= :v_as_of AND DAY >= DATEADD(day, -729, :v_as_of);

  DELETE FROM QA.TEST_RESULTS WHERE RUN_ID = :RUN_ID;

  INSERT INTO QA.TEST_RESULTS (RUN_ID, TEST_ID, FAMILLE, TEST_NAME, EXPECTED, OBSERVED, STATUS, EXECUTED_AT)
  WITH t (TEST_ID, FAMILLE, TEST_NAME, EXPECTED, OBSERVED, STATUS) AS (

    -- T01 · Volumes ---------------------------------------------------------------
    SELECT 'T01a', 'Volumes', 'Magasins', '61', o::STRING, IFF(o = 61, 'OK', 'ECHEC')
      FROM (SELECT COUNT(*) o FROM CORE.STORES)
    UNION ALL SELECT 'T01b', 'Volumes', 'Clients', TO_VARCHAR(:v_nc), o::STRING, IFF(o = :v_nc, 'OK', 'ECHEC')
      FROM (SELECT COUNT(*) o FROM CORE.CUSTOMERS)
    UNION ALL SELECT 'T01c', 'Volumes', 'Produits', TO_VARCHAR(:v_np), o::STRING, IFF(o = :v_np, 'OK', 'ECHEC')
      FROM (SELECT COUNT(*) o FROM CORE.PRODUCTS)
    UNION ALL SELECT 'T01d', 'Volumes', 'Commandes', TO_VARCHAR(:v_no), o::STRING, IFF(o = :v_no, 'OK', 'ECHEC')
      FROM (SELECT COUNT(*) o FROM CORE.ORDERS)
    UNION ALL SELECT 'T01e', 'Volumes', 'Lignes par commande (moyenne)', 'entre 2,0 et 2,4', o::STRING, IFF(o BETWEEN 2.0 AND 2.4, 'OK', 'ECHEC')
      FROM (SELECT ROUND((SELECT COUNT(*) FROM CORE.ORDER_ITEMS) / NULLIF((SELECT COUNT(*) FROM CORE.ORDERS), 0), 3) o)
    UNION ALL SELECT 'T01f', 'Volumes', 'Événements web', '≥ 5 × commandes en ligne (' || w * 5 || ')', o::STRING, IFF(o >= w * 5, 'OK', 'ECHEC')
      FROM (SELECT (SELECT COUNT(*) FROM CORE.CUSTOMER_EVENTS) o, (SELECT COUNT(*) FROM CORE.ORDERS WHERE CHANNEL = 'WEB') w)

    -- T02 · Clés uniques ------------------------------------------------------------
    UNION ALL SELECT 'T02', 'Clés uniques', 'Doublons de clé (7 tables)', '0', o::STRING, IFF(o = 0, 'OK', 'ECHEC') FROM (SELECT
        (SELECT COUNT(*) - COUNT(DISTINCT STORE_ID)    FROM CORE.STORES)
      + (SELECT COUNT(*) - COUNT(DISTINCT CUSTOMER_ID) FROM CORE.CUSTOMERS)
      + (SELECT COUNT(*) - COUNT(DISTINCT PRODUCT_ID)  FROM CORE.PRODUCTS)
      + (SELECT COUNT(*) - COUNT(DISTINCT CAMPAIGN_ID) FROM CORE.CAMPAIGNS)
      + (SELECT COUNT(*) - COUNT(DISTINCT ORDER_ID)    FROM CORE.ORDERS)
      + (SELECT COUNT(*) - COUNT(DISTINCT ORDER_ID, LINE_NO) FROM CORE.ORDER_ITEMS)
      + (SELECT COUNT(*) - COUNT(DISTINCT EVENT_ID)    FROM CORE.CUSTOMER_EVENTS) AS o)

    -- T03 · Champs obligatoires -----------------------------------------------------
    UNION ALL SELECT 'T03', 'Champs obligatoires', 'Valeurs nulles interdites', '0', o::STRING, IFF(o = 0, 'OK', 'ECHEC') FROM (SELECT
        (SELECT COUNT_IF(EMAIL IS NULL OR COUNTRY_CODE IS NULL OR SIGNUP_DATE IS NULL) FROM CORE.CUSTOMERS)
      + (SELECT COUNT_IF(LIST_PRICE IS NULL OR UNIT_COST IS NULL OR CATEGORY IS NULL) FROM CORE.PRODUCTS)
      + (SELECT COUNT_IF(CUSTOMER_ID IS NULL OR STORE_ID IS NULL OR ORDER_TS IS NULL OR TOTAL_AMOUNT IS NULL) FROM CORE.ORDERS)
      + (SELECT COUNT_IF(PRODUCT_ID IS NULL OR QUANTITY IS NULL OR UNIT_PRICE IS NULL) FROM CORE.ORDER_ITEMS)
      + (SELECT COUNT_IF(EVENT_TS IS NULL OR EVENT_TYPE IS NULL OR SESSION_ID IS NULL) FROM CORE.CUSTOMER_EVENTS) AS o)

    -- T04 · Intégrité référentielle -------------------------------------------------
    UNION ALL SELECT 'T04a', 'Intégrité', 'Commande → client', '0 orphelin', o::STRING, IFF(o = 0, 'OK', 'ECHEC')
      FROM (SELECT COUNT(*) o FROM CORE.ORDERS x LEFT JOIN CORE.CUSTOMERS y ON y.CUSTOMER_ID = x.CUSTOMER_ID WHERE y.CUSTOMER_ID IS NULL)
    UNION ALL SELECT 'T04b', 'Intégrité', 'Commande → magasin', '0 orphelin', o::STRING, IFF(o = 0, 'OK', 'ECHEC')
      FROM (SELECT COUNT(*) o FROM CORE.ORDERS x LEFT JOIN CORE.STORES y ON y.STORE_ID = x.STORE_ID WHERE y.STORE_ID IS NULL)
    UNION ALL SELECT 'T04c', 'Intégrité', 'Commande → campagne', '0 orphelin', o::STRING, IFF(o = 0, 'OK', 'ECHEC')
      FROM (SELECT COUNT(*) o FROM CORE.ORDERS x LEFT JOIN CORE.CAMPAIGNS y ON y.CAMPAIGN_ID = x.CAMPAIGN_ID WHERE x.CAMPAIGN_ID IS NOT NULL AND y.CAMPAIGN_ID IS NULL)
    UNION ALL SELECT 'T04d', 'Intégrité', 'Ligne → commande', '0 orphelin', o::STRING, IFF(o = 0, 'OK', 'ECHEC')
      FROM (SELECT COUNT(*) o FROM CORE.ORDER_ITEMS x LEFT JOIN CORE.ORDERS y ON y.ORDER_ID = x.ORDER_ID WHERE y.ORDER_ID IS NULL)
    UNION ALL SELECT 'T04e', 'Intégrité', 'Ligne → produit', '0 orphelin', o::STRING, IFF(o = 0, 'OK', 'ECHEC')
      FROM (SELECT COUNT(*) o FROM CORE.ORDER_ITEMS x LEFT JOIN CORE.PRODUCTS y ON y.PRODUCT_ID = x.PRODUCT_ID WHERE y.PRODUCT_ID IS NULL)
    UNION ALL SELECT 'T04f', 'Intégrité', 'Événement → client', '0 orphelin', o::STRING, IFF(o = 0, 'OK', 'ECHEC')
      FROM (SELECT COUNT(*) o FROM CORE.CUSTOMER_EVENTS x LEFT JOIN CORE.CUSTOMERS y ON y.CUSTOMER_ID = x.CUSTOMER_ID WHERE x.CUSTOMER_ID IS NOT NULL AND y.CUSTOMER_ID IS NULL)
    UNION ALL SELECT 'T04g', 'Intégrité', 'Événement → commande', '0 orphelin', o::STRING, IFF(o = 0, 'OK', 'ECHEC')
      FROM (SELECT COUNT(*) o FROM CORE.CUSTOMER_EVENTS x LEFT JOIN CORE.ORDERS y ON y.ORDER_ID = x.ORDER_ID WHERE x.ORDER_ID IS NOT NULL AND y.ORDER_ID IS NULL)

    -- T05 · Règles de temps ---------------------------------------------------------
    UNION ALL SELECT 'T05a', 'Temps', 'Commande avant l''inscription du client', '0', o::STRING, IFF(o = 0, 'OK', 'ECHEC')
      FROM (SELECT COUNT(*) o FROM CORE.ORDERS x JOIN CORE.CUSTOMERS c ON c.CUSTOMER_ID = x.CUSTOMER_ID WHERE x.ORDER_TS::DATE < c.SIGNUP_DATE)
    UNION ALL SELECT 'T05b', 'Temps', 'Commande en magasin avant son ouverture', '0', o::STRING, IFF(o = 0, 'OK', 'ECHEC')
      FROM (SELECT COUNT(*) o FROM CORE.ORDERS x JOIN CORE.STORES s ON s.STORE_ID = x.STORE_ID WHERE x.ORDER_TS::DATE < s.OPENED_AT)
    UNION ALL SELECT 'T05c', 'Temps', 'Retour avant (ou sans) livraison', '0', o::STRING, IFF(o = 0, 'OK', 'ECHEC')
      FROM (SELECT COUNT(*) o FROM CORE.ORDERS WHERE RETURNED_AT IS NOT NULL AND (DELIVERED_AT IS NULL OR RETURNED_AT <= DELIVERED_AT))
    UNION ALL SELECT 'T05d', 'Temps', 'Date après la date de référence', '0', o::STRING, IFF(o = 0, 'OK', 'ECHEC') FROM (SELECT
        (SELECT COUNT_IF(ORDER_TS >= :v_end OR DELIVERED_AT >= :v_end OR RETURNED_AT >= :v_end) FROM CORE.ORDERS)
      + (SELECT COUNT_IF(EVENT_TS >= :v_end) FROM CORE.CUSTOMER_EVENTS) AS o)
    UNION ALL SELECT 'T05e', 'Temps', 'Produit vendu avant son lancement', '0', o::STRING, IFF(o = 0, 'OK', 'ECHEC')
      FROM (SELECT COUNT(*) o FROM CORE.ORDER_ITEMS i JOIN CORE.ORDERS x ON x.ORDER_ID = i.ORDER_ID
            JOIN CORE.PRODUCTS p ON p.PRODUCT_ID = i.PRODUCT_ID WHERE x.ORDER_TS::DATE < p.LAUNCHED_AT)

    -- T06 · Montants ----------------------------------------------------------------
    UNION ALL SELECT 'T06a', 'Montants', 'Total de la commande ≠ somme des lignes', '0', o::STRING, IFF(o = 0, 'OK', 'ECHEC')
      FROM (SELECT COUNT(*) o FROM CORE.ORDERS x
            JOIN (SELECT ORDER_ID, SUM(LINE_AMOUNT) S FROM CORE.ORDER_ITEMS GROUP BY 1) i ON i.ORDER_ID = x.ORDER_ID
            WHERE ABS(x.TOTAL_AMOUNT - i.S) > 0.001)
    UNION ALL SELECT 'T06b', 'Montants', 'Prix payé > prix catalogue', '0', o::STRING, IFF(o = 0, 'OK', 'ECHEC')
      FROM (SELECT COUNT(*) o FROM CORE.ORDER_ITEMS WHERE UNIT_PRICE > LIST_PRICE)
    UNION ALL SELECT 'T06c', 'Montants', 'Marge négative', '0', o::STRING, IFF(o = 0, 'OK', 'ECHEC')
      FROM (SELECT COUNT(*) o FROM CORE.ORDER_ITEMS WHERE LINE_MARGIN < 0)

    -- T07 · Réalisme ----------------------------------------------------------------
    UNION ALL SELECT 'T07a', 'Réalisme', 'Black Friday (' || TO_CHAR(:v_bf, 'DD/MM/YYYY') || ') / jour médian', '> 2', o::STRING, IFF(o > 2, 'OK', 'ECHEC')
      FROM (SELECT ROUND(MAX(IFF(D = :v_bf, C, NULL)) / NULLIF(MEDIAN(C), 0), 2) o
            FROM (SELECT ORDER_TS::DATE D, COUNT(*) C FROM CORE.ORDERS GROUP BY 1))
    UNION ALL SELECT 'T07b', 'Réalisme', 'Part des commandes le week-end', 'entre 30 et 40 %', TO_CHAR(o * 100, '990.0') || ' %', IFF(o BETWEEN 0.30 AND 0.40, 'OK', 'ECHEC')
      FROM (SELECT COUNT_IF(DAYOFWEEKISO(ORDER_TS) IN (6, 7)) / NULLIF(COUNT(*), 0) o FROM CORE.ORDERS)
    UNION ALL SELECT 'T07c', 'Réalisme', 'CA des 20 % meilleurs produits', '> 50 %', TO_CHAR(o * 100, '990.0') || ' %', IFF(o > 0.50, 'OK', 'ECHEC')
      FROM (SELECT SUM(IFF(RK <= 0.2 * :v_np, REV, 0)) / NULLIF(SUM(REV), 0) o
            FROM (SELECT PRODUCT_ID, SUM(LINE_AMOUNT) REV, ROW_NUMBER() OVER (ORDER BY SUM(LINE_AMOUNT) DESC, PRODUCT_ID) RK
                  FROM CORE.ORDER_ITEMS GROUP BY PRODUCT_ID))

    -- T08 · Reproductibilité (compare les empreintes des runs aux mêmes paramètres) --
    UNION ALL SELECT 'T08a', 'Reproductibilité', 'Même seed et mêmes paramètres → même empreinte', '1 empreinte',
        IFF(n < 2, 'un seul run avec ces paramètres', d || ' empreinte(s) sur ' || n || ' runs'),
        IFF(n < 2, 'NON_EXECUTE', IFF(d = 1, 'OK', 'ECHEC'))
      FROM (SELECT COUNT(*) n, COUNT(DISTINCT FINGERPRINT_CORE) d FROM OPS.GEN_RUNS
            WHERE PRESET = :v_preset AND SEED = :v_seed AND AS_OF = :v_as_of AND ANOMALY_RATE = :v_rate
              AND FINGERPRINT_CORE IS NOT NULL AND (STATUS = 'SUCCES' OR RUN_ID = :RUN_ID))
    UNION ALL SELECT 'T08b', 'Reproductibilité', 'Autre seed → autre empreinte', '0 empreinte identique',
        IFF(n = 0, 'aucun run avec un autre seed', s || ' identique(s) sur ' || n),
        IFF(n = 0, 'NON_EXECUTE', IFF(s = 0, 'OK', 'ECHEC'))
      FROM (SELECT COUNT(*) n, COUNT_IF(FINGERPRINT_CORE = :v_fp) s FROM OPS.GEN_RUNS
            WHERE PRESET = :v_preset AND AS_OF = :v_as_of AND SEED <> :v_seed AND STATUS = 'SUCCES' AND FINGERPRINT_CORE IS NOT NULL)

    -- T09 · Anomalies : détectées dans RAW_SIM = injectées (journal) -----------------
    UNION ALL SELECT 'T09-' || l.ANOMALY_TYPE, 'Anomalies', l.RULE, l.NB_ROWS::STRING, d.NB::STRING, IFF(d.NB = l.NB_ROWS, 'OK', 'ECHEC')
      FROM RAW_SIM.ANOMALY_LOG l
      JOIN (
                  SELECT 'DOUBLON' T, (SELECT COUNT(*) - COUNT(DISTINCT ORDER_ID) FROM RAW_SIM.ORDERS) NB
        UNION ALL SELECT 'DATE_FUTURE', (SELECT COUNT(*) FROM RAW_SIM.ORDERS WHERE ORDER_TS >= :v_end)
        UNION ALL SELECT 'EMAIL_NULL', (SELECT COUNT(*) FROM RAW_SIM.CUSTOMERS WHERE EMAIL IS NULL)
        UNION ALL SELECT 'PAYS_MAL_ECRIT', (SELECT COUNT(*) FROM RAW_SIM.CUSTOMERS WHERE COUNTRY_CODE NOT IN (SELECT COUNTRY_CODE FROM REF.COUNTRIES))
        UNION ALL SELECT 'QUANTITE_NEGATIVE', (SELECT COUNT(*) FROM RAW_SIM.ORDER_ITEMS WHERE QUANTITY < 0)
        UNION ALL SELECT 'PRODUIT_INCONNU', (SELECT COUNT(*) FROM RAW_SIM.ORDER_ITEMS i LEFT JOIN CORE.PRODUCTS p ON p.PRODUCT_ID = i.PRODUCT_ID WHERE p.PRODUCT_ID IS NULL)
        UNION ALL SELECT 'EVENEMENT_EN_RETARD', (SELECT COUNT(*) FROM RAW_SIM.CUSTOMER_EVENTS WHERE DATEDIFF(hour, EVENT_TS, INGESTED_AT) >= 72)
      ) d ON d.T = l.ANOMALY_TYPE
      WHERE l.RUN_ID = :RUN_ID

    -- T10 · Scénario d'erreur (lancé par OPS.TEST_ERROR_SCENARIO) --------------------
    UNION ALL SELECT 'T10', 'Erreurs', 'Preset inconnu : refus clair, rien d''écrit', 'run ECHEC, 0 étape',
        IFF(n = 0, 'scénario jamais lancé', 'dernier essai : ' || s || ' étape(s) écrite(s)'),
        IFF(n = 0, 'NON_EXECUTE', IFF(s = 0, 'OK', 'ECHEC'))
      FROM (SELECT a.n, COALESCE(st.s, 0) s
            FROM (SELECT COUNT(*) n, MAX(RUN_ID) last_id FROM OPS.GEN_RUNS
                  WHERE STATUS = 'ECHEC' AND ERROR_MESSAGE LIKE 'Taille inconnue%') a
            LEFT JOIN (SELECT RUN_ID, COUNT(*) s FROM OPS.GEN_STEPS GROUP BY RUN_ID) st ON st.RUN_ID = a.last_id)

    -- T11 · Droits du rôle de l'app (aucun droit d'écriture, lecture des 7 tables) ----
    UNION ALL SELECT 'T11a', 'Droits', 'DH_M06_APP : droits d''écriture sur des tables', '0', o::STRING, IFF(o = 0, 'OK', 'ECHEC')
      FROM (SELECT COUNT(*) o FROM DH_M06_FACTORY.INFORMATION_SCHEMA.TABLE_PRIVILEGES
            WHERE GRANTEE = 'DH_M06_APP' AND PRIVILEGE_TYPE IN ('INSERT', 'UPDATE', 'DELETE', 'TRUNCATE', 'OWNERSHIP'))
    UNION ALL SELECT 'T11b', 'Droits', 'DH_M06_APP : lecture des 7 tables CORE', '7', o::STRING, IFF(o = 7, 'OK', 'ECHEC')
      FROM (SELECT COUNT(DISTINCT TABLE_NAME) o FROM DH_M06_FACTORY.INFORMATION_SCHEMA.TABLE_PRIVILEGES
            WHERE GRANTEE = 'DH_M06_APP' AND PRIVILEGE_TYPE = 'SELECT' AND TABLE_SCHEMA = 'CORE')

    -- T12 · Journal complet -----------------------------------------------------------
    UNION ALL SELECT 'T12', 'Journal', 'Étapes avec query_id, durée et nombre de lignes', e || ' étapes complètes', c::STRING, IFF(c = e, 'OK', 'ECHEC')
      FROM (SELECT (SELECT COUNT(*) FROM OPS.STEP_SQL) e,
                   (SELECT COUNT(*) FROM OPS.GEN_STEPS WHERE RUN_ID = :RUN_ID AND PHASE <> 'QA'
                      AND QUERY_ID IS NOT NULL AND ENDED_AT IS NOT NULL AND ROWS_PRODUCED IS NOT NULL) c)
  )
  SELECT :RUN_ID, TEST_ID, FAMILLE, TEST_NAME, EXPECTED, OBSERVED, STATUS, CURRENT_TIMESTAMP() FROM t;

  SELECT COUNT(*) INTO :v_n FROM QA.TEST_RESULTS WHERE RUN_ID = :RUN_ID;
  RETURN v_n;
END;
$$;

-- Le scénario d'erreur : une taille qui n'existe pas. Attendu : refus clair, run ECHEC, rien d'écrit.
CREATE OR REPLACE PROCEDURE OPS.TEST_ERROR_SCENARIO()
RETURNS OBJECT
LANGUAGE SQL
EXECUTE AS OWNER
AS
$$
DECLARE r OBJECT;
BEGIN
  CALL OPS.GENERATE_DATASET('XXL', 42, CURRENT_DATE() - 1, 0.005) INTO :r;
  RETURN r;
END;
$$;

-- Vue pratique : les contrôles du dernier run, du plus grave au plus rassurant
CREATE OR REPLACE VIEW QA.V_LAST_RUN_TESTS AS
SELECT t.* FROM QA.TEST_RESULTS t
WHERE t.RUN_ID = (SELECT MAX(RUN_ID) FROM QA.TEST_RESULTS)
ORDER BY DECODE(t.STATUS, 'ECHEC', 0, 'NON_EXECUTE', 1, 2), t.TEST_ID;

GRANT USAGE ON PROCEDURE OPS.TEST_ERROR_SCENARIO() TO ROLE DH_M06_APP;
GRANT SELECT ON TABLE QA.TEST_RESULTS TO ROLE DH_M06_APP;
