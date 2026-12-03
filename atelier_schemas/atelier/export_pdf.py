"""Export du cours « Analyser avant de réparer » en PDF (format A4).

    python -m atelier.export_pdf [fichier.pdf]

Le texte vient de ``cours.py`` (le même que dans l'appli) ; les schémas sont
dessinés par la même vue que l'appli. Un quiz et son corrigé terminent le
document pour réviser sur papier.
"""

from __future__ import annotations

import os
import random
import sys

from PySide6.QtCore import QMarginsF, QRectF, QSizeF, QUrl
from PySide6.QtGui import QColor, QImage, QPageLayout, QPageSize, QPainter, \
    QPdfWriter, QTextDocument
from PySide6.QtWidgets import QApplication

from . import cours
from .quiz import CHOIX, CLIC
from .schemas import SCHEMAS
from .vue_schema import VueSchema

STYLE_PDF = """
body { font-family: sans-serif; font-size: 10.5pt; color: #1f2328; }
h1 { font-size: 22pt; color: #1a3d7c; margin-bottom: 2px; }
h2 { font-size: 15pt; color: #1a3d7c; page-break-before: always; }
h3 { font-size: 12pt; color: #1a3d7c; }
.sous { color: #5f6670; }
.legende { color: #5f6670; font-size: 9pt; }
.note { color: #5f6670; font-size: 9pt; }
td { vertical-align: top; }
"""


def image_schema(id_schema, surlignage=(), echelle=3.0) -> QImage:
    """Dessine un schéma (avec nets colorés) dans une image."""
    vue = VueSchema()
    schema = SCHEMAS[id_schema]
    vue.charger(schema)
    vue.actif = False
    for genre, ident, couleur in surlignage:
        vue.marquer(genre, ident, couleur)
    image = QImage(int(schema.largeur * echelle), int(schema.hauteur * echelle),
                   QImage.Format_ARGB32)
    image.fill(QColor("white"))
    p = QPainter(image)
    p.setRenderHint(QPainter.Antialiasing)
    vue.scene().render(p, QRectF(image.rect()),
                       QRectF(0, 0, schema.largeur, schema.hauteur))
    p.end()
    vue.deleteLater()
    return image


def _quiz_html(rng) -> tuple[str, str]:
    """(questions, corrigé) en HTML, à partir des questions du cours."""
    questions = cours.questions_cours(rng)
    enonces, corrige = [], []
    n = 0
    for q in questions:
        n += 1
        if q.type == CHOIX:
            lettres = "ABCD"
            choix = "".join(f"<br>&nbsp;&nbsp;☐ {lettres[i]}. {c.texte}"
                            for i, c in enumerate(q.choix))
            enonces.append(f"<p><b>{n}.</b> {q.enonce}{choix}</p>")
            corrige.append(f"<p><b>{n}. {lettres[q.bonne]}</b> — "
                           f"{q.choix[q.bonne].texte}.<br>"
                           f"<span class='note'>{q.explication}</span></p>")
        elif q.type == CLIC:
            genre, ids = q.cible
            quoi = "le composant" if genre == "composant" else "le net"
            enonce = (q.enonce.replace("Clique sur", "Nomme")
                      .replace("clique sur", "nomme"))
            enonces.append(f"<p><b>{n}.</b> <i>Schéma du chapitre 4.</i> "
                           f"{enonce} <span class='note'>(écris {quoi})"
                           f"</span><br>&nbsp;&nbsp;……………………………</p>")
            corrige.append(f"<p><b>{n}. {' / '.join(sorted(ids))}</b><br>"
                           f"<span class='note'>{q.explication}</span></p>")
    return "".join(enonces), "".join(corrige)


def construire_document(rng=None) -> QTextDocument:
    rng = rng or random.Random(2026)
    doc = QTextDocument()
    doc.setDefaultStyleSheet(STYLE_PDF)
    parties = [
        f"<h1>{cours.TITRE}</h1>"
        "<p class='sous'>Atelier schémas · Cours de méthode pour le "
        "dépannage de cartes mères Mac</p>"
        f"<p>{cours.RESUME}</p>"
        "<p class='note'>Les schémas de ce document sont pédagogiques et "
        "inventés : ils reprennent les conventions de nommage Apple "
        "(PPBUS_G3H, rails _S5/_S0, signaux actifs bas en _L) sans copier "
        "de schéma réel.</p>"
        "<h3>Sommaire</h3><ol>"
        + "".join(f"<li>{c.titre.split('. ', 1)[-1]}</li>"
                  for c in cours.CHAPITRES) + "</ol>"
    ]
    for i, ch in enumerate(cours.CHAPITRES):
        bloc = f"<h2>{ch.titre}</h2>{ch.html}"
        if ch.schema:
            nom = f"schema{i}.png"
            image = image_schema(ch.schema, ch.surlignage)
            doc.addResource(QTextDocument.ImageResource, QUrl(nom), image)
            bloc += (f"<p align='center'><img src='{nom}' width='480'></p>"
                     f"<p class='legende' align='center'>{ch.legende}</p>")
        parties.append(bloc)

    enonces, corrige = _quiz_html(rng)
    parties.append("<h2>Teste-toi</h2>"
                   "<p class='sous'>Coche une réponse par question. Les "
                   "questions de repérage se font sur le schéma du "
                   "chapitre 4.</p>" + enonces)
    parties.append("<h2>Corrigé</h2>" + corrige)
    doc.setHtml("".join(parties))
    return doc


def exporter(chemin: str, rng=None) -> str:
    doc = construire_document(rng)
    pdf = QPdfWriter(chemin)
    pdf.setTitle(cours.TITRE)
    pdf.setCreator("Atelier schémas")
    pdf.setResolution(300)
    pdf.setPageLayout(QPageLayout(QPageSize(QPageSize.A4),
                                  QPageLayout.Portrait,
                                  QMarginsF(18, 16, 18, 16),
                                  QPageLayout.Millimeter))
    # Largeur utile en points typographiques : le texte garde sa taille.
    zone = pdf.pageLayout().paintRect(QPageLayout.Point)
    doc.setPageSize(QSizeF(zone.width(), zone.height()))
    doc.print_(pdf)
    return chemin


def main(argv=None):
    argv = sys.argv[1:] if argv is None else argv
    os.environ.setdefault("QT_QPA_PLATFORM", "offscreen")
    app = QApplication.instance() or QApplication([])
    chemin = argv[0] if argv else "analyser-avant-de-reparer.pdf"
    exporter(chemin)
    print(f"PDF écrit : {chemin}")
    del app


if __name__ == "__main__":
    main()
