"""
Data Factory · ShopNord (entreprise fictive) — Mission 06 DataHouz
Streamlit in Snowflake : générer, explorer, vérifier et mesurer des données synthétiques.

Toutes les valeurs affichées viennent des tables de DH_M06_FACTORY (CORE, RAW_SIM, QA, OPS).
Aucun résultat n'est simulé : si une donnée manque, l'app le dit.
"""
from __future__ import annotations

import datetime as dt
import json
import time

import altair as alt
import pandas as pd
import streamlit as st
from snowflake.snowpark.context import get_active_session

import datahouz_ui as ui

st.set_page_config(page_title="Data Factory · ShopNord", page_icon="🏭", layout="wide")
ui.inject_css()
session = get_active_session()
session.sql("USE DATABASE DH_M06_FACTORY").collect()

PAGES = ["Générer", "Explorer", "Distributions", "Qualité", "Mesures", "Export"]
TABLES_CORE = ["STORES", "CUSTOMERS", "PRODUCTS", "CAMPAIGNS", "ORDERS", "ORDER_ITEMS", "CUSTOMER_EVENTS"]
LIBELLES = {"STORES": "Magasins", "CUSTOMERS": "Clients", "PRODUCTS": "Produits", "CAMPAIGNS": "Campagnes",
            "ORDERS": "Commandes", "ORDER_ITEMS": "Lignes de commande", "CUSTOMER_EVENTS": "Événements web"}


# ------------------------------------------------------------------ accès aux données
def df(sql: str) -> pd.DataFrame:
    return session.sql(sql).to_pandas()


def one(sql: str):
    rows = session.sql(sql).collect()
    return rows[0] if rows else None


@st.cache_data(ttl=600, show_spinner=False)
def cached(sql: str, cle: int) -> pd.DataFrame:
    """Résultat mis en cache pour un run donné (cle = run_id) : recalculé si le run change."""
    return df(sql)


def dernier_run():
    return one("SELECT * FROM OPS.V_RUNS WHERE STATUS = 'SUCCES' ORDER BY RUN_ID DESC LIMIT 1")


def runs() -> pd.DataFrame:
    return df("SELECT * FROM OPS.V_RUNS ORDER BY RUN_ID DESC LIMIT 50")


# Axes en français : dates en MM/AAAA, milliers séparés par une espace
AXE_NOMBRE = alt.Axis(labelExpr="replace(format(datum.value, ',.0f'), /,/g, ' ')")
AXE_DATE = alt.Axis(format="%m/%Y", labelAngle=0)


def chart_theme(c: alt.Chart) -> alt.Chart:
    return (c.configure_view(strokeWidth=0)
             .configure_axis(labelColor=ui.GRIS, titleColor=ui.GRIS, gridColor="#16304F", domainColor=ui.BORD)
             .configure_legend(labelColor=ui.GRIS, titleColor=ui.GRIS)
             .configure(background="transparent"))


# ------------------------------------------------------------------ barre latérale
with st.sidebar:
    st.markdown(f"### 🏭 Data Factory")
    st.caption("ShopNord · entreprise fictive · données 100 % synthétiques")
    page = st.radio("Navigation", PAGES, label_visibility="collapsed")
    st.divider()
    r = dernier_run()
    if r is None:
        st.markdown(ui.status_badge("NON_EXECUTE") + " Aucun jeu généré", unsafe_allow_html=True)
    else:
        st.markdown(f"**Jeu actif** · run n° {r['RUN_ID']}")
        st.markdown(ui.status_badge(r["STATUS"]), unsafe_allow_html=True)
        st.caption(f"{r['PRESET']} · seed {r['SEED']} · au {r['AS_OF']:%d/%m/%Y} · anomalies {ui.fmt_pct(r['ANOMALY_RATE'])}")
        st.caption(f"{ui.fmt_int(r['ROWS_CORE'])} lignes · {ui.fmt_duree(r['DURATION_S'])} · "
                   f"contrôles {r['TESTS_OK']}/{r['TESTS_TOTAL']}")
    st.caption(f"Warehouse : {one('SELECT CURRENT_WAREHOUSE() AS W')['W']}")


