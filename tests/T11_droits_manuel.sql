-- ============================================================================
-- MISSION 06 · Test T11 en direct : ce que le rôle de l'app peut et ne peut pas faire
-- Le contrôle automatique T11 (05_validation.sql) lit les droits accordés.
-- Ce script les ÉPROUVE : chaque instruction a son résultat attendu.
-- À lancer ligne par ligne, avec un utilisateur qui possède le rôle DH_M06_APP.
-- ============================================================================
USE ROLE SECURITYADMIN;
SET MOI = CURRENT_USER();
GRANT ROLE DH_M06_APP TO USER IDENTIFIER($MOI);     -- une fois

USE ROLE DH_M06_APP;
-- Indispensable : sinon les droits de vos autres rôles (rôles secondaires) s'ajoutent et faussent le test.
USE SECONDARY ROLES NONE;
USE WAREHOUSE WH_M06_XS;
USE DATABASE DH_M06_FACTORY;

-- 1. Lire : ATTENDU = un nombre (ex. 2 000 000 pour DEMO)
SELECT COUNT(*) FROM CORE.ORDERS;

-- 2. Modifier : ATTENDU = erreur « Insufficient privileges to operate on table 'ORDERS' »
UPDATE CORE.ORDERS SET TOTAL_AMOUNT = 0 WHERE ORDER_ID = 1;

-- 3. Supprimer : ATTENDU = erreur « Insufficient privileges… »
DROP TABLE CORE.ORDERS;

-- 4. Créer une table : ATTENDU = erreur « Insufficient privileges to operate on schema 'CORE' »
CREATE TABLE CORE.PIRATE (X INT);

-- 5. Lancer une génération via la procédure : ATTENDU = succès (droits du propriétaire)
CALL OPS.GENERATE_DATASET('SMALL', 7, CURRENT_DATE() - 1, 0.005);

-- 6. Lancer le benchmark depuis XS : ATTENDU = refus clair, run ECHEC dans le journal
CALL OPS.GENERATE_DATASET('BENCHMARK', 7, CURRENT_DATE() - 1, 0.005);

-- 7. Le warehouse du benchmark : ATTENDU = erreur (le rôle de l'app n'a aucun droit dessus)
USE WAREHOUSE WH_M06_BENCH;
