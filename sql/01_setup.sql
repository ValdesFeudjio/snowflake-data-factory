-- ============================================================================
-- MISSION 06 · 01 · SETUP : rôles, warehouses, base et schémas
-- Idempotent (IF NOT EXISTS) · aucun DROP · moindre privilège.
--   DH_M06_OWNER : possède la base et lance la génération.
--   DH_M06_APP   : l'app et les testeurs. Lit tout, lance une génération via la
--                  procédure (droits du propriétaire), ne peut rien supprimer.
-- ============================================================================

-- 1. Les rôles (USERADMIN crée les rôles)
USE ROLE USERADMIN;
CREATE ROLE IF NOT EXISTS DH_M06_OWNER COMMENT = 'Mission 06 · propriétaire de la Data Factory';
CREATE ROLE IF NOT EXISTS DH_M06_APP   COMMENT = 'Mission 06 · app Data Factory et testeurs (lecture + génération)';

-- 2. La hiérarchie (SECURITYADMIN accorde les rôles)
USE ROLE SECURITYADMIN;
GRANT ROLE DH_M06_APP   TO ROLE DH_M06_OWNER;   -- le propriétaire hérite des droits de l'app
GRANT ROLE DH_M06_OWNER TO ROLE SYSADMIN;       -- les rôles personnalisés remontent à SYSADMIN
SET MOI = CURRENT_USER();
GRANT ROLE DH_M06_OWNER TO USER IDENTIFIER($MOI);

-- 3. Les warehouses (SYSADMIN)
USE ROLE SYSADMIN;
CREATE WAREHOUSE IF NOT EXISTS WH_M06_XS
  WAREHOUSE_SIZE = XSMALL  AUTO_SUSPEND = 60  AUTO_RESUME = TRUE  INITIALLY_SUSPENDED = TRUE
  COMMENT = 'Mission 06 · génération SMALL et DEMO, app';
-- Le warehouse du benchmark ne redémarre JAMAIS tout seul (AUTO_RESUME = FALSE) :
-- il faut un ALTER WAREHOUSE ... RESUME explicite (voir 08_benchmark.sql).
CREATE WAREHOUSE IF NOT EXISTS WH_M06_BENCH
  WAREHOUSE_SIZE = MEDIUM  AUTO_SUSPEND = 60  AUTO_RESUME = FALSE  INITIALLY_SUSPENDED = TRUE
  COMMENT = 'Mission 06 · benchmark manuel uniquement';

GRANT USAGE, OPERATE, MONITOR ON WAREHOUSE WH_M06_XS    TO ROLE DH_M06_OWNER;
GRANT USAGE, OPERATE, MONITOR ON WAREHOUSE WH_M06_BENCH TO ROLE DH_M06_OWNER;
GRANT USAGE                   ON WAREHOUSE WH_M06_XS    TO ROLE DH_M06_APP;

-- 4. La base : créée par SYSADMIN, puis confiée au rôle propriétaire de la mission.
--    TRANSIENT : ces données se régénèrent en une commande, inutile de payer 7 jours de Fail-safe.
--    Time Travel limité à 1 jour (le maximum pour une base transient).
CREATE TRANSIENT DATABASE IF NOT EXISTS DH_M06_FACTORY
  DATA_RETENTION_TIME_IN_DAYS = 1
  COMMENT = 'Mission 06 · DataHouz Enterprise Data Factory (ShopNord, fictif)';
GRANT OWNERSHIP ON DATABASE DH_M06_FACTORY TO ROLE DH_M06_OWNER COPY CURRENT GRANTS;

-- 5. Les schémas (le propriétaire de la mission)
USE ROLE DH_M06_OWNER;
USE WAREHOUSE WH_M06_XS;
USE DATABASE DH_M06_FACTORY;
CREATE SCHEMA IF NOT EXISTS REF     COMMENT = 'Les règles du monde : calendrier pondéré, listes, presets';
CREATE SCHEMA IF NOT EXISTS CORE    COMMENT = 'Les 7 tables propres et reliées';
CREATE SCHEMA IF NOT EXISTS RAW_SIM COMMENT = 'Les mêmes données telles qu''elles arriveraient des sources, avec anomalies comptées';
CREATE SCHEMA IF NOT EXISTS QA      COMMENT = 'Contrôles : attendu, obtenu, statut';
CREATE SCHEMA IF NOT EXISTS OPS     COMMENT = 'Procédures, journal des exécutions, export';
CREATE SCHEMA IF NOT EXISTS APP     COMMENT = 'App Streamlit Data Factory';

-- 6. Les droits de l'app : lecture de tout, y compris les tables futures
GRANT USAGE ON DATABASE DH_M06_FACTORY TO ROLE DH_M06_APP;
GRANT USAGE ON SCHEMA REF     TO ROLE DH_M06_APP;
GRANT USAGE ON SCHEMA CORE    TO ROLE DH_M06_APP;
GRANT USAGE ON SCHEMA RAW_SIM TO ROLE DH_M06_APP;
GRANT USAGE ON SCHEMA QA      TO ROLE DH_M06_APP;
GRANT USAGE ON SCHEMA OPS     TO ROLE DH_M06_APP;
GRANT USAGE ON SCHEMA APP     TO ROLE DH_M06_APP;
GRANT SELECT ON FUTURE TABLES IN SCHEMA REF     TO ROLE DH_M06_APP;
GRANT SELECT ON FUTURE TABLES IN SCHEMA CORE    TO ROLE DH_M06_APP;
GRANT SELECT ON FUTURE TABLES IN SCHEMA RAW_SIM TO ROLE DH_M06_APP;
GRANT SELECT ON FUTURE TABLES IN SCHEMA QA      TO ROLE DH_M06_APP;
GRANT SELECT ON FUTURE TABLES IN SCHEMA OPS     TO ROLE DH_M06_APP;
GRANT SELECT ON FUTURE VIEWS  IN SCHEMA QA      TO ROLE DH_M06_APP;
GRANT SELECT ON FUTURE VIEWS  IN SCHEMA OPS     TO ROLE DH_M06_APP;
-- Les droits sur les procédures sont donnés dans 03_generate_procedure.sql, après leur création.

-- 7. (Facultatif) Un garde-fou de crédits pour les warehouses de la mission.
--    Exige ACCOUNTADMIN. Ne couvre QUE les warehouses (ni stockage, ni serverless).
-- USE ROLE ACCOUNTADMIN;
-- CREATE RESOURCE MONITOR IF NOT EXISTS RM_M06 WITH CREDIT_QUOTA = 5
--   TRIGGERS ON 80 PERCENT DO NOTIFY ON 100 PERCENT DO SUSPEND;
-- ALTER WAREHOUSE WH_M06_XS    SET RESOURCE_MONITOR = RM_M06;
-- ALTER WAREHOUSE WH_M06_BENCH SET RESOURCE_MONITOR = RM_M06;
