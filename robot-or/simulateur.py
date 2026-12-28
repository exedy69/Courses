#!/usr/bin/env python3
"""Simulateur de référence du robot Or (XAUUSD).

Deux moteurs :
- journalier : bougies 1 jour, trois modules (cassures 20, 55 et 100 jours) ;
- profil     : bougies 4 h, un module (sortie de la zone de valeur du volume profile).

Hypothèses prudentes :
- décision à la clôture, exécution à l'ouverture suivante ;
- stop touché dans la bougie = exécuté au stop, ou à l'ouverture si le prix a sauté dessus ;
- spread + glissement payés à chaque côté, portage de nuit (swap) payé chaque jour.

Usage : python3 simulateur.py donnees.csv [--moteur profil] [--debut 2001-01-01] [--fin 2026-12-31]
Le CSV a les colonnes t,o,h,l,c,v (t = secondes UTC de l'ouverture de la bougie).
"""
import argparse
from dataclasses import dataclass, field

import numpy as np
import pandas as pd


@dataclass
class Reglages:
    periodes: tuple = (20, 55, 100)
    ema_rapide: int = 50
    ema_lente: int = 200
    atr_periode: int = 20
    atr_mult: float = 2.0
    profil_jours: int = 10
    profil_atr_mult: float = 3.0
    risque: float = 0.01          # part du capital risquée par module
    levier_module: float = 1.0    # exposition maximale par module (x capital)
    achats: bool = True
    ventes: bool = True
    cout: float = 0.00015         # par côté, en fraction du prix
    swap_achat: float = 0.05      # coût annuel
    swap_vente: float = 0.01
    capital: float = 10_000.0


@dataclass
class Position:
    sens: int = 0
    q: float = 0.0
    entree: float = 0.0
    stop: float = 0.0
    extreme: float = 0.0
    risque: float = 0.0
    date: object = None
    swap: float = 0.0


def _tendance(x, r):
    return np.where(x.c.ewm(span=r.ema_rapide, adjust=False).mean()
                    > x.c.ewm(span=r.ema_lente, adjust=False).mean(), 1, -1)


def _atr(x, r):
    pc = x.c.shift()
    tr = pd.concat([x.h - x.l, (x.h - pc).abs(), (x.l - pc).abs()], axis=1).max(axis=1)
    return tr.ewm(alpha=1 / r.atr_periode, adjust=False).mean()


def signaux_journalier(x, r):
    """Moteur 1 (bougies 1 jour) : clôture au-delà du plus haut / plus bas des n jours précédents."""
    return {f"J{n}": np.where(x.c > x.h.rolling(n).max().shift(), 1,
                              np.where(x.c < x.l.rolling(n).min().shift(), -1, 0)) for n in r.periodes}


def profil(h, l, v, cases=60, part=0.70):
    """Volume profile : (POC, haut de zone de valeur, bas de zone de valeur)."""
    bas, haut = l.min(), h.max()
    if haut <= bas:
        return bas, bas, bas
    w, p = (haut - bas) / cases, np.zeros(cases)
    for hi, lo, vol in zip(h, l, v):
        a, b = min(int((lo - bas) / w), cases - 1), min(int((hi - bas) / w), cases - 1)
        p[a:b + 1] += vol / (b - a + 1)
    a = b = int(p.argmax())
    poc, somme, cible = bas + (a + 0.5) * w, p[a], p.sum() * part
    while somme < cible:
        dessus = p[b + 1] if b < cases - 1 else -1.0
        dessous = p[a - 1] if a > 0 else -1.0
        if dessus >= dessous:
            b, somme = b + 1, somme + dessus
        else:
            a, somme = a - 1, somme + dessous
    return poc, bas + (b + 1) * w, bas + a * w


def seances(x):
    """Journée de trading : elle commence à 17 h, heure de New York."""
    ny = x.index.tz_localize("UTC").tz_convert("America/New_York")
    return (ny + pd.Timedelta(hours=7)).tz_localize(None).normalize()


def zones_de_valeur(x, jours):
    """Zone de valeur des `jours` séances terminées avant la séance de chaque bougie."""
    s = seances(x)
    debuts = np.flatnonzero(np.r_[True, s[1:] != s[:-1]])
    h, l, v = (x[k].to_numpy(float) for k in "hlv")
    z = np.full((len(x), 3), np.nan)
    for k in range(jours, len(debuts)):
        i, j = debuts[k - jours], debuts[k]
        z[j:debuts[k + 1] if k + 1 < len(debuts) else len(x)] = profil(h[i:j], l[i:j], v[i:j])
    return pd.DataFrame(z, x.index, ["poc", "vah", "val"])


def signaux_profil(x, r):
    """Moteur 2 (bougies 4 h) : la clôture sort de la zone de valeur des derniers jours."""
    z, pc = zones_de_valeur(x, r.profil_jours), x.c.shift()
    return {"VP": np.where((x.c > z.vah) & (pc <= z.vah), 1, np.where((x.c < z.val) & (pc >= z.val), -1, 0))}


