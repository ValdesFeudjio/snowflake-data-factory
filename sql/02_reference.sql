-- ============================================================================
-- MISSION 06 · 02 · REF : les « règles du monde » de ShopNord
-- Ce qui rend les données crédibles : tailles de jeu, pays, villes, prénoms,
-- catégories et prix, calendrier pondéré (saisons, Black Friday, soldes), heures.
-- Rejouable : CREATE OR REPLACE sur des tables de référence (aucune donnée métier).
-- ============================================================================
USE ROLE DH_M06_OWNER;
USE WAREHOUSE WH_M06_XS;
USE SCHEMA DH_M06_FACTORY.REF;

-- ---------------------------------------------------------------------------
-- 1. Les tailles de jeu (presets). Modifiables ici, jamais en dur dans le code.
--    BROWSE_RATIO = nombre de visites sans achat, en proportion des commandes.
--    MANUAL_ONLY  = la procédure refuse ce preset hors de son warehouse dédié.
-- ---------------------------------------------------------------------------
CREATE OR REPLACE TABLE PRESETS (
  PRESET STRING, NB_CUSTOMERS NUMBER, NB_PRODUCTS NUMBER, NB_ORDERS NUMBER,
  BROWSE_RATIO FLOAT, WAREHOUSE STRING, MANUAL_ONLY BOOLEAN, DESCRIPTION STRING
) AS SELECT * FROM VALUES
  ('SMALL',        10000,   2000,    50000, 0.5, 'WH_M06_XS',    FALSE, 'Développement rapide'),
  ('DEMO',        100000,  20000,  2000000, 0.5, 'WH_M06_XS',    FALSE, 'Démonstration'),
  ('BENCHMARK',  1000000, 100000, 20000000, 0.5, 'WH_M06_BENCH', TRUE,  'Benchmark manuel uniquement');

-- ---------------------------------------------------------------------------
-- 2. Les pays : poids dans la clientèle (cumul sur 0-99) et nombre de magasins (60 au total)
-- ---------------------------------------------------------------------------
CREATE OR REPLACE TABLE COUNTRIES (
  COUNTRY_CODE STRING, COUNTRY_NAME STRING, WEIGHT_PCT NUMBER, CUM_FROM NUMBER, CUM_TO NUMBER,
  NB_STORES NUMBER, NB_CITIES NUMBER
) AS SELECT * FROM VALUES
  ('FR', 'France',           45,  0,  45, 27, 8),
  ('BE', 'Belgique',         12, 45,  57,  7, 4),
  ('CA', 'Canada (Québec)',  12, 57,  69,  7, 5),
  ('MA', 'Maroc',             9, 69,  78,  6, 4),
  ('CH', 'Suisse',            8, 78,  86,  5, 4),
  ('CI', 'Côte d''Ivoire',    8, 86,  94,  5, 3),
  ('SN', 'Sénégal',           6, 94, 100,  3, 3);

CREATE OR REPLACE TABLE CITIES (COUNTRY_CODE STRING, CITY_IDX NUMBER, CITY STRING) AS SELECT * FROM VALUES
  ('FR',1,'Paris'),('FR',2,'Lyon'),('FR',3,'Marseille'),('FR',4,'Lille'),('FR',5,'Bordeaux'),('FR',6,'Toulouse'),('FR',7,'Nantes'),('FR',8,'Strasbourg'),
  ('BE',1,'Bruxelles'),('BE',2,'Liège'),('BE',3,'Namur'),('BE',4,'Charleroi'),
  ('CA',1,'Montréal'),('CA',2,'Québec'),('CA',3,'Laval'),('CA',4,'Gatineau'),('CA',5,'Sherbrooke'),
  ('MA',1,'Casablanca'),('MA',2,'Rabat'),('MA',3,'Marrakech'),('MA',4,'Tanger'),
  ('CH',1,'Genève'),('CH',2,'Lausanne'),('CH',3,'Neuchâtel'),('CH',4,'Fribourg'),
  ('CI',1,'Abidjan'),('CI',2,'Bouaké'),('CI',3,'Yamoussoukro'),
  ('SN',1,'Dakar'),('SN',2,'Thiès'),('SN',3,'Saint-Louis');

