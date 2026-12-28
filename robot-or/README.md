# Robot Or (XAUUSD)

Robot de suivi de tendance sur l'or. Projet indépendant de l'appli Frigo Malin.

> **À lire avant tout.** Les chiffres ci-dessous viennent de simulations sur le passé. Ils ne garantissent rien.
> Commencer en compte démo, et ne jamais engager d'argent dont on a besoin.

## Fichiers

| Fichier | Rôle |
|---|---|
| `RobotOr.mq5` | Robot MetaTrader 5 : passe les ordres tout seul, avec les deux moteurs |
| `robot_or_1D.pine` | Moteur 1 pour TradingView, graphique 1 jour |
| `robot_or_volume_profile_4h.pine` | Moteur 2 pour TradingView, graphique 4 heures |
| `simulateur.py` | Simulateur de référence (Python, pandas) |
| `tests/` | Compare les trades du robot MT5 à ceux du simulateur |

## Stratégie

| | Moteur 1 : journalier | Moteur 2 : volume profile 4 h |
|---|---|---|
| Entrée | Clôture au-delà du plus haut / plus bas des 20, 55 ou 100 jours précédents (3 modules) | Clôture qui sort de la zone de valeur (70 % du volume) des 10 dernières séances |
| Filtre | EMA 50 au-dessus de l'EMA 200 : achats seulement. En dessous : ventes seulement | Identique, en 4 h |
| Stop | Suiveur, 2 × ATR(20) | Suiveur, 3 × ATR(20) |
| Risque | 1 % du capital par module | 1 % du capital |

Il n'y a pas d'objectif de gain : le stop suiveur laisse courir les tendances. Quand les quatre modules sont ouverts,
le risque total atteint environ 4 % du capital.

## Résultats simulés

Données OANDA, risque de 1 % par module. Frais comptés : 0,015 % par côté, portage de 5 % par an à l'achat et 1 % à la vente.

**Moteur 1, journalier**

| Période | Gain par an | Baisse max | Facteur de profit | Sharpe |
|---|---|---|---|---|
| 2001-2014 (conception) | 3,9 % | -9,3 % | 1,94 | 0,56 |
| 2015-2020 (validation) | 3,2 % | -14,0 % | 1,83 | 0,55 |
| 2021-2026 (jamais regardée avant de figer les règles) | 6,0 % | -12,5 % | 2,50 | 0,79 |
| Or simplement détenu, 2001-2026 | 10,6 % | -44,7 % | | 0,66 |

**Les deux moteurs, avril 2020 à décembre 2026** (rendements journaliers additionnés)

| | Gain par an | Baisse max | Sharpe |
|---|---|---|---|
| Moteur 1 | 7,0 % | -14,2 % | 0,93 |
| Moteur 2 | 5,9 % | -6,0 % | 1,03 |
| Les deux | 13,1 % | -15,6 % | 1,12 |
| Or simplement détenu | 12,9 % | -34,7 % | 0,75 |

Années pour les deux moteurs : 2021 -2,2 %, 2022 -1,0 %, 2023 -2,0 %, 2024 +19,8 %, 2025 +41,6 %, 2026 +22,1 %.

### Limites

- Le **moteur 2 n'a pas de période de contrôle vierge** : il a été choisi en voyant toutes ses données (2020-2026),
  dans un marché très porteur. Selon les réglages voisins, son Sharpe va de 0,4 à 1,1. S'attendre à moins bien.
- Trois années de suite légèrement perdantes (2021-2023) : c'est le comportement normal d'un suiveur de tendance.
- Environ la moitié des trades perdent. Les gains viennent de quelques grandes tendances, surtout à l'achat.
- Baisse maximale plausible sur 5 ans (Monte-Carlo, deux moteurs) : 13 % en cas médian, 21 % dans les 5 % pires cas.
  À 2 % de risque par module : 24 % et 38 %.

## Ce qui a été essayé

