-- ============================================================================
-- MISSION 06 · 09 · DÉPLOIEMENT DE L'APP DATA FACTORY (Streamlit in Snowflake)
-- 1. Créer le stage de l'app
-- 2. Y copier le dossier app/ (Snowflake CLI, depuis le Mac)
-- 3. Créer l'objet STREAMLIT et le partager avec le rôle de l'app
-- ============================================================================
USE ROLE DH_M06_OWNER;
USE WAREHOUSE WH_M06_XS;
USE DATABASE DH_M06_FACTORY;

CREATE STAGE IF NOT EXISTS APP.APP_STAGE DIRECTORY = (ENABLE = TRUE) COMMENT = 'Code de l''app Data Factory';

-- 2. Depuis un terminal, à la racine du dépôt (Snowflake CLI ; ne jamais afficher la connexion à l'écran) :
--   snow stage copy app/streamlit_app.py      @DH_M06_FACTORY.APP.APP_STAGE/ --overwrite -c <connexion>
--   snow stage copy app/environment.yml       @DH_M06_FACTORY.APP.APP_STAGE/ --overwrite -c <connexion>
--   snow stage copy app/datahouz_ui.py        @DH_M06_FACTORY.APP.APP_STAGE/ --overwrite -c <connexion>
--   snow stage copy app/.streamlit/config.toml @DH_M06_FACTORY.APP.APP_STAGE/.streamlit/ --overwrite -c <connexion>
-- (Sans la CLI : Snowsight > Data > Databases > DH_M06_FACTORY > APP > Stages > APP_STAGE > « + Files ».)

-- 3. L'app (droits du propriétaire DH_M06_OWNER ; le warehouse sert ses requêtes)
CREATE STREAMLIT IF NOT EXISTS APP.DATA_FACTORY
  FROM '@DH_M06_FACTORY.APP.APP_STAGE'
  MAIN_FILE = 'streamlit_app.py'
  QUERY_WAREHOUSE = WH_M06_XS
  TITLE = 'Data Factory · ShopNord'
  COMMENT = 'Mission 06 · générer, explorer, vérifier et mesurer des données synthétiques';
-- Syntaxe plus ancienne, si FROM n'est pas reconnu sur le compte :
--   CREATE STREAMLIT APP.DATA_FACTORY ROOT_LOCATION = '@DH_M06_FACTORY.APP.APP_STAGE'
--     MAIN_FILE = 'streamlit_app.py' QUERY_WAREHOUSE = WH_M06_XS;

GRANT USAGE ON STREAMLIT APP.DATA_FACTORY TO ROLE DH_M06_APP;

-- Après une modification du code : recopier les fichiers (étape 2), puis recharger l'app dans Snowsight.