def simuler(x, r=None, debut=None, fin=None, moteur="journalier"):
    """Renvoie (capital à chaque bougie, trades). Les indicateurs chauffent avant `debut`."""
    r = r or Reglages()
    sig = (signaux_journalier if moteur == "journalier" else signaux_profil)(x, r)
    mult = r.atr_mult if moteur == "journalier" else r.profil_atr_mult
    noms = list(sig)
    ind = pd.DataFrame({"atr": _atr(x, r), "tend": _tendance(x, r), **sig}, index=x.index)
    ind, x = ind.loc[debut:fin], x.loc[debut:fin]
    o, h, l, c, t = (x[k].to_numpy(float) for k in "ohlct")
    atr, tend = ind.atr.to_numpy(), ind.tend.to_numpy()
    signal = [ind[n].to_numpy() for n in noms]
    pos = [Position() for _ in noms]
    solde, courbe, trades = r.capital, np.full(len(c), r.capital), []

    def fermer(m, i, prix, motif):
        nonlocal solde
        p = pos[m]
        solde += p.sens * p.q * (prix - p.entree) - p.q * prix * r.cout
        net = p.sens * p.q * (prix - p.entree) - p.q * (prix + p.entree) * r.cout - p.swap
        trades.append((noms[m], p.sens, p.date, x.index[i], p.entree, prix, p.q, net,
                       net / p.risque, motif))
        pos[m] = Position()

    for i in range(1, len(c)):
        an = (t[i] - t[i - 1]) / 31_536_000
        sorti = [False] * len(pos)
        sens_veille = {p.sens for p in pos}
        # 1. Portage, puis sorties décidées à la clôture précédente et stops sautés à l'ouverture.
        for m, p in enumerate(pos):
            if p.sens:
                f = p.q * c[i - 1] * an * (r.swap_achat if p.sens > 0 else r.swap_vente)
                solde -= f
                p.swap += f
                if p.sens != tend[i - 1]:
                    fermer(m, i, o[i], "tendance")
                elif p.sens * (o[i] - p.stop) <= 0:
                    fermer(m, i, o[i], "stop")
                    sorti[m] = True
        # 2. Entrées à l'ouverture, dimensionnées sur le capital de la clôture précédente.
        #    Jamais dans le sens inverse d'un module qui était encore ouvert à la décision.
        for m, p in enumerate(pos):
            if p.sens or sorti[m] or courbe[i - 1] <= 0 or -tend[i - 1] in sens_veille:
                continue
            achat = r.achats and tend[i - 1] > 0 and signal[m][i - 1] > 0
            vente = r.ventes and tend[i - 1] < 0 and signal[m][i - 1] < 0
            if achat or vente:
                s, d = (1 if achat else -1), mult * atr[i - 1]
                cap = courbe[i - 1]
                q = min(cap * r.risque / d, cap * r.levier_module / o[i])
                solde -= q * o[i] * r.cout
                pos[m] = Position(s, q, o[i], o[i] - s * d, o[i], q * d, x.index[i])
        # 3. Stops touchés dans la bougie, puis remontée du stop à la clôture.
        for m, p in enumerate(pos):
            if not p.sens:
                continue
            if (l[i] <= p.stop) if p.sens > 0 else (h[i] >= p.stop):
                fermer(m, i, p.stop, "stop")
                continue
            if p.sens > 0:
                p.extreme = max(p.extreme, h[i])
                p.stop = max(p.stop, p.extreme - mult * atr[i])
            else:
                p.extreme = min(p.extreme, l[i])
                p.stop = min(p.stop, p.extreme + mult * atr[i])
        courbe[i] = solde + sum(p.sens * p.q * (c[i] - p.entree) for p in pos if p.sens)
    cols = ["module", "sens", "entree_le", "sortie_le", "entree", "sortie", "onces", "net", "R", "motif"]
    return pd.Series(courbe, x.index), pd.DataFrame(trades, columns=cols)


def bilan(e, t):
    ans = (e.index[-1] - e.index[0]).days / 365.25
    d = e.pct_change().dropna()
    g, p = t.net[t.net > 0].sum(), -t.net[t.net <= 0].sum()
    return {
        "gain_%": 100 * (e.iloc[-1] / e.iloc[0] - 1),
        "gain_annuel_%": 100 * ((e.iloc[-1] / e.iloc[0]) ** (1 / ans) - 1),
        "baisse_max_%": 100 * (e / e.cummax() - 1).min(),
        "sharpe": d.mean() / d.std() * np.sqrt(len(d) / ans) if d.std() else 0.0,
        "facteur_profit": g / p if p else float("inf"),
        "trades": len(t), "trades_par_an": len(t) / ans,
        "reussite_%": 100 * (t.net > 0).mean() if len(t) else 0.0,
    }


def charger(chemin):
    x = pd.read_csv(chemin)
    x.index = pd.to_datetime(x.t, unit="s")
    return x


if __name__ == "__main__":
    a = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    a.add_argument("csv")
    a.add_argument("--moteur", choices=("journalier", "profil"), default="journalier")
    a.add_argument("--debut")
    a.add_argument("--fin")
    a.add_argument("--risque", type=float, default=1.0, help="risque par module, en %% du capital")
    a.add_argument("--sans-ventes", action="store_true")
    v = a.parse_args()
    e, t = simuler(charger(v.csv), Reglages(risque=v.risque / 100, ventes=not v.sans_ventes), v.debut, v.fin, v.moteur)
    for k, val in bilan(e, t).items():
        print(f"{k:18s} {val:10.2f}")
