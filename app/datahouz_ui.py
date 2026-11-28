"""
Kit UI DataHouz pour Streamlit (Streamlit in Snowflake ou local).

Version de référence. Chaque app en garde une copie à côté de son fichier principal
(Streamlit in Snowflake ne lit que les fichiers de son stage) : après une modification
ici, recopier ce fichier dans les apps qui l'utilisent.

Charte : bleu nuit #06121E, bleu profond #0A1B36, cyan Snowflake #29B5E8, blanc,
vert = résultat positif, rouge = incident, jaune en accent ponctuel.
Polices : Outfit (texte), JetBrains Mono (code et identifiants).
"""
from __future__ import annotations

import streamlit as st

NUIT = "#06121E"
PROFOND = "#0A1B36"
CARTE = "#0E2342"
BORD = "#1C3A63"
CYAN = "#29B5E8"
CYAN_CLAIR = "#6FD3FF"
BLANC = "#F4FAFF"
GRIS = "#8FA6C1"
VERT = "#3DDC97"
ROUGE = "#FF5C70"
AMBRE = "#FFB547"
JAUNE = "#FFDE00"

PALETTE_SERIES = [CYAN, VERT, AMBRE, "#A78BFA", "#F472B6", CYAN_CLAIR, "#FB923C", "#94A3B8"]

TONS = {"ok": VERT, "echec": ROUGE, "attention": AMBRE, "info": CYAN, "neutre": GRIS}


def inject_css() -> None:
    """Le thème DataHouz : à appeler une fois, juste après st.set_page_config."""
    st.markdown(
        f"""
<style>
@import url('https://fonts.googleapis.com/css2?family=Outfit:wght@400;600;700&family=JetBrains+Mono:wght@400;600&display=swap');
html, body, [class*="css"], .stMarkdown, .stText, button, input, select, textarea {{ font-family: 'Outfit', sans-serif; }}
.stApp {{ background: radial-gradient(1200px 600px at 80% -10%, #0F2A52 0%, {NUIT} 55%); color: {BLANC}; }}
section[data-testid="stSidebar"] {{ background: {PROFOND}; border-right: 1px solid {BORD}; }}
section[data-testid="stSidebar"] * {{ color: {BLANC}; }}
section[data-testid="stSidebar"] .stCaption, section[data-testid="stSidebar"] small {{ color: {GRIS} !important; }}
header[data-testid="stHeader"] {{ background: transparent; }}
.stApp label, .stApp .stMarkdown p {{ color: {BLANC}; }}
code, .dh-mono {{ font-family: 'JetBrains Mono', monospace; }}
h1, h2, h3 {{ font-family: 'Outfit', sans-serif; font-weight: 700; letter-spacing: -0.01em; }}
.dh-head {{ margin: 4px 0 18px 0; }}
.dh-head .t {{ font-size: 28px; font-weight: 700; color: {BLANC}; }}
.dh-head .s {{ font-size: 14px; color: {GRIS}; margin-top: 2px; }}
.dh-kpi {{ background: linear-gradient(180deg, {CARTE} 0%, {PROFOND} 100%); border: 1px solid {BORD};
           border-radius: 14px; padding: 14px 16px; height: 100%; }}
.dh-kpi .l {{ font-size: 12px; text-transform: uppercase; letter-spacing: .08em; color: {GRIS}; }}
.dh-kpi .v {{ font-size: 26px; font-weight: 700; margin-top: 4px; color: {BLANC}; white-space: nowrap; overflow: hidden; text-overflow: ellipsis; }}
.dh-kpi .d {{ font-size: 12px; margin-top: 2px; color: {GRIS}; }}
.dh-badge {{ display: inline-block; padding: 2px 10px; border-radius: 999px; font-size: 12px; font-weight: 600;
             border: 1px solid currentColor; }}
.dh-step {{ display: flex; align-items: center; gap: 12px; padding: 8px 12px; border-radius: 10px;
            border: 1px solid {BORD}; background: {PROFOND}; margin-bottom: 6px; }}
.dh-step .n {{ font-family: 'JetBrains Mono', monospace; color: {GRIS}; width: 28px; }}
.dh-step .c {{ flex: 1; }}
.dh-step .r {{ font-family: 'JetBrains Mono', monospace; color: {BLANC}; }}
.dh-note {{ font-size: 13px; color: {GRIS}; border-left: 3px solid {CYAN}; padding: 4px 10px; margin: 8px 0; }}
</style>
""",
        unsafe_allow_html=True,
    )


def header(titre: str, sous_titre: str = "") -> None:
    st.markdown(f'<div class="dh-head"><div class="t">{titre}</div><div class="s">{sous_titre}</div></div>',
                unsafe_allow_html=True)


def kpi_card(label: str, valeur: str, detail: str = "", ton: str | None = None) -> None:
    couleur = TONS.get(ton or "", BLANC)
    st.markdown(
        f'<div class="dh-kpi"><div class="l">{label}</div>'
        f'<div class="v" style="color:{couleur}">{valeur}</div><div class="d">{detail}</div></div>',
        unsafe_allow_html=True,
    )


def badge(texte: str, ton: str = "info") -> str:
    """Renvoie le HTML d'une pastille (à insérer dans un st.markdown)."""
    return f'<span class="dh-badge" style="color:{TONS.get(ton, CYAN)}">{texte}</span>'


def status_badge(statut: str) -> str:
    s = (statut or "").upper()
    ton = {"OK": "ok", "SUCCES": "ok", "ECHEC": "echec", "EN_COURS": "info",
           "NON_EXECUTE": "neutre", "EN ATTENTE": "neutre"}.get(s, "neutre")
    libelle = {"OK": "OK", "SUCCES": "Succès", "ECHEC": "Échec", "EN_COURS": "En cours",
               "NON_EXECUTE": "Non exécuté", "EN ATTENTE": "En attente"}.get(s, statut)
    return badge(libelle, ton)


def step_row(numero: int | str, libelle: str, droite: str, statut: str) -> None:
    st.markdown(
        f'<div class="dh-step"><div class="n">{numero}</div><div class="c">{libelle}</div>'
        f'<div class="r">{droite}</div>{status_badge(statut)}</div>',
        unsafe_allow_html=True,
    )


def note(texte: str) -> None:
    st.markdown(f'<div class="dh-note">{texte}</div>', unsafe_allow_html=True)


def freshness_badge(age_s: float, cible_s: float) -> str:
    """Badge de fraîcheur (repris de la Mission 05) : vert si l'âge respecte la cible."""
    ton = "ok" if age_s <= cible_s else "attention"
    return badge(f"données de {fmt_duree(age_s)} · cible {fmt_duree(cible_s)}", ton)


# ---------------------------------------------------------------- formats français
def fmt_int(n) -> str:
    if n is None:
        return "—"
    return f"{int(n):,}".replace(",", " ")


def fmt_eur(x) -> str:
    if x is None:
        return "—"
    return f"{x:,.2f} €".replace(",", " ").replace(".", ",")


def fmt_pct(x, decimales: int = 1) -> str:
    if x is None:
        return "—"
    return f"{100 * x:.{decimales}f} %".replace(".", ",")


def fmt_duree(s) -> str:
    if s is None:
        return "—"
    s = float(s)
    if s < 60:
        return f"{s:.1f} s".replace(".", ",")
    m, r = divmod(int(round(s)), 60)
    return f"{m} min {r:02d} s"
