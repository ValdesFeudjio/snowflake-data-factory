-- ============================================================================
-- MISSION 06 · 99 · NETTOYAGE (DESTRUCTIF) — À NE LANCER QUE SUR DÉCISION
-- Supprime TOUT ce que la mission a créé : base (données, journal, app), warehouses, rôles.
-- Jamais appelé par un autre script. Les instructions sont commentées exprès :
-- décommenter, relire, puis exécuter ligne par ligne.
-- Alternative non destructive : suspendre les warehouses (rien ne consomme de crédits) :
--   ALTER WAREHOUSE WH_M06_XS SUSPEND;  ALTER WAREHOUSE WH_M06_BENCH SUSPEND;
-- ============================================================================

-- 0. Vérifier ce qui va disparaître
-- SHOW DATABASES  LIKE 'DH_M06_FACTORY';
-- SHOW WAREHOUSES LIKE 'WH_M06%';
-- SHOW ROLES      LIKE 'DH_M06%';

-- 1. La base (base TRANSIENT : récupérable 1 jour avec UNDROP, pas de Fail-safe)
-- USE ROLE DH_M06_OWNER;
-- DROP DATABASE IF EXISTS DH_M06_FACTORY;

-- 2. Les warehouses
-- USE ROLE SYSADMIN;
-- DROP WAREHOUSE IF EXISTS WH_M06_XS;
-- DROP WAREHOUSE IF EXISTS WH_M06_BENCH;

-- 3. Le resource monitor, s'il a été créé
-- USE ROLE ACCOUNTADMIN;
-- DROP RESOURCE MONITOR IF EXISTS RM_M06;

-- 4. Les rôles (en dernier)
-- USE ROLE USERADMIN;
-- DROP ROLE IF EXISTS DH_M06_APP;
-- DROP ROLE IF EXISTS DH_M06_OWNER;