# ================================================================== 1. GÉNÉRER
def page_generer():
    ui.header("Générer un jeu de données", "7 tables reliées, des comportements réalistes, des anomalies comptées. Même seed = mêmes données.")
    presets = df("SELECT * FROM REF.PRESETS ORDER BY NB_ORDERS")
    nb_etapes = one("SELECT COUNT(*) AS N FROM OPS.STEP_SQL")["N"] + 1  # + les contrôles

    with st.form("generer"):
        c1, c2, c3, c4 = st.columns([1.3, 1, 1, 1])
        preset = c1.selectbox("Taille", presets["PRESET"].tolist(), index=0,
                              format_func=lambda p: f"{p} · {ui.fmt_int(presets.set_index('PRESET').loc[p, 'NB_ORDERS'])} commandes")
        seed = c2.number_input("Seed", min_value=0, max_value=2147483647, value=42, step=1)
        as_of = c3.date_input("Date de référence", value=dt.date.today() - dt.timedelta(days=1),
                              min_value=dt.date(2022, 1, 1), max_value=dt.date.today())
        taux = c4.number_input("Taux d'anomalies (RAW_SIM)", min_value=0.0, max_value=0.10, value=0.005, step=0.001, format="%.3f")
        p = presets.set_index("PRESET").loc[preset]
        st.caption(f"{p['DESCRIPTION']} · {ui.fmt_int(p['NB_CUSTOMERS'])} clients · {ui.fmt_int(p['NB_PRODUCTS'])} produits · "
                   f"{ui.fmt_int(p['NB_ORDERS'])} commandes · warehouse {p['WAREHOUSE']}")
        confirme = True
        if bool(p["MANUAL_ONLY"]):
            ui.note("Ce preset se lance <b>uniquement à la main</b>, sur son warehouse dédié "
                    f"({p['WAREHOUSE']}, 4 crédits par heure) : voir <code>08_benchmark.sql</code>. "
                    "Depuis l'app, la procédure le refusera et notera l'essai en échec.")
            confirme = st.checkbox("Je comprends, lancer quand même (la procédure refusera ici)")
        lancer = st.form_submit_button("Générer", type="primary")

    if lancer and confirme:
        appel = (f"CALL OPS.GENERATE_DATASET('{preset}', {int(seed)}, "
                 f"'{as_of.isoformat()}'::DATE, {float(taux)})")
        avant = one("SELECT COALESCE(MAX(RUN_ID), 0) AS M FROM OPS.GEN_RUNS")["M"]
        job = session.sql(appel).collect_nowait()
        zone = st.empty()
        barre = st.progress(0.0, text="Démarrage…")
        t0 = time.time()
        run_id = None
        while not job.is_done():
            time.sleep(1.5)
            if run_id is None:
                rr = one(f"SELECT MAX(RUN_ID) AS R FROM OPS.GEN_RUNS WHERE RUN_ID > {avant}")
                run_id = rr["R"] if rr else None
            if run_id:
                etapes = df(f"SELECT STEP_NO, TARGET, ROWS_PRODUCED, DURATION_S FROM OPS.V_STEPS "
                            f"WHERE RUN_ID = {run_id} ORDER BY STEP_NO")
                with zone.container():
                    for _, e in etapes.iterrows():
                        ui.step_row(e["STEP_NO"], e["TARGET"], f"{ui.fmt_int(e['ROWS_PRODUCED'])} lignes · {ui.fmt_duree(e['DURATION_S'])}", "OK")
                barre.progress(min(len(etapes) / nb_etapes, 0.99),
                               text=f"{len(etapes)} étapes sur {nb_etapes} · {ui.fmt_duree(time.time() - t0)}")
        res = job.result()
        resultat = json.loads(res[0][0]) if res and res[0][0] else {}
        barre.progress(1.0, text="Terminé")
        st.cache_data.clear()
        if resultat.get("status") == "SUCCES":
            rr = one(f"SELECT * FROM OPS.V_RUNS WHERE RUN_ID = {resultat['run_id']}")
            st.success(f"Run n° {resultat['run_id']} : {ui.fmt_int(resultat['rows_core'])} lignes générées en "
                       f"{ui.fmt_duree(rr['DURATION_S'])} · contrôles {resultat['tests_ok']}/{resultat['tests_total']}")
        else:
            st.error(f"Échec du run n° {resultat.get('run_id', '?')} : {resultat.get('message', 'erreur inconnue')}")

    st.subheader("Historique des runs")
    h = runs()
    if h.empty:
        st.info("Aucun run pour l'instant.")
        return
    h["EMPREINTE"] = h["FINGERPRINT_CORE"].apply(lambda x: "—" if pd.isna(x) else format(int(x) & 0xFFFFFFFFFFFFFFFF, "016X"))
    h["DURÉE"] = h["DURATION_S"].apply(ui.fmt_duree)
    st.dataframe(h[["RUN_ID", "PRESET", "SEED", "AS_OF", "ANOMALY_RATE", "WAREHOUSE_NAME", "STATUS", "DURÉE",
                    "ROWS_CORE", "TESTS_OK", "TESTS_TOTAL", "EMPREINTE", "ERROR_MESSAGE"]],
                 use_container_width=True, hide_index=True)
    ui.note("<b>Empreinte</b> : HASH_AGG de toutes les tables propres. Deux runs avec le même preset, le même seed, "
            "la même date et le même taux d'anomalies doivent avoir la même empreinte (contrôle T08).")


