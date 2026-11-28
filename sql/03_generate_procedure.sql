-- ============================================================================
-- MISSION 06 · 03 · LA GÉNÉRATION
--   1. Le journal (OPS.GEN_RUNS, OPS.GEN_STEPS, RAW_SIM.ANOMALY_LOG)
--   2. Les modèles SQL de chaque étape (OPS.STEP_SQL), lisibles dans l'app
--   3. OPS.RUN_STEP : exécute une étape et la journalise (query_id, durée, lignes)
--   4. OPS.GENERATE_DATASET(PRESET, SEED, AS_OF, ANOMALY_RATE) : la procédure principale
--
-- Les 3 techniques :
--   - identifiants sans trou : ROW_NUMBER() OVER (ORDER BY SEQ8()) sur GENERATOR
--     (la doc de SEQ : « ne produit pas nécessairement une suite sans trou ») ;
--   - hasard reproductible : UNIFORM / NORMAL / ZIPF alimentés par HASH(seed, table, id, champ)
--     (la doc de RANDOM : pas de garantie de mêmes valeurs d'une exécution à l'autre, même avec un seed) ;
--   - saisonnalité par « cases » : chaque jour reçoit un nombre de cases proportionnel à son poids,
--     une commande tire une case, une jointure d'égalité lui donne son jour.
--
-- Placeholders remplacés par la procédure : {SEED} {AS_OF} {N_CUSTOMERS} {N_PRODUCTS}
--   {N_ORDERS} {N_BROWSE} {N_DAY_SLOTS} {N_HOUR_SLOTS} {B} (taille d'une tranche d'anomalies, sur 1 000 000)
-- ============================================================================
USE ROLE DH_M06_OWNER;
USE WAREHOUSE WH_M06_XS;
USE DATABASE DH_M06_FACTORY;

-- ---------------------------------------------------------------------------
-- 1. Le journal (historique conservé d'une exécution à l'autre : IF NOT EXISTS)
-- ---------------------------------------------------------------------------
-- ORDER : des numéros de run croissants dans l'ordre des appels (par défaut, une séquence
-- Snowflake garantit des valeurs uniques, pas forcément croissantes : l'app prend le plus grand numéro
-- comme « dernier run »).
CREATE SEQUENCE IF NOT EXISTS OPS.SEQ_RUN START = 1 INCREMENT = 1 ORDER;
-- (Une séquence NOORDER existante ne peut pas passer en ORDER : il faudrait la recréer avec
--  CREATE OR REPLACE SEQUENCE OPS.SEQ_RUN START = <plus grand RUN_ID + 1> INCREMENT = 1 ORDER;)

CREATE TABLE IF NOT EXISTS OPS.GEN_RUNS (
  RUN_ID NUMBER, PRESET STRING, SEED NUMBER, AS_OF DATE, ANOMALY_RATE FLOAT,
  WAREHOUSE_NAME STRING, STATUS STRING,                 -- EN_COURS, SUCCES, ECHEC
  STARTED_AT TIMESTAMP_LTZ, ENDED_AT TIMESTAMP_LTZ, ERROR_MESSAGE STRING,
  ROWS_CORE NUMBER, FINGERPRINT_CORE NUMBER, FINGERPRINT_RAW NUMBER,
  TESTS_OK NUMBER, TESTS_TOTAL NUMBER
);

CREATE TABLE IF NOT EXISTS OPS.GEN_STEPS (
  RUN_ID NUMBER, STEP_NO NUMBER, PHASE STRING, TARGET STRING, QUERY_ID STRING,
  STARTED_AT TIMESTAMP_LTZ, ENDED_AT TIMESTAMP_LTZ, ROWS_PRODUCED NUMBER, STATUS STRING,
  SQL_TEXT STRING                                       -- le SQL exécuté (placeholders remplacés)
);

CREATE TABLE IF NOT EXISTS RAW_SIM.ANOMALY_LOG (
  RUN_ID NUMBER, TARGET STRING, ANOMALY_TYPE STRING, NB_ROWS NUMBER, RULE STRING, LOGGED_AT TIMESTAMP_LTZ
);

-- ---------------------------------------------------------------------------
-- 2. Les modèles SQL des étapes
--    PHASE : GEN (tables propres) · RAW (copies « sources ») · ANOMALY (erreurs injectées)
--    KIND  : CTAS (CREATE OR REPLACE TABLE <TARGET> AS <SQL>) · DML (exécuté tel quel, lignes comptées)
-- ---------------------------------------------------------------------------
CREATE OR REPLACE TABLE OPS.STEP_SQL (
  STEP_NO NUMBER, PHASE STRING, TARGET STRING, KIND STRING, ANOMALY_TYPE STRING, DESCRIPTION STRING, SQL_TEMPLATE STRING
);