| Idée | Verdict |
|---|---|
| Cassures journalières | **Retenu** : positif sur presque tous les réglages et toutes les périodes |
| Cassure de la zone de valeur (volume profile), 4 h | **Retenu** : positif dans chaque sous-période depuis 2020 |
| Même cassure en 1 h (16 mois de données) | Positif, mais nettement plus faible sur la seconde moitié |
| Retour au VWAP depuis ses bandes (1 h, 4 h) | Rejeté : perd après frais |
| Croisement et repli sur le VWAP, 1 h | Rejeté : gagnant sur la première partie, perdant sur la seconde |
| Rebond sur le POC, 1 h (profil 1 jour) | Rejeté : perdant sur la seconde partie |
| RSI, MACD, Bollinger, croisements d'EMA | Rejetés : trop faibles ou instables |
| Filtres ADX et RSI ajoutés au moteur 1 | Rejetés : n'améliorent rien |

Le volume n'apporte qu'un petit plus : un profil calculé sans volume donne presque le même résultat. Sur l'or au
comptant, c'est un nombre de variations de prix, pas un vrai volume échangé.
Les bougies 5 et 15 minutes n'ont pas été testées (quota de données TradingView atteint).

## Installer sur MetaTrader 5

1. Ouvrir un compte **démo de type « hedging »** chez un courtier qui propose l'or.
2. Dans MetaTrader : *Fichier > Ouvrir le dossier de données*, puis copier `RobotOr.mq5` dans `MQL5/Experts`.
3. Ouvrir le fichier dans MetaEditor et compiler (F7). Il ne doit y avoir aucune erreur.
4. Tester d'abord dans le *Testeur de stratégie* (symbole or, modèle « OHLC 1 minute »).
5. Glisser le robot sur **un seul** graphique de l'or, n'importe quelle période, et activer *Algo Trading*.

MetaTrader doit rester allumé (PC ou VPS). Le stop de chaque position est enregistré chez le courtier : il protège même
si le PC s'éteint, mais il ne remonte plus.

### Capital minimal

Le robot refuse un trade si le plus petit lot dépasse le risque choisi. Avec 0,01 lot = 1 once et 1 % de risque, il faut
au niveau de volatilité actuel environ **19 000 $** pour le moteur 1 et **8 500 $** pour le moteur 2 (plus du double
aux pics de 2026). En dessous : chercher un courtier avec des lots plus petits, plutôt que d'augmenter le risque.

### Sécurités

- Refuse un **compte réel** tant que `InpAutoriserReel` reste à `false`.
- Ferme tout et s'arrête à 25 % de baisse depuis le sommet du compte (`InpBaisseMaxPct`). Ce calcul porte sur **tout le
  compte** : réserver un compte au robot. Pour repartir, supprimer la variable globale `RobotOr_..._arret` (touche F3).
- Attend un spread normal avant d'entrer, et abandonne l'entrée après 3 heures.

## Installer sur TradingView

Ouvrir XAUUSD, coller le script dans l'éditeur Pine, puis *Ajouter au graphique* (1 jour ou 4 heures selon le fichier).
TradingView sert ici à voir et à tester la stratégie ; il ne déduit pas le portage de nuit.

## État des vérifications

- Robot MT5 : compilé en C++ avec un faux MetaTrader, il donne **exactement les mêmes trades** que le simulateur (545 sur
  545), y compris avec un redémarrage à chaque bougie. Il n'a **pas encore été compilé dans MetaEditor** ni testé chez un courtier.
- Scripts Pine : exécutés avec PineTS (émulateur indépendant), 570 trades identiques sur 573. Les 3 écarts sont des stops
  touchés dans la bougie d'entrée. Ils n'ont **pas encore été compilés par TradingView**.

```bash
python3 simulateur.py D1.csv --debut 2001-01-01
python3 simulateur.py H4.csv --moteur profil
python3 tests/tester.py D1.csv H4.csv   # demande g++
```

Les CSV (colonnes `t,o,h,l,c,v`) ne sont pas fournis : ce sont des données sous licence.