# ================================================================== 2. EXPLORER
def page_explorer():
    ui.header("Explorer les tables", "Les 7 tables propres (CORE) et leurs copies « sources » avec anomalies (RAW_SIM).")
    r = dernier_run()
    if r is None:
        st.info("Générez d'abord un jeu de données (page Générer).")
        return
    tailles = cached("SELECT * FROM OPS.V_TABLE_SIZES ORDER BY TABLE_SCHEMA, TABLE_NAME", r["RUN_ID"])
    core = tailles[tailles["TABLE_SCHEMA"] == "CORE"].set_index("TABLE_NAME")
    cols = st.columns(4) + st.columns(3)
    for c, t in zip(cols, TABLES_CORE):
        with c:
            n = core.loc[t, "ROW_COUNT"] if t in core.index else None
            mo = core.loc[t, "MO"] if t in core.index else None
            ui.kpi_card(LIBELLES[t], ui.fmt_int(n), f"{mo} Mo" if mo is not None else "")

    st.subheader("Aperçu")
    c1, c2, c3 = st.columns([1, 1.4, 2])
    schema = c1.selectbox("Schéma", ["CORE", "RAW_SIM"])
    table = c2.selectbox("Table", TABLES_CORE, format_func=lambda t: f"{LIBELLES[t]} ({t})")
    filtre = c3.text_input("Filtre SQL facultatif (ex. COUNTRY_CODE = 'SN')", "")
    where = f"WHERE {filtre}" if filtre.strip() else ""
    try:
        st.dataframe(df(f"SELECT * FROM {schema}.{table} {where} LIMIT 200"), use_container_width=True, hide_index=True)
    except Exception as e:  # filtre invalide : on l'explique au lieu de planter
        st.error(f"Filtre invalide : {e}")

    st.subheader("Une commande, de bout en bout")
    max_id = one("SELECT MAX(ORDER_ID) AS M FROM CORE.ORDERS")["M"]
    oid = st.number_input("Numéro de commande", min_value=1, max_value=int(max_id), value=min(123456, int(max_id)), step=1)
    o = df(f"SELECT o.*, s.STORE_NAME, c.CAMPAIGN_NAME FROM CORE.ORDERS o JOIN CORE.STORES s ON s.STORE_ID = o.STORE_ID "
           f"LEFT JOIN CORE.CAMPAIGNS c ON c.CAMPAIGN_ID = o.CAMPAIGN_ID WHERE o.ORDER_ID = {int(oid)}")
    if o.empty:
        st.warning("Commande introuvable.")
        return
    o = o.iloc[0]
    cl = df(f"SELECT * FROM CORE.CUSTOMERS WHERE CUSTOMER_ID = {int(o['CUSTOMER_ID'])}").iloc[0]
    k1, k2, k3, k4 = st.columns(4)
    with k1: ui.kpi_card("Client", f"{cl['FIRST_NAME']} {cl['LAST_NAME']}", f"{cl['CITY']} ({cl['COUNTRY_CODE']}) · inscrit le {cl['SIGNUP_DATE']:%d/%m/%Y}")
    with k2: ui.kpi_card("Commande", f"{o['ORDER_TS']:%d/%m/%Y %H:%M}", f"{o['STORE_NAME']} · {o['STATUS']}")
    with k3: ui.kpi_card("Montant", ui.fmt_eur(o["TOTAL_AMOUNT"]), f"{int(o['NB_LINES'])} lignes · marge {ui.fmt_eur(o['TOTAL_MARGIN'])}")
    with k4: ui.kpi_card("Campagne", o["CAMPAIGN_NAME"] or "aucune", "")
    lignes = df(f"SELECT i.LINE_NO, p.PRODUCT_NAME, p.CATEGORY, i.QUANTITY, i.LIST_PRICE, i.DISCOUNT_RATE, i.UNIT_PRICE, i.LINE_AMOUNT "
                f"FROM CORE.ORDER_ITEMS i JOIN CORE.PRODUCTS p ON p.PRODUCT_ID = i.PRODUCT_ID WHERE i.ORDER_ID = {int(oid)} ORDER BY i.LINE_NO")
    st.dataframe(lignes, use_container_width=True, hide_index=True)
    st.caption(f"Somme des lignes : {ui.fmt_eur(lignes['LINE_AMOUNT'].sum())} · total de la commande : {ui.fmt_eur(o['TOTAL_AMOUNT'])}")
    ev = df(f"SELECT EVENT_TS, EVENT_TYPE, PRODUCT_ID, DEVICE FROM CORE.CUSTOMER_EVENTS WHERE ORDER_ID = {int(oid)} OR SESSION_ID = 'S-{int(oid)}' ORDER BY EVENT_TS")
    if ev.empty:
        st.caption("Commande en magasin : pas de parcours web.")
    else:
        st.markdown("**Le parcours web avant l'achat**")
        st.dataframe(ev, use_container_width=True, hide_index=True)


