-- ============================================================================
-- MISSION 06 · 07 · EXPORT : les tables du dernier run en Parquet, sur un stage interne
-- Les fichiers restent dans Snowflake (stage interne chiffré). Pour les télécharger :
-- GET depuis la Snowflake CLI, ou une URL présignée (GET_PRESIGNED_URL) pour un fichier.
-- L'export vers AWS S3 arrive avec la Mission 24 (Snowpipe).
-- ============================================================================
USE ROLE DH_M06_OWNER;
USE WAREHOUSE WH_M06_XS;
USE DATABASE DH_M06_FACTORY;

CREATE STAGE IF NOT EXISTS OPS.EXPORT_STAGE
  ENCRYPTION = (TYPE = 'SNOWFLAKE_SSE')       -- nécessaire pour les URL présignées
  DIRECTORY = (ENABLE = TRUE)
  COMMENT = 'Mission 06 · exports Parquet des jeux générés';

CREATE OR REPLACE PROCEDURE OPS.EXPORT_RUN()
RETURNS OBJECT
LANGUAGE SQL
EXECUTE AS OWNER
AS
$$
DECLARE
  v_run_id NUMBER;
  v_sql STRING;
  v_files NUMBER DEFAULT 0;
  v_tables ARRAY DEFAULT ARRAY_CONSTRUCT('STORES', 'CUSTOMERS', 'PRODUCTS', 'CAMPAIGNS', 'ORDERS', 'ORDER_ITEMS', 'CUSTOMER_EVENTS');
  v_tbl STRING;
BEGIN
  SELECT MAX(RUN_ID) INTO :v_run_id FROM OPS.GEN_RUNS WHERE STATUS = 'SUCCES';
  IF (v_run_id IS NULL) THEN
    RETURN OBJECT_CONSTRUCT('status', 'ECHEC', 'message', 'Aucun run réussi à exporter.');
  END IF;
  FOR i IN 0 TO ARRAY_SIZE(v_tables) - 1 DO
    v_tbl := v_tables[i]::STRING;
    v_sql := 'COPY INTO @OPS.EXPORT_STAGE/run_' || v_run_id || '/' || LOWER(v_tbl) || '/ '
          || 'FROM CORE.' || v_tbl || ' FILE_FORMAT = (TYPE = PARQUET) HEADER = TRUE OVERWRITE = TRUE';
    EXECUTE IMMEDIATE :v_sql;
    v_files := v_files + 1;
  END FOR;
  ALTER STAGE OPS.EXPORT_STAGE REFRESH;
  RETURN OBJECT_CONSTRUCT('status', 'SUCCES', 'run_id', v_run_id, 'tables', v_files,
                          'chemin', '@DH_M06_FACTORY.OPS.EXPORT_STAGE/run_' || v_run_id || '/');
END;
$$;

GRANT USAGE ON PROCEDURE OPS.EXPORT_RUN() TO ROLE DH_M06_APP;
GRANT READ ON STAGE OPS.EXPORT_STAGE TO ROLE DH_M06_APP;

-- Exemple :
-- CALL OPS.EXPORT_RUN();
-- LIST @OPS.EXPORT_STAGE;
-- Télécharger (Snowflake CLI, hors Snowsight) :
--   snow stage copy @DH_M06_FACTORY.OPS.EXPORT_STAGE/run_1/ ./export_run_1/ --recursive -c <connexion>