-- ---------------------------------------------------------------------------
-- 3. Prénoms et noms (60 + 60), de toute la francophonie. Aucune personne réelle visée :
--    la combinaison prénom + nom + numéro de client est tirée au hasard.
-- ---------------------------------------------------------------------------
-- L'ordre est donné par l'index du FLATTEN (IDX = position dans la liste + 1).
CREATE OR REPLACE TABLE FIRST_NAMES (IDX NUMBER, FIRST_NAME STRING) AS
SELECT f.INDEX + 1, f.VALUE::STRING FROM TABLE(FLATTEN(INPUT => ARRAY_CONSTRUCT(
  'Camille','Léa','Chloé','Manon','Inès','Jade','Louise','Emma','Sarah','Yasmine',
  'Aïcha','Fatou','Aminata','Mariam','Khadija','Salma','Nour','Awa','Charlotte','Juliette',
  'Élodie','Mélissa','Océane','Rose','Gabrielle','Florence','Anaïs','Clara','Zoé','Maëlle',
  'Lucas','Hugo','Louis','Gabriel','Arthur','Nathan','Thomas','Mathis','Mohamed','Youssef',
  'Amine','Mamadou','Moussa','Ibrahima','Ousmane','Karim','Mehdi','Samuel','Olivier','Félix',
  'William','Antoine','Jérémie','Kofi','Yao','Adama','Didier','Serge','Valentin','Noah'))) f;

CREATE OR REPLACE TABLE LAST_NAMES (IDX NUMBER, LAST_NAME STRING) AS
SELECT f.INDEX + 1, f.VALUE::STRING FROM TABLE(FLATTEN(INPUT => ARRAY_CONSTRUCT(
  'Martin','Bernard','Dubois','Thomas','Robert','Richard','Petit','Durand','Leroy','Moreau',
  'Simon','Laurent','Lefebvre','Michel','Garcia','Roux','Fournier','Girard','Bonnet','Dupont',
  'Lambert','Fontaine','Rousseau','Vincent','Peeters','Janssens','Maes','Claes','Dumont','Tremblay',
  'Gagnon','Roy','Côté','Bouchard','Gauthier','Morin','Lavoie','Favre','Rochat','Bovet',
  'Benali','El Amrani','Alaoui','Bennani','Idrissi','Kouassi','Koné','Traoré','Yao','Bamba',
  'Diop','Ndiaye','Fall','Sow','Diallo','Ba','Sarr','Faye','Gueye','Cissé'))) f;

-- ---------------------------------------------------------------------------
-- 4. Les catégories : part du catalogue (cumul 0-99), loi du prix (log-normale :
--    beaucoup de petits prix, quelques produits chers), bornes, taux de marge,
--    sous-catégories et marques (inventées).
-- ---------------------------------------------------------------------------
CREATE OR REPLACE TABLE CATEGORIES (
  CATEGORY STRING, CUM_FROM NUMBER, CUM_TO NUMBER,
  PRICE_LOG_MU FLOAT, PRICE_LOG_SIGMA FLOAT, PRICE_MIN NUMBER, PRICE_MAX NUMBER, MARGIN_RATE FLOAT,
  SUBCATEGORIES ARRAY, BRANDS ARRAY
) AS
SELECT $1, $2, $3, $4, $5, $6, $7, $8, PARSE_JSON($9)::ARRAY, PARSE_JSON($10)::ARRAY FROM VALUES
  ('Mode',           0, 22, 3.40, 0.55,  5,  300, 0.55, '["T-shirts","Pantalons","Vestes"]',                    '["Nordelle","Atelier Sable","Kovalia","Linéa Nord"]'),
  ('Chaussures',    22, 32, 4.10, 0.45, 15,  400, 0.50, '["Baskets","Bottines","Sandales"]',                    '["Pas de Loup","Arvenne","Kovalia","Terranord"]'),
  ('Maison',        32, 50, 3.50, 0.80,  3,  900, 0.45, '["Linge de maison","Cuisine","Décoration"]',           '["Maison Brune","Îlot Clair","Fénixa","Cédrane"]'),
  ('Électronique',  50, 62, 4.60, 0.90,  9, 2500, 0.18, '["Audio","Accessoires","Petit électroménager"]',       '["Voltaïa","Ohmyra","Sonavel","Ampéro"]'),
  ('Beauté',        62, 74, 2.90, 0.50,  3,  150, 0.60, '["Soins","Parfums","Maquillage"]',                     '["Florale Nord","Sèvelia","Azur Labo","Miralune"]'),
  ('Sport',         74, 84, 3.60, 0.70,  5,  900, 0.40, '["Running","Fitness","Randonnée"]',                    '["Altiro","Briskora","Kimalta","Sommet Nord"]'),
  ('Enfants',       84, 93, 3.00, 0.60,  3,  300, 0.45, '["Jouets","Puériculture","Vêtements enfant"]',         '["Ourson Bleu","Petit Lutin","Bambouline","Coccinel"]'),
  ('Épicerie fine', 93,100, 2.30, 0.45,  2,  120, 0.30, '["Thés et cafés","Chocolats","Coffrets"]',             '["Terroir d''Or","Caravanelle","Baobab Gourmand","Moka Rive"]');