# ================================================================== 3. DISTRIBUTIONS
def page_distributions():
    ui.header("Distributions", "Ce qui rend le jeu crédible : saisons, Black Friday, heures, pays, best-sellers. Calculé sur CORE.")
    r = dernier_run()
    if r is None:
        st.info("Générez d'abord un jeu de données (page Générer).")
        return
    rid = int(r["RUN_ID"])
    jours = cached("SELECT ORDER_TS::DATE AS JOUR, COUNT(*) AS COMMANDES, SUM(TOTAL_AMOUNT) AS CA FROM CORE.ORDERS GROUP BY 1 ORDER BY 1", rid)
    evts = cached(f"SELECT DAY AS JOUR, EVENT_LABEL FROM REF.CALENDAR WHERE EVENT_LABEL IN ('Black Friday') "
                  f"AND DAY BETWEEN DATEADD(day, -729, '{r['AS_OF']}'::DATE) AND '{r['AS_OF']}'::DATE", rid)
    med = jours["COMMANDES"].median()
    bf = jours.merge(evts, on="JOUR")
    k = st.columns(4)
    with k[0]: ui.kpi_card("Commandes", ui.fmt_int(jours["COMMANDES"].sum()), f"sur {len(jours)} jours")
    with k[1]: ui.kpi_card("Jour médian", ui.fmt_int(med), "commandes")
    if not bf.empty:
        top = bf.sort_values("JOUR").iloc[-1]
        with k[2]: ui.kpi_card("Black Friday", ui.fmt_int(top["COMMANDES"]), f"{top['JOUR']:%d/%m/%Y} · × {top['COMMANDES'] / med:.1f} le jour médian".replace(".", ","), "info")
    with k[3]: ui.kpi_card("Chiffre d'affaires", ui.fmt_eur(jours["CA"].sum()), "somme des commandes")

    ligne = alt.Chart(jours).mark_line(color=ui.CYAN, strokeWidth=1.4).encode(
        x=alt.X("JOUR:T", title=None, axis=AXE_DATE), y=alt.Y("COMMANDES:Q", title="Commandes par jour", axis=AXE_NOMBRE),
        tooltip=[alt.Tooltip("JOUR:T", format="%d/%m/%Y"), "COMMANDES:Q"])
    points = alt.Chart(bf).mark_point(color=ui.JAUNE, size=90, filled=True).encode(x="JOUR:T", y="COMMANDES:Q", tooltip=["EVENT_LABEL", "COMMANDES"])
    st.altair_chart(chart_theme((ligne + points).properties(height=280)), use_container_width=True)

    c1, c2 = st.columns(2)
    heures = cached("SELECT HOUR(ORDER_TS) AS HEURE, CHANNEL AS CANAL, COUNT(*) AS COMMANDES FROM CORE.ORDERS GROUP BY 1, 2", rid)
    c1.markdown("**Par heure et par canal**")
    c1.altair_chart(chart_theme(alt.Chart(heures).mark_bar().encode(
        x=alt.X("HEURE:O", title="Heure", axis=alt.Axis(labelAngle=0)), y=alt.Y("COMMANDES:Q", title=None, axis=AXE_NOMBRE),
        color=alt.Color("CANAL:N", scale=alt.Scale(range=[ui.AMBRE, ui.CYAN]))).properties(height=240)), use_container_width=True)
    pays = cached("SELECT c.COUNTRY_CODE AS PAYS, COUNT(*) AS COMMANDES, AVG(o.TOTAL_AMOUNT) AS PANIER_MOYEN "
                  "FROM CORE.ORDERS o JOIN CORE.CUSTOMERS c ON c.CUSTOMER_ID = o.CUSTOMER_ID GROUP BY 1 ORDER BY 2 DESC", rid)
    c2.markdown("**Par pays du client** (panier moyen en infobulle)")
    c2.altair_chart(chart_theme(alt.Chart(pays).mark_bar(color=ui.CYAN).encode(
        x=alt.X("COMMANDES:Q", title=None, axis=AXE_NOMBRE), y=alt.Y("PAYS:N", sort="-x", title=None),
        tooltip=["PAYS", "COMMANDES", alt.Tooltip("PANIER_MOYEN:Q", format=".2f")]).properties(height=240)), use_container_width=True)

    c3, c4 = st.columns(2)
    pareto = cached("""
        WITH r AS (SELECT PRODUCT_ID, SUM(LINE_AMOUNT) AS REV FROM CORE.ORDER_ITEMS GROUP BY 1),
             n AS (SELECT COUNT(*) AS N FROM CORE.PRODUCTS),
             c AS (SELECT ROW_NUMBER() OVER (ORDER BY REV DESC, PRODUCT_ID) AS RN,
                          SUM(REV) OVER (ORDER BY REV DESC, PRODUCT_ID ROWS UNBOUNDED PRECEDING) / SUM(REV) OVER () AS PART_CA FROM r)
        SELECT c.RN / n.N AS PART_PRODUITS, c.PART_CA FROM c CROSS JOIN n
        QUALIFY MOD(c.RN, GREATEST(1, FLOOR(n.N / 200))) = 0""", rid)
    c3.markdown("**Pareto des produits** : part du CA selon la part des produits")
    c3.altair_chart(chart_theme(alt.Chart(pareto).mark_area(color=ui.VERT, opacity=0.35, line={"color": ui.VERT}).encode(
        x=alt.X("PART_PRODUITS:Q", axis=alt.Axis(format="%"), title="Part des produits (les plus vendus d'abord)"),
        y=alt.Y("PART_CA:Q", axis=alt.Axis(format="%"), title="Part du CA")).properties(height=240)), use_container_width=True)
    cat = cached("SELECT p.CATEGORY AS CATEGORIE, SUM(i.LINE_AMOUNT) AS CA, SUM(i.LINE_MARGIN) / SUM(i.LINE_AMOUNT) AS TAUX_MARGE "
                 "FROM CORE.ORDER_ITEMS i JOIN CORE.PRODUCTS p ON p.PRODUCT_ID = i.PRODUCT_ID GROUP BY 1 ORDER BY 2 DESC", rid)
    c4.markdown("**Par catégorie** (taux de marge en infobulle)")
    c4.altair_chart(chart_theme(alt.Chart(cat).mark_bar(color=ui.CYAN_CLAIR).encode(
        x=alt.X("CA:Q", title="CA (€)", axis=AXE_NOMBRE), y=alt.Y("CATEGORIE:N", sort="-x", title=None),
        tooltip=["CATEGORIE", alt.Tooltip("CA:Q", format=",.0f"), alt.Tooltip("TAUX_MARGE:Q", format=".1%")]).properties(height=240)),
        use_container_width=True)


