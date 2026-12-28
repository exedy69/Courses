#!/usr/bin/env python3
"""Compile RobotOr.mq5 en C++ (faux MetaTrader) et compare ses trades au simulateur Python.

Usage : python3 tests/tester.py D1.csv H4.csv
"""
import re
import subprocess
import sys
import tempfile
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

ICI = Path(__file__).resolve().parent
sys.path.insert(0, str(ICI.parent))
import pandas as pd
from simulateur import Reglages, charger, seances, simuler

d1, h4 = charger(sys.argv[1]).loc["2000":], charger(sys.argv[2])
sans_frais = Reglages(cout=0, swap_achat=0, swap_vente=0)
with tempfile.TemporaryDirectory() as tmp:
    tmp = Path(tmp)
    code = (ICI.parent / "RobotOr.mq5").read_text()
    code = re.sub(r"^#(property|include).*$", "", code, flags=re.M)
    code = re.sub(r"^input group.*$", "", code, flags=re.M)
    code = re.sub(r"^input ", "", code, flags=re.M)
    code = re.sub(r"const MqlRates &(\w+)\[\]", r"const std::vector<MqlRates> &\1", code)
    code = re.sub(r"\b(MqlRates|datetime) (\w+)\[\];", r"std::vector<\1> \2;", code)
    (tmp / "RobotOr.gen.h").write_text(code)
    subprocess.run(["g++", "-std=c++17", "-O2", "-Wall", "-Wextra", f"-I{tmp}", f"-I{ICI}",
                    str(ICI / "banc.cpp"), "-o", str(tmp / "banc")], check=True)
    d1.to_csv(tmp / "d1.csv", index=False)
    h4.to_csv(tmp / "h4.csv", index=False)
    # Journées reconstruites depuis le 4 h pour le moteur 2.
    g = h4.groupby(seances(h4))
    pd.DataFrame({"t": g.t.first(), "o": g.o.first(), "h": g.h.max(), "l": g.l.min(), "c": g.c.last(),
                  "v": g.v.sum()}).to_csv(tmp / "j4.csv", index=False)

    def essai(moteur, *plus):
        jours = "d1.csv" if moteur == "jour" else "j4.csv"
        p = subprocess.run([str(tmp / "banc"), str(tmp / jours), str(tmp / "h4.csv"), moteur, *plus],
                           capture_output=True, text=True)
        if p.returncode:
            sys.exit(f"{moteur} : échec\n{p.stderr[-2000:]}")
        lignes = [li.split() for li in p.stdout.splitlines()]
        return [li[1:] for li in lignes if li[0] == "T"], float(lignes[-1][1])

    cas = [("jour",), ("jour", "redemarre"), ("profil",), ("profil", "redemarre")]
    with ThreadPoolExecutor(4) as ex:
        sorties = list(ex.map(lambda a: essai(*a), cas))
ok = True
for c, (trades, fin) in zip(cas, sorties):
    x, moteur = (d1, "journalier") if c[0] == "jour" else (h4, "profil")
    debut = x.index[620 if moteur == "journalier" else 1500]
    e, t = simuler(x, sans_frais, moteur=moteur)
    base = int(trades[0][0]) if moteur == "profil" else 0
    nom = {"J20": 0, "J55": 1, "J100": 2, "VP": 3}
    ref = {(nom[r.module], r.sens, int(r.entree_le.timestamp())): (r.entree, r.sortie, int(r.sortie_le.timestamp()))
           for r in t.itertuples() if r.entree_le > debut}
    ea = {(int(m), int(s), int(a)): (float(p), float(q), int(b) // 60 * 60)
          for m, s, a, b, p, q, _ in trades if pd.Timestamp(int(a), unit="s") > debut}
    pareils = sum(1 for k, v in ref.items() if k in ea and all(abs(a - b) < 0.01 for a, b in zip(v[:2], ea[k][:2])) and v[2] == ea[k][2])
    print(f"{' '.join(c):18s} trades Python {len(ref):4d} | robot {len(ea):4d} | identiques {pareils:4d}")
    ok &= pareils == len(ref) == len(ea) and len(ref) > 100
    for k in list(set(ref) ^ set(ea))[:4]:
        print("   écart", pd.Timestamp(k[2], unit="s"), k, ref.get(k), ea.get(k))
    for k in [k for k in ref if k in ea and (abs(ref[k][1] - ea[k][1]) >= 0.01 or ref[k][2] != ea[k][2])][:4]:
        print("   écart", pd.Timestamp(k[2], unit="s"), k, ref[k], ea[k])
print("TOUT EST IDENTIQUE" if ok else "ÉCARTS TROUVÉS")
sys.exit(not ok)
