-- ============================================================================
-- MISSION 06 · DataHouz Enterprise Data Factory · ShopNord (entreprise fictive)
-- 00 · PREFLIGHT : vérifications en lecture seule, avant toute création
-- Ne crée rien, ne modifie rien. À lancer avec le rôle qui fera l'installation.
-- ============================================================================

-- 1. Qui suis-je, où suis-je ? (n'affiche ni l'URL ni l'identifiant du compte)
SELECT CURRENT_USER()    AS UTILISATEUR,
       CURRENT_ROLE()    AS ROLE_COURANT,
       CURRENT_REGION()  AS REGION,
       CURRENT_VERSION() AS VERSION_SNOWFLAKE;

-- 2. Les rôles nécessaires à l'installation sont-ils disponibles ?
--    Attendu : TRUE pour les trois (sinon, demander l'accès à un administrateur).
SELECT IS_ROLE_IN_SESSION('USERADMIN')     AS A_USERADMIN,
       IS_ROLE_IN_SESSION('SECURITYADMIN') AS A_SECURITYADMIN,
       IS_ROLE_IN_SESSION('SYSADMIN')      AS A_SYSADMIN;
-- Remarque : IS_ROLE_IN_SESSION regarde le rôle courant et ses rôles hérités.
-- Lancer ce script avec ACCOUNTADMIN (sur un compte d'essai) ou avec un rôle qui hérite des trois.

-- 3. La base de la mission existe-t-elle déjà ? (le setup est idempotent, mais mieux vaut le savoir)
SHOW DATABASES LIKE 'DH_M06_FACTORY';
SHOW WAREHOUSES LIKE 'WH_M06%';
SHOW ROLES LIKE 'DH_M06%';

-- 4. Fonctions utilisées par le générateur : un appel de chaque, sur 3 lignes.
--    Attendu : 3 lignes, aucune erreur. La colonne U_HASH doit être identique si on relance la requête.
SELECT ID,
       UNIFORM(1, 100, HASH(42, 'PREFLIGHT', ID))                     AS U_HASH,
       NORMAL(0, 1, HASH(42, 'PREFLIGHT', ID, 'z'))                   AS Z,
       ZIPF(1.05, 1000, HASH(42, 'PREFLIGHT', ID, 'zipf'))            AS RANG_ZIPF
FROM (SELECT ROW_NUMBER() OVER (ORDER BY SEQ8()) AS ID FROM TABLE(GENERATOR(ROWCOUNT => 3)));

-- 5. Streamlit in Snowflake : disponible dans la région du compte ?
--    Vérification manuelle : Snowsight > Projects > Streamlit doit afficher « + Streamlit App ».
--    Doc : https://docs.snowflake.com/en/developer-guide/streamlit/about-streamlit

-- 6. Crédits du compte d'essai : Snowsight > Admin > Billing (à vérifier dans Snowsight).