# ================================================================== 4. QUALITÉ
def page_qualite():
    ui.header("Qualité", "Les 12 contrôles : attendu, obtenu, statut. Un contrôle qui n'a pas pu tourner reste « non exécuté », jamais vert.")
    h = runs()
    h = h[h["STATUS"] == "SUCCES"]
    if h.empty:
        st.info("Aucun run réussi.")
        return
    rid = st.selectbox("Run", h["RUN_ID"].tolist(), format_func=lambda x: f"Run n° {x}")
    t = df(f"SELECT TEST_ID, FAMILLE, TEST_NAME, EXPECTED, OBSERVED, STATUS FROM QA.TEST_RESULTS WHERE RUN_ID = {int(rid)} "
           f"ORDER BY DECODE(STATUS, 'ECHEC', 0, 'NON_EXECUTE', 1, 2), TEST_ID")
    k = st.columns(3)
    with k[0]: ui.kpi_card("OK", str((t["STATUS"] == "OK").sum()), f"sur {len(t)} contrôles", "ok")
    with k[1]: ui.kpi_card("Échecs", str((t["STATUS"] == "ECHEC").sum()), "", "echec" if (t["STATUS"] == "ECHEC").any() else None)
    with k[2]: ui.kpi_card("Non exécutés", str((t["STATUS"] == "NON_EXECUTE").sum()), "voir la colonne « obtenu »", "neutre")
    t["STATUT"] = t["STATUS"].map({"OK": "✅ OK", "ECHEC": "❌ Échec", "NON_EXECUTE": "⏸ Non exécuté"})
    st.dataframe(t[["TEST_ID", "FAMILLE", "TEST_NAME", "EXPECTED", "OBSERVED", "STATUT"]],
                 use_container_width=True, hide_index=True, height=520)

    st.subheader("Les anomalies de RAW_SIM")
    a = df(f"SELECT ANOMALY_TYPE AS TYPE, TARGET AS TABLE_SOURCE, NB_ROWS AS INJECTEES, RULE AS REGLE "
           f"FROM RAW_SIM.ANOMALY_LOG WHERE RUN_ID = {int(rid)} ORDER BY TARGET, ANOMALY_TYPE")
    st.dataframe(a, use_container_width=True, hide_index=True)
    ui.note("Les contrôles T09 comparent, pour chaque type, le nombre d'anomalies <b>retrouvées</b> dans RAW_SIM "
            "au nombre <b>injecté</b> (journal). Les tables CORE, elles, n'en contiennent aucune (contrôles T02 à T06).")

    c1, c2 = st.columns(2)
    if c1.button("Lancer le scénario d'erreur (taille « XXL »)"):
        res = one("CALL OPS.TEST_ERROR_SCENARIO()")
        out = json.loads(res[0]) if res else {}
        st.warning(f"Réponse de la procédure : {out.get('status')} · {out.get('message')}")
    if c2.button("Relancer les contrôles de ce run"):
        session.sql(f"CALL OPS.RUN_TESTS({int(rid)})").collect()
        st.rerun()