-- 1 · Le calendrier de la période en « cases » (730 jours jusqu'à AS_OF, avec 30 % de croissance sur deux ans)
INSERT INTO OPS.STEP_SQL VALUES (1, 'GEN', 'OPS.DAY_SLOTS', 'CTAS', NULL,
'Calendrier de la période découpé en cases proportionnelles au poids de chaque jour',
$$
WITH cal AS (
  SELECT c.DAY,
         c.WEIGHT * (1 + 0.30 * DATEDIFF(day, DATEADD(day, -729, '{AS_OF}'::DATE), c.DAY) / 729) AS W
  FROM REF.CALENDAR c
  WHERE c.DAY BETWEEN DATEADD(day, -729, '{AS_OF}'::DATE) AND '{AS_OF}'::DATE
), n AS (
  SELECT DAY, GREATEST(1, ROUND(100000 * W / SUM(W) OVER ())) AS NB FROM cal
), k AS (
  SELECT ROW_NUMBER() OVER (ORDER BY SEQ4()) AS K FROM TABLE(GENERATOR(ROWCOUNT => 5000))
)
SELECT ROW_NUMBER() OVER (ORDER BY n.DAY, k.K) AS SLOT, n.DAY
FROM n JOIN k ON k.K <= n.NB
$$);

-- 2 · Les magasins : 1 boutique en ligne + 60 magasins répartis par pays
INSERT INTO OPS.STEP_SQL VALUES (2, 'GEN', 'CORE.STORES', 'CTAS', NULL,
'1 boutique en ligne et 60 magasins, répartis selon la taille de chaque pays',
$$
WITH alloc AS (
  SELECT c.COUNTRY_CODE, c.NB_CITIES, g.K
  FROM REF.COUNTRIES c
  JOIN (SELECT ROW_NUMBER() OVER (ORDER BY SEQ4()) AS K FROM TABLE(GENERATOR(ROWCOUNT => 100))) g ON g.K <= c.NB_STORES
)
SELECT 1 AS STORE_ID, 'WEB' AS STORE_CODE, 'ShopNord.example (en ligne)' AS STORE_NAME, 'WEB' AS CHANNEL,
       NULL::STRING AS COUNTRY_CODE, NULL::STRING AS CITY, '2015-03-01'::DATE AS OPENED_AT
UNION ALL
SELECT 1 + ROW_NUMBER() OVER (ORDER BY a.COUNTRY_CODE, a.K),
       a.COUNTRY_CODE || '-' || LPAD(a.K, 2, '0'),
       'ShopNord ' || ci.CITY || ' ' || CEIL(a.K / a.NB_CITIES),
       'MAGASIN', a.COUNTRY_CODE, ci.CITY,
       DATEADD(day, -UNIFORM(30, 3650, HASH({SEED}, 'STORES', a.COUNTRY_CODE, a.K, 'open')), '{AS_OF}'::DATE)
FROM alloc a
JOIN REF.CITIES ci ON ci.COUNTRY_CODE = a.COUNTRY_CODE AND ci.CITY_IDX = MOD(a.K - 1, a.NB_CITIES) + 1
$$);

-- 3 · Les clients : pays pondérés, inscriptions plus nombreuses récemment, e-mail sur example.com
INSERT INTO OPS.STEP_SQL VALUES (3, 'GEN', 'CORE.CUSTOMERS', 'CTAS', NULL,
'Clients : pays pondérés, ville, segment, consentement, année de naissance, inscription sur les 3 dernières années',
$$
WITH g AS (
  SELECT ROW_NUMBER() OVER (ORDER BY SEQ8()) AS CUSTOMER_ID FROM TABLE(GENERATOR(ROWCOUNT => {N_CUSTOMERS}))
), d AS (
  SELECT CUSTOMER_ID,
    UNIFORM(0, 99,  HASH({SEED}, 'CUSTOMERS', CUSTOMER_ID, 'country'))  AS U_COUNTRY,
    UNIFORM(0, 999, HASH({SEED}, 'CUSTOMERS', CUSTOMER_ID, 'city'))     AS U_CITY,
    UNIFORM(1, 60,  HASH({SEED}, 'CUSTOMERS', CUSTOMER_ID, 'first'))    AS FN_IDX,
    UNIFORM(1, 60,  HASH({SEED}, 'CUSTOMERS', CUSTOMER_ID, 'last'))     AS LN_IDX,
    UNIFORM(0, 99,  HASH({SEED}, 'CUSTOMERS', CUSTOMER_ID, 'segment'))  AS U_SEG,
    UNIFORM(0, 99,  HASH({SEED}, 'CUSTOMERS', CUSTOMER_ID, 'consent'))  AS U_CONSENT,
    UNIFORM(0::FLOAT, 1::FLOAT, HASH({SEED}, 'CUSTOMERS', CUSTOMER_ID, 'signup')) AS U_SIGNUP,
    NORMAL(0, 1, HASH({SEED}, 'CUSTOMERS', CUSTOMER_ID, 'age'))         AS Z_AGE
  FROM g
)
SELECT d.CUSTOMER_ID,
  f.FIRST_NAME, l.LAST_NAME,
  REGEXP_REPLACE(LOWER(TRANSLATE(f.FIRST_NAME || '.' || l.LAST_NAME, 'ÀÂÄÇÉÈÊËÎÏÔÖÙÛÜàâäçéèêëîïôöùûü', 'AAACEEEEIIOOUUUaaaceeeeiioouuu')), '[^a-z.]', '')
    || '.' || d.CUSTOMER_ID || '@example.com'                                           AS EMAIL,
  c.COUNTRY_CODE, ci.CITY,
  CASE WHEN d.U_SEG < 60 THEN 'STANDARD' WHEN d.U_SEG < 85 THEN 'FIDELE' WHEN d.U_SEG < 97 THEN 'PREMIUM' ELSE 'VIP' END AS SEGMENT,
  d.U_CONSENT < 62                                                                       AS MARKETING_CONSENT,
  YEAR('{AS_OF}'::DATE) - LEAST(85, GREATEST(18, ROUND(38 + 12 * d.Z_AGE)))              AS BIRTH_YEAR,
  DATEADD(day, -1 - FLOOR(1094 * POWER(d.U_SIGNUP, 0.7)), '{AS_OF}'::DATE)              AS SIGNUP_DATE
FROM d
JOIN REF.COUNTRIES   c  ON d.U_COUNTRY >= c.CUM_FROM AND d.U_COUNTRY < c.CUM_TO
JOIN REF.CITIES      ci ON ci.COUNTRY_CODE = c.COUNTRY_CODE AND ci.CITY_IDX = MOD(d.U_CITY, c.NB_CITIES) + 1
JOIN REF.FIRST_NAMES f  ON f.IDX = d.FN_IDX
JOIN REF.LAST_NAMES  l  ON l.IDX = d.LN_IDX
$$);

-- 4 · Les produits : catégorie, prix log-normal « psychologique » (,99), coût selon la marge de la catégorie
INSERT INTO OPS.STEP_SQL VALUES (4, 'GEN', 'CORE.PRODUCTS', 'CTAS', NULL,
'Produits : catégorie, sous-catégorie, marque, prix log-normal en ,99, coût selon la marge',
$$
WITH g AS (
  SELECT ROW_NUMBER() OVER (ORDER BY SEQ8()) AS PRODUCT_ID FROM TABLE(GENERATOR(ROWCOUNT => {N_PRODUCTS}))
), d AS (
  SELECT PRODUCT_ID,
    UNIFORM(0, 99, HASH({SEED}, 'PRODUCTS', PRODUCT_ID, 'cat'))     AS U_CAT,
    UNIFORM(0, 2,  HASH({SEED}, 'PRODUCTS', PRODUCT_ID, 'sub'))     AS SUB_IDX,
    UNIFORM(0, 3,  HASH({SEED}, 'PRODUCTS', PRODUCT_ID, 'brand'))   AS BRAND_IDX,
    UNIFORM(0, 730, HASH({SEED}, 'PRODUCTS', PRODUCT_ID, 'launch')) AS LAUNCH_DAYS,
    NORMAL(0, 1, HASH({SEED}, 'PRODUCTS', PRODUCT_ID, 'price'))     AS Z_PRICE
  FROM g
)
SELECT d.PRODUCT_ID,
  'SKU-' || LPAD(d.PRODUCT_ID, 7, '0')                                                   AS SKU,
  c.CATEGORY,
  c.SUBCATEGORIES[d.SUB_IDX]::STRING                                                     AS SUBCATEGORY,
  c.BRANDS[d.BRAND_IDX]::STRING                                                          AS BRAND,
  BRAND || ' · ' || SUBCATEGORY || ' n° ' || d.PRODUCT_ID                                AS PRODUCT_NAME,
  -- les montants sont des NUMBER (jamais des FLOAT) : une somme de FLOAT calculée en parallèle
  -- peut varier sur les dernières décimales, et le jeu ne serait plus reproductible au centime
  (GREATEST(c.PRICE_MIN, LEAST(c.PRICE_MAX, FLOOR(EXP(c.PRICE_LOG_MU + c.PRICE_LOG_SIGMA * d.Z_PRICE)))) + 0.99)::NUMBER(10,2) AS LIST_PRICE,
  ROUND(LIST_PRICE * (1 - c.MARGIN_RATE), 2)::NUMBER(10,2)                                 AS UNIT_COST,
  c.MARGIN_RATE::NUMBER(4,3)                                                              AS MARGIN_RATE,
  DATEADD(day, -d.LAUNCH_DAYS, DATEADD(day, -729, '{AS_OF}'::DATE))                       AS LAUNCHED_AT
FROM d
JOIN REF.CATEGORIES c ON d.U_CAT >= c.CUM_FROM AND d.U_CAT < c.CUM_TO
$$);

-- 5 · Les campagnes : les modèles déclinés sur les années de la période
INSERT INTO OPS.STEP_SQL VALUES (5, 'GEN', 'CORE.CAMPAIGNS', 'CTAS', NULL,
'Campagnes marketing de la période (soldes, Black Friday, Noël…)',
$$
WITH y AS (
  SELECT YEAR('{AS_OF}'::DATE) - 3 + ROW_NUMBER() OVER (ORDER BY SEQ4()) AS Y FROM TABLE(GENERATOR(ROWCOUNT => 3))
), c AS (
  SELECT t.TEMPLATE_ID, t.NAME, y.Y, t.CHANNEL, t.DISCOUNT_RATE,
    IFF(t.IS_BLACK_FRIDAY, DATEADD(day, -6, cal.BLACK_FRIDAY), DATE_FROM_PARTS(y.Y, t.START_M, t.START_D)) AS START_DATE,
    IFF(t.IS_BLACK_FRIDAY, DATEADD(day,  3, cal.BLACK_FRIDAY), DATE_FROM_PARTS(y.Y, t.END_M,   t.END_D))   AS END_DATE
  FROM REF.CAMPAIGN_TEMPLATES t
  CROSS JOIN y
  JOIN REF.CALENDAR cal ON cal.DAY = DATE_FROM_PARTS(y.Y, 11, 1)
)
SELECT ROW_NUMBER() OVER (ORDER BY START_DATE, TEMPLATE_ID) AS CAMPAIGN_ID,
  NAME || ' ' || Y AS CAMPAIGN_NAME, CHANNEL, DISCOUNT_RATE::NUMBER(5,4) AS DISCOUNT_RATE, START_DATE, END_DATE,
  UNIFORM(20, 150, HASH({SEED}, 'CAMPAIGNS', TEMPLATE_ID, Y)) * 1000 AS BUDGET_EUR
FROM c
WHERE START_DATE <= '{AS_OF}'::DATE AND END_DATE >= DATEADD(day, -729, '{AS_OF}'::DATE)
$$);

-- 6 · La base des commandes : jour (cases), heure, client (Zipf), magasin, campagne, statut, nombre de lignes
INSERT INTO OPS.STEP_SQL VALUES (6, 'GEN', 'OPS.ORDERS_BASE', 'CTAS', NULL,
'Commandes avant calcul des montants : jour selon le calendrier, client fidèle (Zipf), magasin ouvert, campagne active',
$$
WITH g AS (
  SELECT ROW_NUMBER() OVER (ORDER BY SEQ8()) AS ORDER_ID FROM TABLE(GENERATOR(ROWCOUNT => {N_ORDERS}))
), d AS (
  SELECT ORDER_ID,
    UNIFORM(1, {N_DAY_SLOTS},  HASH({SEED}, 'ORDERS', ORDER_ID, 'day'))     AS DAY_SLOT,
    UNIFORM(1, {N_HOUR_SLOTS}, HASH({SEED}, 'ORDERS', ORDER_ID, 'hour'))    AS HOUR_SLOT,
    UNIFORM(0, 3599, HASH({SEED}, 'ORDERS', ORDER_ID, 'sec'))               AS SEC,
    ZIPF(0.8, {N_CUSTOMERS}, HASH({SEED}, 'ORDERS', ORDER_ID, 'cust'))      AS Z_CUST,
    UNIFORM(0, 99,  HASH({SEED}, 'ORDERS', ORDER_ID, 'channel'))            AS U_CHANNEL,
    UNIFORM(0, 999, HASH({SEED}, 'ORDERS', ORDER_ID, 'store'))              AS U_STORE,
    UNIFORM(0, 99,  HASH({SEED}, 'ORDERS', ORDER_ID, 'camp'))               AS U_CAMP,
    UNIFORM(0, 999, HASH({SEED}, 'ORDERS', ORDER_ID, 'status'))             AS U_STATUS,
    UNIFORM(1, 5,   HASH({SEED}, 'ORDERS', ORDER_ID, 'deliv'))              AS DELIV_DAYS,
    UNIFORM(2, 25,  HASH({SEED}, 'ORDERS', ORDER_ID, 'ret'))                AS RET_DAYS,
    UNIFORM(0, 99,  HASH({SEED}, 'ORDERS', ORDER_ID, 'items'))              AS U_ITEMS
  FROM g
), cr AS (
  -- les clients numérotés par ancienneté : rang 1 = le plus ancien inscrit
  SELECT CUSTOMER_ID, COUNTRY_CODE,
         ROW_NUMBER() OVER (ORDER BY SIGNUP_DATE, CUSTOMER_ID) AS RK
  FROM CORE.CUSTOMERS
), el AS (
  -- pour chaque jour de la période : combien de clients sont inscrits AVANT ce jour
  -- (somme cumulée ; la ligne du calendrier passe avant les inscriptions du même jour)
  SELECT DAY, N_ELIGIBLE FROM (
    SELECT DAY, IS_CAL,
           SUM(N) OVER (ORDER BY DAY, IS_CAL DESC ROWS UNBOUNDED PRECEDING) AS N_ELIGIBLE
    FROM (
      SELECT DISTINCT DAY, 0 AS N, 1 AS IS_CAL FROM OPS.DAY_SLOTS
      UNION ALL
      SELECT SIGNUP_DATE, COUNT(*), 0 FROM CORE.CUSTOMERS GROUP BY SIGNUP_DATE
    )
  ) WHERE IS_CAL = 1
), j AS (
  -- règle : jamais de commande avant l'inscription du client. Le jour suit le calendrier
  -- (saisonnalité et croissance intactes) ; le client est tiré (Zipf) parmi les seuls clients
  -- déjà inscrits ce jour-là : les plus fidèles sont les plus anciens.
  SELECT d.*, hs.HOUR AS DRAWN_HOUR, cr.CUSTOMER_ID, cr.COUNTRY_CODE, ds.DAY AS ORDER_DAY
  FROM d
  JOIN OPS.DAY_SLOTS  ds ON ds.SLOT = d.DAY_SLOT
  JOIN el                ON el.DAY  = ds.DAY
  JOIN cr                ON cr.RK   = MOD(d.Z_CUST - 1, el.N_ELIGIBLE) + 1
  JOIN REF.HOUR_SLOTS hs ON hs.SLOT = d.HOUR_SLOT
), sc AS (
  SELECT COUNTRY_CODE, MIN(STORE_ID) AS FIRST_ID, COUNT(*) AS NB FROM CORE.STORES WHERE CHANNEL = 'MAGASIN' GROUP BY COUNTRY_CODE
), s AS (
  -- 70 % en ligne ; sinon un magasin du pays du client
  SELECT j.*, IFF(j.U_CHANNEL < 70, 1, sc.FIRST_ID + MOD(j.U_STORE, sc.NB)) AS CAND_STORE
  FROM j LEFT JOIN sc ON sc.COUNTRY_CODE = j.COUNTRY_CODE
), t AS (
  -- règle : jamais dans un magasin pas encore ouvert (sinon, la commande passe en ligne)
  SELECT s.*, IFF(s.CAND_STORE <> 1 AND st.OPENED_AT > s.ORDER_DAY, 1, s.CAND_STORE) AS STORE_ID
  FROM s JOIN CORE.STORES st ON st.STORE_ID = s.CAND_STORE
), k AS (
  -- magasins ouverts de 9 h à 20 h ; 35 % des commandes passées pendant une campagne lui sont attribuées
  SELECT t.*,
    IFF(t.STORE_ID <> 1 AND (t.DRAWN_HOUR < 9 OR t.DRAWN_HOUR > 19), 9 + MOD(t.DRAWN_HOUR, 11), t.DRAWN_HOUR) AS ORDER_HOUR,
    cp.CAMPAIGN_ID, COALESCE(cp.DISCOUNT_RATE, 0)::NUMBER(5,4) AS CAMPAIGN_DISCOUNT
  FROM t
  LEFT JOIN CORE.CAMPAIGNS cp ON t.U_CAMP < 35 AND t.ORDER_DAY BETWEEN cp.START_DATE AND cp.END_DATE
  QUALIFY ROW_NUMBER() OVER (PARTITION BY t.ORDER_ID ORDER BY cp.CAMPAIGN_ID) = 1
), x AS (
  SELECT k.*,
    DATEADD(second, k.ORDER_HOUR * 3600 + k.SEC, k.ORDER_DAY::TIMESTAMP_NTZ) AS ORDER_TS,
    CASE WHEN k.U_STATUS < 40 THEN 'ANNULEE' WHEN k.U_STATUS < 100 THEN 'RETOURNEE' ELSE 'LIVREE' END AS STATUS_0,
    DATEADD(day, 1, '{AS_OF}'::DATE)::TIMESTAMP_NTZ AS END_OF_AS_OF
  FROM k
)
SELECT ORDER_ID, CUSTOMER_ID, STORE_ID, IFF(STORE_ID = 1, 'WEB', 'MAGASIN') AS CHANNEL,
  CAMPAIGN_ID, CAMPAIGN_DISCOUNT, ORDER_TS,
  IFF(STATUS_0 = 'ANNULEE', NULL, IFF(STORE_ID = 1, DATEADD(day, DELIV_DAYS, ORDER_TS), ORDER_TS))     AS DELIV_TS,
  CASE WHEN STATUS_0 = 'ANNULEE' THEN 'ANNULEE'
       WHEN DELIV_TS >= END_OF_AS_OF THEN 'EN_COURS'
       WHEN STATUS_0 = 'RETOURNEE' AND DATEADD(day, RET_DAYS, DELIV_TS) < END_OF_AS_OF THEN 'RETOURNEE'
       ELSE 'LIVREE' END                                                                                 AS STATUS,
  IFF(STATUS IN ('LIVREE', 'RETOURNEE'), DELIV_TS, NULL)                                                 AS DELIVERED_AT,
  IFF(STATUS = 'RETOURNEE', DATEADD(day, RET_DAYS, DELIV_TS), NULL)                                      AS RETURNED_AT,
  CASE WHEN U_ITEMS < 40 THEN 1 WHEN U_ITEMS < 68 THEN 2 WHEN U_ITEMS < 84 THEN 3
       WHEN U_ITEMS < 93 THEN 4 WHEN U_ITEMS < 98 THEN 5 ELSE 6 END                                     AS N_ITEMS
FROM x
$$);

-- 7 · Les lignes de commande, étape 1 : chaque commande × ses lignes, avec le produit tiré.
-- Table intermédiaire VOLONTAIRE : si l'on calcule le produit et que l'on joint le catalogue dans la même
-- requête, la clé produit dépend de deux tables à la fois (commande × numéro de ligne) et l'optimiseur
-- ne peut pas faire de jointure par hachage : il passe en produit cartésien (constaté au premier essai DEMO :
-- 2 M commandes × 20 000 produits × 6 lignes). En matérialisant d'abord PRODUCT_ID, la jointure
-- suivante redevient une simple égalité.
INSERT INTO OPS.STEP_SQL VALUES (7, 'GEN', 'OPS.ITEMS_BASE', 'CTAS', NULL,
'Lignes de commande avant prix : best-sellers (Zipf) et quantité tirés pour chaque ligne',
$$
WITH lines AS (
  SELECT ROW_NUMBER() OVER (ORDER BY SEQ4()) AS LINE_NO FROM TABLE(GENERATOR(ROWCOUNT => 6))
)
SELECT b.ORDER_ID, l.LINE_NO, b.CAMPAIGN_DISCOUNT,
  MOD((ZIPF(1.05, {N_PRODUCTS}, HASH({SEED}, 'ITEMS', b.ORDER_ID, l.LINE_NO, 'prod')) - 1) * 7907, {N_PRODUCTS}) + 1 AS PRODUCT_ID,
  UNIFORM(0, 99, HASH({SEED}, 'ITEMS', b.ORDER_ID, l.LINE_NO, 'qty')) AS U_QTY
FROM OPS.ORDERS_BASE b
JOIN lines l ON l.LINE_NO <= b.N_ITEMS
$$);

-- 8 · Les lignes de commande, étape 2 : prix = catalogue − remise de la campagne (plafonnée par la marge)
INSERT INTO OPS.STEP_SQL VALUES (8, 'GEN', 'CORE.ORDER_ITEMS', 'CTAS', NULL,
'Lignes de commande : prix = catalogue − remise de la campagne (plafonnée par la marge), montants en NUMBER',
$$
SELECT x.ORDER_ID, x.LINE_NO, x.PRODUCT_ID,
  CASE WHEN x.U_QTY < 80 THEN 1 WHEN x.U_QTY < 95 THEN 2 ELSE 3 END       AS QUANTITY,
  p.LIST_PRICE,
  LEAST(x.CAMPAIGN_DISCOUNT, GREATEST(p.MARGIN_RATE - 0.02, 0))::NUMBER(5,4)  AS DISCOUNT_RATE,
  ROUND(p.LIST_PRICE * (1 - DISCOUNT_RATE), 2)::NUMBER(10,2)                AS UNIT_PRICE,
  p.UNIT_COST,
  (UNIT_PRICE * QUANTITY)::NUMBER(12,2)                                     AS LINE_AMOUNT,
  ((UNIT_PRICE - p.UNIT_COST) * QUANTITY)::NUMBER(12,2)                     AS LINE_MARGIN
FROM OPS.ITEMS_BASE x
JOIN CORE.PRODUCTS p ON p.PRODUCT_ID = x.PRODUCT_ID
$$);

-- 9 · Les commandes : le montant n'est JAMAIS tiré au hasard, c'est la somme des lignes
INSERT INTO OPS.STEP_SQL VALUES (9, 'GEN', 'CORE.ORDERS', 'CTAS', NULL,
'Commandes : montant = somme des lignes, au centime',
$$
SELECT b.ORDER_ID, b.CUSTOMER_ID, b.STORE_ID, b.CHANNEL, b.CAMPAIGN_ID, b.ORDER_TS,
  b.STATUS, b.DELIVERED_AT, b.RETURNED_AT,
  i.NB_LINES, i.NB_UNITS, i.TOTAL_AMOUNT, i.TOTAL_MARGIN, 'EUR' AS CURRENCY
FROM OPS.ORDERS_BASE b
JOIN (
  SELECT ORDER_ID, COUNT(*) AS NB_LINES, SUM(QUANTITY) AS NB_UNITS,
         SUM(LINE_AMOUNT) AS TOTAL_AMOUNT, SUM(LINE_MARGIN) AS TOTAL_MARGIN
  FROM CORE.ORDER_ITEMS GROUP BY ORDER_ID
) i ON i.ORDER_ID = b.ORDER_ID
$$);

-- 10 · Le parcours web : 5 événements avant chaque commande en ligne + des visites sans achat
INSERT INTO OPS.STEP_SQL VALUES (10, 'GEN', 'CORE.CUSTOMER_EVENTS', 'CTAS', NULL,
'Parcours web : page, produit, panier, paiement, achat (à la minute de la commande) + visites sans achat',
$$
WITH f AS (
  SELECT * FROM VALUES (1, 'page_view', 18), (2, 'product_view', 12), (3, 'add_to_cart', 6), (4, 'checkout', 2), (5, 'purchase', 0)
  AS v (STEP, EVENT_TYPE, MINUTES_BEFORE)
), first_item AS (
  SELECT ORDER_ID, PRODUCT_ID FROM CORE.ORDER_ITEMS WHERE LINE_NO = 1
), purchase_path AS (
  SELECT o.CUSTOMER_ID, o.ORDER_ID, 'S-' || o.ORDER_ID AS SESSION_ID, f.STEP, f.EVENT_TYPE,
    IFF(f.STEP IN (2, 3), fi.PRODUCT_ID, NULL) AS PRODUCT_ID,
    DATEADD(minute, -(f.MINUTES_BEFORE + IFF(f.STEP < 5, UNIFORM(0, 4, HASH({SEED}, 'EVENTS', o.ORDER_ID, f.STEP)), 0)), o.ORDER_TS) AS EVENT_TS
  FROM CORE.ORDERS o
  JOIN first_item fi ON fi.ORDER_ID = o.ORDER_ID
  CROSS JOIN f
  WHERE o.CHANNEL = 'WEB'
), b AS (
  SELECT g.SID,
    UNIFORM(1, {N_DAY_SLOTS},  HASH({SEED}, 'BROWSE', g.SID, 'day'))    AS DAY_SLOT,
    UNIFORM(1, {N_HOUR_SLOTS}, HASH({SEED}, 'BROWSE', g.SID, 'hour'))   AS HOUR_SLOT,
    UNIFORM(0, 3599, HASH({SEED}, 'BROWSE', g.SID, 'sec'))              AS SEC,
    UNIFORM(0, 99,   HASH({SEED}, 'BROWSE', g.SID, 'known'))            AS U_KNOWN,
    UNIFORM(1, {N_CUSTOMERS}, HASH({SEED}, 'BROWSE', g.SID, 'cust'))    AS CAND_CUSTOMER,
    MOD((ZIPF(1.05, {N_PRODUCTS}, HASH({SEED}, 'BROWSE', g.SID, 'prod')) - 1) * 7907, {N_PRODUCTS}) + 1 AS PRODUCT_ID,
    UNIFORM(1, 3, HASH({SEED}, 'BROWSE', g.SID, 'depth'))               AS DEPTH
  FROM (SELECT ROW_NUMBER() OVER (ORDER BY SEQ8()) AS SID FROM TABLE(GENERATOR(ROWCOUNT => {N_BROWSE}))) g
), browse_path AS (
  -- 40 % des visiteurs sont des clients connectés (déjà inscrits ce jour-là), les autres sont anonymes
  SELECT IFF(b.U_KNOWN < 40 AND c.SIGNUP_DATE <= ds.DAY, b.CAND_CUSTOMER, NULL) AS CUSTOMER_ID,
    NULL::NUMBER AS ORDER_ID, 'B-' || b.SID AS SESSION_ID, f.STEP, f.EVENT_TYPE,
    IFF(f.STEP >= 2, b.PRODUCT_ID, NULL) AS PRODUCT_ID,
    LEAST(DATEADD(minute, (f.STEP - 1) * 3, DATEADD(second, hs.HOUR * 3600 + b.SEC, ds.DAY::TIMESTAMP_NTZ)),
          DATEADD(second, 86399, '{AS_OF}'::DATE::TIMESTAMP_NTZ)) AS EVENT_TS
  FROM b
  JOIN OPS.DAY_SLOTS  ds ON ds.SLOT = b.DAY_SLOT
  JOIN REF.HOUR_SLOTS hs ON hs.SLOT = b.HOUR_SLOT
  JOIN CORE.CUSTOMERS c  ON c.CUSTOMER_ID = b.CAND_CUSTOMER
  JOIN f ON f.STEP <= b.DEPTH
), u AS (
  SELECT * FROM purchase_path UNION ALL SELECT * FROM browse_path
)
SELECT ROW_NUMBER() OVER (ORDER BY EVENT_TS, SESSION_ID, STEP) AS EVENT_ID,
  SESSION_ID, CUSTOMER_ID, ORDER_ID, EVENT_TYPE, PRODUCT_ID, EVENT_TS,
  CASE WHEN UNIFORM(0, 99, HASH({SEED}, 'DEVICE', SESSION_ID)) < 62 THEN 'MOBILE'
       WHEN UNIFORM(0, 99, HASH({SEED}, 'DEVICE', SESSION_ID)) < 92 THEN 'ORDINATEUR'
       ELSE 'TABLETTE' END AS DEVICE
FROM u
$$);

-- 11 à 17 · RAW_SIM : les mêmes données « telles qu'elles arrivent », avec leur source et leur heure d'arrivée
INSERT INTO OPS.STEP_SQL VALUES (11, 'RAW', 'RAW_SIM.STORES', 'CTAS', NULL, 'Copie source : référentiel magasins',
$$ SELECT s.*, 'REFERENTIEL' AS SOURCE_SYSTEM, '{AS_OF}'::DATE::TIMESTAMP_NTZ AS INGESTED_AT FROM CORE.STORES s $$);
INSERT INTO OPS.STEP_SQL VALUES (12, 'RAW', 'RAW_SIM.CUSTOMERS', 'CTAS', NULL, 'Copie source : CRM',
$$ SELECT c.*, 'CRM' AS SOURCE_SYSTEM,
     DATEADD(minute, UNIFORM(1, 600, HASH({SEED}, 'RAW', 'CUSTOMERS', c.CUSTOMER_ID)), c.SIGNUP_DATE::TIMESTAMP_NTZ) AS INGESTED_AT
   FROM CORE.CUSTOMERS c $$);
INSERT INTO OPS.STEP_SQL VALUES (13, 'RAW', 'RAW_SIM.PRODUCTS', 'CTAS', NULL, 'Copie source : PIM (catalogue)',
$$ SELECT p.*, 'PIM' AS SOURCE_SYSTEM, p.LAUNCHED_AT::TIMESTAMP_NTZ AS INGESTED_AT FROM CORE.PRODUCTS p $$);
INSERT INTO OPS.STEP_SQL VALUES (14, 'RAW', 'RAW_SIM.CAMPAIGNS', 'CTAS', NULL, 'Copie source : outil marketing',
$$ SELECT c.*, 'MARKETING' AS SOURCE_SYSTEM, DATEADD(day, -7, c.START_DATE)::TIMESTAMP_NTZ AS INGESTED_AT FROM CORE.CAMPAIGNS c $$);
INSERT INTO OPS.STEP_SQL VALUES (15, 'RAW', 'RAW_SIM.ORDERS', 'CTAS', NULL, 'Copie source : site web et caisses',
$$ SELECT o.*, IFF(o.CHANNEL = 'WEB', 'SITE_WEB', 'CAISSE') AS SOURCE_SYSTEM,
     DATEADD(minute, UNIFORM(1, 30, HASH({SEED}, 'RAW', 'ORDERS', o.ORDER_ID)), o.ORDER_TS) AS INGESTED_AT
   FROM CORE.ORDERS o $$);
INSERT INTO OPS.STEP_SQL VALUES (16, 'RAW', 'RAW_SIM.ORDER_ITEMS', 'CTAS', NULL, 'Copie source : lignes de commande',
$$ SELECT i.*, IFF(o.CHANNEL = 'WEB', 'SITE_WEB', 'CAISSE') AS SOURCE_SYSTEM,
     DATEADD(minute, UNIFORM(1, 30, HASH({SEED}, 'RAW', 'ORDERS', i.ORDER_ID)), o.ORDER_TS) AS INGESTED_AT
   FROM CORE.ORDER_ITEMS i JOIN CORE.ORDERS o ON o.ORDER_ID = i.ORDER_ID $$);
INSERT INTO OPS.STEP_SQL VALUES (17, 'RAW', 'RAW_SIM.CUSTOMER_EVENTS', 'CTAS', NULL, 'Copie source : tracking web',
$$ SELECT e.*, 'TRACKING_WEB' AS SOURCE_SYSTEM,
     DATEADD(second, UNIFORM(5, 600, HASH({SEED}, 'RAW', 'EVENTS', e.EVENT_ID)), e.EVENT_TS) AS INGESTED_AT
   FROM CORE.CUSTOMER_EVENTS e $$);

-- 21 à 27 · Les anomalies contrôlées. Chaque type a sa tranche de hash (disjointe des autres
-- sur la même table) : [0, B) puis [B, 2B). B = taux × 1 000 000. Chaque UPDATE/INSERT est compté.
INSERT INTO OPS.STEP_SQL VALUES (21, 'ANOMALY', 'RAW_SIM.ORDERS', 'DML', 'DOUBLON',
'La même commande envoyée deux fois (nouvelle heure d''arrivée)',
$$ INSERT INTO RAW_SIM.ORDERS
   SELECT * EXCLUDE (INGESTED_AT), DATEADD(minute, 47, INGESTED_AT)
   FROM RAW_SIM.ORDERS
   WHERE MOD(ABS(HASH({SEED}, 'ANOM', 'ORDERS', ORDER_ID)), 1000000) < {B} $$);
INSERT INTO OPS.STEP_SQL VALUES (22, 'ANOMALY', 'RAW_SIM.ORDERS', 'DML', 'DATE_FUTURE',
'Une commande datée après la date de référence (horloge de caisse déréglée)',
$$ UPDATE RAW_SIM.ORDERS SET ORDER_TS = DATEADD(day, 1 + MOD(ORDER_ID, 30), '{AS_OF}'::DATE::TIMESTAMP_NTZ)
   WHERE MOD(ABS(HASH({SEED}, 'ANOM', 'ORDERS', ORDER_ID)), 1000000) >= {B}
     AND MOD(ABS(HASH({SEED}, 'ANOM', 'ORDERS', ORDER_ID)), 1000000) <  {B} * 2 $$);
INSERT INTO OPS.STEP_SQL VALUES (23, 'ANOMALY', 'RAW_SIM.CUSTOMERS', 'DML', 'EMAIL_NULL',
'Un client sans e-mail',
$$ UPDATE RAW_SIM.CUSTOMERS SET EMAIL = NULL
   WHERE MOD(ABS(HASH({SEED}, 'ANOM', 'CUSTOMERS', CUSTOMER_ID)), 1000000) < {B} $$);
INSERT INTO OPS.STEP_SQL VALUES (24, 'ANOMALY', 'RAW_SIM.CUSTOMERS', 'DML', 'PAYS_MAL_ECRIT',
'Un code pays mal écrit (« Fr », « fr »)',
$$ UPDATE RAW_SIM.CUSTOMERS SET COUNTRY_CODE = IFF(MOD(CUSTOMER_ID, 2) = 0, INITCAP(COUNTRY_CODE), LOWER(COUNTRY_CODE))
   WHERE MOD(ABS(HASH({SEED}, 'ANOM', 'CUSTOMERS', CUSTOMER_ID)), 1000000) >= {B}
     AND MOD(ABS(HASH({SEED}, 'ANOM', 'CUSTOMERS', CUSTOMER_ID)), 1000000) <  {B} * 2 $$);
INSERT INTO OPS.STEP_SQL VALUES (25, 'ANOMALY', 'RAW_SIM.ORDER_ITEMS', 'DML', 'QUANTITE_NEGATIVE',
'Une quantité négative',
$$ UPDATE RAW_SIM.ORDER_ITEMS SET QUANTITY = -QUANTITY
   WHERE MOD(ABS(HASH({SEED}, 'ANOM', 'ITEMS', ORDER_ID, LINE_NO)), 1000000) < {B} $$);
INSERT INTO OPS.STEP_SQL VALUES (26, 'ANOMALY', 'RAW_SIM.ORDER_ITEMS', 'DML', 'PRODUIT_INCONNU',
'Une ligne vers un produit qui n''existe pas',
$$ UPDATE RAW_SIM.ORDER_ITEMS SET PRODUCT_ID = {N_PRODUCTS} + 1 + MOD(ORDER_ID, 1000)
   WHERE MOD(ABS(HASH({SEED}, 'ANOM', 'ITEMS', ORDER_ID, LINE_NO)), 1000000) >= {B}
     AND MOD(ABS(HASH({SEED}, 'ANOM', 'ITEMS', ORDER_ID, LINE_NO)), 1000000) <  {B} * 2 $$);
INSERT INTO OPS.STEP_SQL VALUES (27, 'ANOMALY', 'RAW_SIM.CUSTOMER_EVENTS', 'DML', 'EVENEMENT_EN_RETARD',
'Un événement arrivé avec au moins 3 jours de retard',
$$ UPDATE RAW_SIM.CUSTOMER_EVENTS SET INGESTED_AT = DATEADD(hour, 72 + MOD(EVENT_ID, 48), EVENT_TS)
   WHERE MOD(ABS(HASH({SEED}, 'ANOM', 'EVENTS', EVENT_ID)), 1000000) < {B} $$);

-- ---------------------------------------------------------------------------
-- 3. OPS.RUN_STEP : exécute une étape CTAS et la journalise
-- ---------------------------------------------------------------------------
CREATE OR REPLACE PROCEDURE OPS.RUN_STEP(RUN_ID NUMBER, STEP_NO NUMBER, PHASE STRING, TARGET STRING, SELECT_SQL STRING)
RETURNS NUMBER
LANGUAGE SQL
EXECUTE AS OWNER
AS
$$
DECLARE
  v_t0  TIMESTAMP_LTZ;
  v_t1  TIMESTAMP_LTZ;
  v_qid STRING;
  v_nb  NUMBER;
  v_ddl STRING;
BEGIN
  v_ddl := 'CREATE OR REPLACE TABLE ' || TARGET || ' AS ' || SELECT_SQL;
  v_t0 := CURRENT_TIMESTAMP();
  EXECUTE IMMEDIATE :v_ddl;
  v_qid := LAST_QUERY_ID();
  v_t1 := CURRENT_TIMESTAMP();
  SELECT COUNT(*) INTO :v_nb FROM IDENTIFIER(:TARGET);
  INSERT INTO OPS.GEN_STEPS (RUN_ID, STEP_NO, PHASE, TARGET, QUERY_ID, STARTED_AT, ENDED_AT, ROWS_PRODUCED, STATUS, SQL_TEXT)
    VALUES (:RUN_ID, :STEP_NO, :PHASE, :TARGET, :v_qid, :v_t0, :v_t1, :v_nb, 'OK', :SELECT_SQL);
  RETURN v_nb;
END;
$$;

-- ---------------------------------------------------------------------------
-- 4. OPS.GENERATE_DATASET : la procédure principale
--    Retourne un objet { run_id, status, message | rows_core, fingerprint, tests_ok, tests_total }.
--    Une erreur de paramètre ne fait RIEN écrire dans CORE ni RAW_SIM : le run est noté ECHEC.
-- ---------------------------------------------------------------------------
CREATE OR REPLACE PROCEDURE OPS.GENERATE_DATASET(PRESET STRING, SEED NUMBER, AS_OF DATE, ANOMALY_RATE FLOAT)
RETURNS OBJECT
LANGUAGE SQL
EXECUTE AS OWNER
AS
$$
DECLARE
  v_run_id   NUMBER;
  v_preset   STRING;
  v_cnt      NUMBER;
  v_msg      STRING;
  v_cur_wh   STRING;
  v_nc NUMBER; v_np NUMBER; v_no NUMBER; v_br FLOAT; v_wh STRING; v_manual BOOLEAN;
  v_nds NUMBER; v_nhs NUMBER;
  v_sql STRING; v_step NUMBER; v_phase STRING; v_target STRING; v_kind STRING; v_atype STRING; v_desc STRING;
  v_t0 TIMESTAMP_LTZ; v_t1 TIMESTAMP_LTZ; v_qid STRING; v_rows NUMBER;
  v_fp NUMBER; v_fp_raw NUMBER; v_rows_core NUMBER; v_ok NUMBER; v_total NUMBER;
  c_steps CURSOR FOR SELECT STEP_NO, PHASE, TARGET, KIND, ANOMALY_TYPE, DESCRIPTION, SQL_TEMPLATE FROM OPS.STEP_SQL ORDER BY STEP_NO;
BEGIN
  v_preset := UPPER(TRIM(COALESCE(PRESET, '')));
  SELECT OPS.SEQ_RUN.NEXTVAL INTO :v_run_id;
  SELECT CURRENT_WAREHOUSE() INTO :v_cur_wh;
  INSERT INTO OPS.GEN_RUNS (RUN_ID, PRESET, SEED, AS_OF, ANOMALY_RATE, WAREHOUSE_NAME, STATUS, STARTED_AT)
    SELECT :v_run_id, :v_preset, :SEED, :AS_OF, :ANOMALY_RATE, :v_cur_wh, 'EN_COURS', CURRENT_TIMESTAMP();

  -- 1. Vérifier les paramètres AVANT d'écrire quoi que ce soit
  SELECT COUNT(*) INTO :v_cnt FROM REF.PRESETS WHERE PRESET = :v_preset;
  IF (v_cnt = 0) THEN
    v_msg := 'Taille inconnue : « ' || v_preset || ' ». Valeurs possibles : SMALL, DEMO, BENCHMARK.';
  ELSEIF (SEED IS NULL OR SEED < 0 OR SEED > 2147483647) THEN
    v_msg := 'Le seed doit être un entier entre 0 et 2147483647.';
  ELSEIF (AS_OF IS NULL OR AS_OF < '2022-01-01'::DATE OR AS_OF > CURRENT_DATE()) THEN
    v_msg := 'La date de référence doit être comprise entre le 01/01/2022 et aujourd''hui.';
  ELSEIF (ANOMALY_RATE IS NULL OR ANOMALY_RATE < 0 OR ANOMALY_RATE > 0.10) THEN
    v_msg := 'Le taux d''anomalies doit être compris entre 0 et 0,10 (10 %).';
  END IF;
  IF (v_msg IS NULL) THEN
    SELECT NB_CUSTOMERS, NB_PRODUCTS, NB_ORDERS, BROWSE_RATIO, WAREHOUSE, MANUAL_ONLY
      INTO :v_nc, :v_np, :v_no, :v_br, :v_wh, :v_manual
      FROM REF.PRESETS WHERE PRESET = :v_preset;
    IF (v_manual AND COALESCE(v_cur_wh, '') <> v_wh) THEN
      v_msg := 'Le preset ' || v_preset || ' se lance uniquement à la main, sur le warehouse ' || v_wh || ' (voir 08_benchmark.sql).';
    END IF;
  END IF;
  IF (v_msg IS NOT NULL) THEN
    UPDATE OPS.GEN_RUNS SET STATUS = 'ECHEC', ERROR_MESSAGE = :v_msg, ENDED_AT = CURRENT_TIMESTAMP() WHERE RUN_ID = :v_run_id;
    RETURN OBJECT_CONSTRUCT('run_id', v_run_id, 'status', 'ECHEC', 'message', v_msg);
  END IF;

  -- 2. Les étapes, dans l'ordre de OPS.STEP_SQL
  SELECT COUNT(*) INTO :v_nhs FROM REF.HOUR_SLOTS;
  v_nds := 0;
  FOR rec IN c_steps DO
    v_step := rec.STEP_NO; v_phase := rec.PHASE; v_target := rec.TARGET; v_kind := rec.KIND;
    v_atype := rec.ANOMALY_TYPE; v_desc := rec.DESCRIPTION;
    v_sql := rec.SQL_TEMPLATE;
    v_sql := REPLACE(v_sql, '{SEED}',         SEED::STRING);
    v_sql := REPLACE(v_sql, '{AS_OF}',        TO_CHAR(AS_OF, 'YYYY-MM-DD'));
    v_sql := REPLACE(v_sql, '{N_CUSTOMERS}',  v_nc::STRING);
    v_sql := REPLACE(v_sql, '{N_PRODUCTS}',   v_np::STRING);
    v_sql := REPLACE(v_sql, '{N_ORDERS}',     v_no::STRING);
    v_sql := REPLACE(v_sql, '{N_BROWSE}',     ROUND(v_no * v_br)::NUMBER::STRING);
    v_sql := REPLACE(v_sql, '{N_DAY_SLOTS}',  v_nds::STRING);
    v_sql := REPLACE(v_sql, '{N_HOUR_SLOTS}', v_nhs::STRING);
    v_sql := REPLACE(v_sql, '{B}',            ROUND(ANOMALY_RATE * 1000000)::NUMBER::STRING);
    IF (v_kind = 'CTAS') THEN
      CALL OPS.RUN_STEP(:v_run_id, :v_step, :v_phase, :v_target, :v_sql);
    ELSE
      v_t0 := CURRENT_TIMESTAMP();
      EXECUTE IMMEDIATE :v_sql;
      v_rows := SQLROWCOUNT;
      v_qid := LAST_QUERY_ID();
      v_t1 := CURRENT_TIMESTAMP();
      INSERT INTO OPS.GEN_STEPS (RUN_ID, STEP_NO, PHASE, TARGET, QUERY_ID, STARTED_AT, ENDED_AT, ROWS_PRODUCED, STATUS, SQL_TEXT)
        VALUES (:v_run_id, :v_step, :v_phase, :v_target, :v_qid, :v_t0, :v_t1, :v_rows, 'OK', :v_sql);
      INSERT INTO RAW_SIM.ANOMALY_LOG (RUN_ID, TARGET, ANOMALY_TYPE, NB_ROWS, RULE, LOGGED_AT)
        VALUES (:v_run_id, :v_target, :v_atype, :v_rows, :v_desc, CURRENT_TIMESTAMP());
    END IF;
    IF (v_target = 'OPS.DAY_SLOTS') THEN
      SELECT COUNT(*) INTO :v_nds FROM OPS.DAY_SLOTS;
    END IF;
  END FOR;

  -- 3. L'empreinte : même seed + mêmes paramètres => même empreinte (HASH_AGG ne dépend pas de l'ordre des lignes)
  SELECT HASH_AGG(H) INTO :v_fp FROM (
    SELECT HASH_AGG(*) AS H FROM CORE.STORES      UNION ALL SELECT HASH_AGG(*) FROM CORE.CUSTOMERS
    UNION ALL SELECT HASH_AGG(*) FROM CORE.PRODUCTS UNION ALL SELECT HASH_AGG(*) FROM CORE.CAMPAIGNS
    UNION ALL SELECT HASH_AGG(*) FROM CORE.ORDERS   UNION ALL SELECT HASH_AGG(*) FROM CORE.ORDER_ITEMS
    UNION ALL SELECT HASH_AGG(*) FROM CORE.CUSTOMER_EVENTS);
  SELECT HASH_AGG(H) INTO :v_fp_raw FROM (
    SELECT HASH_AGG(*) AS H FROM RAW_SIM.CUSTOMERS UNION ALL SELECT HASH_AGG(*) FROM RAW_SIM.ORDERS
    UNION ALL SELECT HASH_AGG(*) FROM RAW_SIM.ORDER_ITEMS UNION ALL SELECT HASH_AGG(*) FROM RAW_SIM.CUSTOMER_EVENTS);
  SELECT SUM(ROWS_PRODUCED) INTO :v_rows_core FROM OPS.GEN_STEPS
    WHERE RUN_ID = :v_run_id AND PHASE = 'GEN' AND TARGET LIKE 'CORE.%';
  UPDATE OPS.GEN_RUNS SET ROWS_CORE = :v_rows_core, FINGERPRINT_CORE = :v_fp, FINGERPRINT_RAW = :v_fp_raw
    WHERE RUN_ID = :v_run_id;

  -- 4. Les contrôles (05_validation.sql), chronométrés comme une étape
  v_t0 := CURRENT_TIMESTAMP();
  CALL OPS.RUN_TESTS(:v_run_id);
  v_t1 := CURRENT_TIMESTAMP();
  SELECT COUNT_IF(STATUS = 'OK'), COUNT(*) INTO :v_ok, :v_total FROM QA.TEST_RESULTS WHERE RUN_ID = :v_run_id;
  INSERT INTO OPS.GEN_STEPS (RUN_ID, STEP_NO, PHASE, TARGET, QUERY_ID, STARTED_AT, ENDED_AT, ROWS_PRODUCED, STATUS)
    VALUES (:v_run_id, 90, 'QA', 'QA.TEST_RESULTS', NULL, :v_t0, :v_t1, :v_total, 'OK');

  UPDATE OPS.GEN_RUNS SET STATUS = 'SUCCES', ENDED_AT = CURRENT_TIMESTAMP(), TESTS_OK = :v_ok, TESTS_TOTAL = :v_total
    WHERE RUN_ID = :v_run_id;
  RETURN OBJECT_CONSTRUCT('run_id', v_run_id, 'status', 'SUCCES', 'rows_core', v_rows_core,
                          'fingerprint', v_fp, 'tests_ok', v_ok, 'tests_total', v_total);
EXCEPTION
  WHEN OTHER THEN
    v_msg := SQLERRM;
    UPDATE OPS.GEN_RUNS SET STATUS = 'ECHEC', ERROR_MESSAGE = :v_msg, ENDED_AT = CURRENT_TIMESTAMP() WHERE RUN_ID = :v_run_id;
    RETURN OBJECT_CONSTRUCT('run_id', v_run_id, 'status', 'ECHEC', 'message', v_msg);
END;
$$;

-- Droits : l'app et les testeurs peuvent lancer une génération (avec les droits du propriétaire),
-- sans pouvoir créer ni supprimer de tables eux-mêmes.
GRANT USAGE ON PROCEDURE OPS.GENERATE_DATASET(STRING, NUMBER, DATE, FLOAT) TO ROLE DH_M06_APP;
GRANT SELECT ON TABLE OPS.STEP_SQL TO ROLE DH_M06_APP;

-- Exemple (SMALL, quelques secondes à mesurer) :
-- CALL OPS.GENERATE_DATASET('SMALL', 42, CURRENT_DATE() - 1, 0.005);