-- ---------------------------------------------------------------------------
-- 5. Le calendrier pondéré (2020 à 2030) : le poids de chaque jour =
--    jour de la semaine × mois × événement. C'est lui qui dessine la courbe des ventes.
--    Black Friday = le vendredi qui suit le 4e jeudi de novembre (entre le 23 et le 29).
-- ---------------------------------------------------------------------------
CREATE OR REPLACE TABLE CALENDAR AS
WITH d AS (
  SELECT DATEADD(day, ROW_NUMBER() OVER (ORDER BY SEQ4()) - 1, '2020-01-01'::DATE) AS DAY
  FROM TABLE(GENERATOR(ROWCOUNT => 4018))                          -- 01/01/2020 -> 31/12/2030
), f AS (
  SELECT DAY, DAYOFWEEKISO(DAY) AS DOW, MONTH(DAY) AS M, DAYOFMONTH(DAY) AS DM,
         DATEADD(day, MOD(5 - DAYOFWEEKISO(DATE_FROM_PARTS(YEAR(DAY), 11, 23)) + 7, 7),
                 DATE_FROM_PARTS(YEAR(DAY), 11, 23)) AS BLACK_FRIDAY
  FROM d
)
SELECT DAY, DOW, M AS MONTH, DM AS DAY_OF_MONTH, BLACK_FRIDAY,
  CASE DOW WHEN 1 THEN 0.90 WHEN 2 THEN 0.85 WHEN 3 THEN 0.90 WHEN 4 THEN 0.95
           WHEN 5 THEN 1.05 WHEN 6 THEN 1.35 ELSE 1.20 END                                   AS W_DOW,
  DECODE(M, 1,1.10, 2,0.80, 3,0.90, 4,0.95, 5,0.95, 6,1.00,
            7,1.10, 8,0.85, 9,1.00, 10,1.00, 11,1.20, 12,1.50)                               AS W_MONTH,
  CASE WHEN DAY = BLACK_FRIDAY                                    THEN 4.0
       WHEN DAY = DATEADD(day, 3, BLACK_FRIDAY)                   THEN 2.5   -- Cyber Monday
       WHEN DAY IN (DATEADD(day, 1, BLACK_FRIDAY), DATEADD(day, 2, BLACK_FRIDAY)) THEN 1.8
       WHEN M = 12 AND DM BETWEEN 15 AND 23                       THEN 1.6   -- cadeaux de Noël
       WHEN M = 12 AND DM = 25                                    THEN 0.3
       WHEN M = 1  AND DM = 1                                     THEN 0.4
       WHEN (M = 1 AND DM BETWEEN 8 AND 21) OR (M = 6 AND DM >= 24) OR (M = 7 AND DM <= 7) THEN 1.4  -- début des soldes
       ELSE 1.0 END                                                                          AS W_EVENT,
  CASE WHEN DAY = BLACK_FRIDAY THEN 'Black Friday'
       WHEN DAY = DATEADD(day, 3, BLACK_FRIDAY) THEN 'Cyber Monday'
       WHEN M = 12 AND DM BETWEEN 15 AND 23 THEN 'Noël'
       WHEN (M = 1 AND DM BETWEEN 8 AND 21) OR (M = 6 AND DM >= 24) OR (M = 7 AND DM <= 7) THEN 'Soldes'
       END                                                                                   AS EVENT_LABEL,
  W_DOW * W_MONTH * W_EVENT                                                                  AS WEIGHT