# ================================================================== 5. MESURES
def page_mesures():
    ui.header("Mesures", "Durées réelles, étape par étape, lues dans le journal. Chaque étape garde son query_id.")
    h = runs()
    if h.empty:
        st.info("Aucun run.")
        return
    rid = st.selectbox("Run", h["RUN_ID"].tolist(), format_func=lambda x: f"Run n° {x}")
    r = h[h["RUN_ID"] == rid].iloc[0]
    ph = df(f"SELECT PHASE, DURATION_S, ROWS_PRODUCED FROM OPS.V_PHASES WHERE RUN_ID = {int(rid)}").set_index("PHASE")
    k = st.columns(5)
    libelles = {"GEN": "Tables propres", "RAW": "Copies sources", "ANOMALY": "Anomalies", "QA": "Contrôles"}
    for i, (code, lib) in enumerate(libelles.items()):
        with k[i]:
            ui.kpi_card(lib, ui.fmt_duree(ph.loc[code, "DURATION_S"]) if code in ph.index else "—", "")
    with k[4]: ui.kpi_card("Total du run", ui.fmt_duree(r["DURATION_S"]), f"warehouse {r['WAREHOUSE_NAME']}", "info")

    e = df(f"SELECT STEP_NO, PHASE, TARGET, DESCRIPTION, ROWS_PRODUCED, DURATION_S, QUERY_ID FROM OPS.V_STEPS "
           f"WHERE RUN_ID = {int(rid)} ORDER BY STEP_NO")
    e["ETAPE"] = e["STEP_NO"].astype(int).astype(str).str.zfill(2) + " · " + e["TARGET"]
    couleurs = alt.Scale(domain=["GEN", "RAW", "ANOMALY", "QA"], range=[ui.CYAN, ui.CYAN_CLAIR, ui.AMBRE, ui.VERT])
    st.altair_chart(chart_theme(alt.Chart(e).mark_bar().encode(
        x=alt.X("DURATION_S:Q", title="Durée (s)"), y=alt.Y("ETAPE:N", sort=None, title=None, axis=alt.Axis(labelLimit=320)),
        color=alt.Color("PHASE:N", scale=couleurs, title="Phase"),
        tooltip=["TARGET", "ROWS_PRODUCED", "DURATION_S", "QUERY_ID"]).properties(height=28 * max(len(e), 4))), use_container_width=True)
    st.dataframe(e, use_container_width=True, hide_index=True)

    st.subheader("Où passe le temps d'une étape ?")
    etapes = e.dropna(subset=["QUERY_ID"])
    if etapes.empty:
        return
    choix = st.selectbox("Étape", etapes["STEP_NO"].tolist(),
                         format_func=lambda n: f"{n} · {etapes.set_index('STEP_NO').loc[n, 'TARGET']}")
    qid = etapes.set_index("STEP_NO").loc[choix, "QUERY_ID"]
    st.code(qid, language=None)
    try:
        op = df(f"""SELECT OPERATOR_TYPE AS OPERATEUR,
                           ROUND(SUM(EXECUTION_TIME_BREAKDOWN:overall_percentage::FLOAT), 1) AS PCT_DU_TEMPS,
                           SUM(OPERATOR_STATISTICS:output_rows::NUMBER) AS LIGNES_PRODUITES
                    FROM TABLE(GET_QUERY_OPERATOR_STATS('{qid}')) GROUP BY 1 ORDER BY 2 DESC""")
        st.dataframe(op, use_container_width=True, hide_index=True)
    except Exception as ex:
        ui.note(f"Statistiques par opérateur indisponibles pour cette requête depuis l'app ({str(ex)[:160]}). "
                "Ouvrez le query_id dans Snowsight › Monitoring › Query History.")
    sql = one(f"SELECT SQL_TEXT FROM OPS.GEN_STEPS WHERE RUN_ID = {int(rid)} AND STEP_NO = {int(choix)}")
    with st.expander("Le SQL exécuté pour cette étape"):
        st.code(sql["SQL_TEXT"] if sql else "", language="sql")


# ================================================================== 6. EXPORT
def page_export():
    ui.header("Export", "Les 7 tables du jeu actif en Parquet, sur un stage interne chiffré. Les données ne quittent pas Snowflake.")
    r = dernier_run()
    if r is None:
        st.info("Générez d'abord un jeu de données.")
        return
    if st.button(f"Exporter le run n° {r['RUN_ID']} en Parquet", type="primary"):
        res = one("CALL OPS.EXPORT_RUN()")
        out = json.loads(res[0]) if res else {}
        if out.get("status") == "SUCCES":
            st.success(f"{out['tables']} tables exportées dans {out['chemin']}")
        else:
            st.error(out.get("message", "Export impossible."))
    fichiers = df("SELECT RELATIVE_PATH AS FICHIER, SIZE AS OCTETS, LAST_MODIFIED FROM DIRECTORY(@OPS.EXPORT_STAGE) ORDER BY RELATIVE_PATH")
    st.dataframe(fichiers, use_container_width=True, hide_index=True)
    ui.note("Télécharger un export complet : <code>snow stage copy @DH_M06_FACTORY.OPS.EXPORT_STAGE/run_N/ ./export/ --recursive</code> "
            "(Snowflake CLI).")

    st.subheader("Échantillon en CSV")
    table = st.selectbox("Table", TABLES_CORE, format_func=lambda t: LIBELLES[t])
    ech = df(f"SELECT * FROM CORE.{table} ORDER BY 1 LIMIT 1000")
    st.download_button(f"Télécharger 1 000 lignes de {LIBELLES[table]}", ech.to_csv(index=False).encode("utf-8"),
                       file_name=f"shopnord_{table.lower()}_run{r['RUN_ID']}.csv", mime="text/csv")


{"Générer": page_generer, "Explorer": page_explorer, "Distributions": page_distributions,
 "Qualité": page_qualite, "Mesures": page_mesures, "Export": page_export}[page]()