FROM f;

-- ---------------------------------------------------------------------------
-- 6. Les heures : un poids par heure (activité faible la nuit, pics le midi et le soir),
--    transformé en 200 « cases ». Une commande tire une case : son heure suit la courbe.
-- ---------------------------------------------------------------------------
CREATE OR REPLACE TABLE HOUR_WEIGHTS (HOUR NUMBER, NB_SLOTS NUMBER) AS SELECT * FROM VALUES
  (0,2),(1,1),(2,1),(3,1),(4,1),(5,1),(6,2),(7,4),(8,6),(9,8),(10,10),(11,12),
  (12,14),(13,14),(14,12),(15,11),(16,11),(17,12),(18,14),(19,16),(20,17),(21,15),(22,10),(23,5);

CREATE OR REPLACE TABLE HOUR_SLOTS AS
SELECT ROW_NUMBER() OVER (ORDER BY h.HOUR, k.K) AS SLOT, h.HOUR
FROM HOUR_WEIGHTS h
JOIN (SELECT ROW_NUMBER() OVER (ORDER BY SEQ4()) AS K FROM TABLE(GENERATOR(ROWCOUNT => 50))) k ON k.K <= h.NB_SLOTS;

-- ---------------------------------------------------------------------------
-- 7. Les modèles de campagnes marketing (déclinés sur chaque année de la période)
--    START/END en (mois, jour) ; le Black Friday est calculé (6 jours avant -> le Cyber Monday, 3 jours après).
-- ---------------------------------------------------------------------------
CREATE OR REPLACE TABLE CAMPAIGN_TEMPLATES (
  TEMPLATE_ID NUMBER, NAME STRING, START_M NUMBER, START_D NUMBER, END_M NUMBER, END_D NUMBER,
  IS_BLACK_FRIDAY BOOLEAN, CHANNEL STRING, DISCOUNT_RATE FLOAT
) AS SELECT * FROM VALUES
  (1, 'Soldes d''hiver',  1,  8,  2,  4, FALSE, 'EMAIL',     0.30),
  (2, 'Saint-Valentin',   2,  5,  2, 14, FALSE, 'SOCIAL',    0.15),
  (3, 'Printemps',        3, 20,  4, 10, FALSE, 'SEARCH',    0.10),
  (4, 'Fête des mères',   5, 15,  5, 31, FALSE, 'EMAIL',     0.15),
  (5, 'Soldes d''été',    6, 24,  7, 21, FALSE, 'EMAIL',     0.30),
  (6, 'Rentrée',          8, 20,  9, 10, FALSE, 'AFFICHAGE', 0.10),
  (7, 'Halloween',       10, 20, 10, 31, FALSE, 'SOCIAL',    0.10),
  (8, 'Black Friday',  NULL, NULL, NULL, NULL, TRUE, 'EMAIL',  0.40),
  (9, 'Noël',            12,  1, 12, 24, FALSE, 'SOCIAL',    0.20);

-- Contrôle rapide (attendu : 3 lignes, dont 2026-11-27 pour le Black Friday 2026)
SELECT DAY, EVENT_LABEL, WEIGHT FROM CALENDAR WHERE EVENT_LABEL = 'Black Friday' AND YEAR(DAY) BETWEEN 2024 AND 2026 ORDER BY DAY;
