//+------------------------------------------------------------------+
//| Robot Or - suivi de tendance sur XAUUSD (MetaTrader 5)           |
//| Moteur 1 : bougies 1 jour, cassures 20 / 55 / 100 jours.         |
//| Moteur 2 : bougies 4 h, sortie de la zone de valeur du volume    |
//|            profile des 10 dernières séances.                     |
//| Filtre commun EMA 50/200, stop suiveur en ATR, risque fixe.      |
//| Compte « hedging » obligatoire (une position par module).        |
//+------------------------------------------------------------------+
#property copyright "Robot Or"
#property version   "1.00"
#property description "Suivi de tendance sur l'or. À tester en compte démo."

#include <Trade\Trade.mqh>

input group "Sécurité"
input bool   InpAutoriserReel   = false;  // Autoriser le trading sur un compte RÉEL
input double InpBaisseMaxPct    = 25.0;   // Arrêt complet si baisse depuis le sommet (%), 0 = désactivé
input double InpSpreadMaxPct    = 0.03;   // Spread maximal à l'entrée (% du prix)
input int    InpDelaiEntreeMin  = 180;    // Délai maximal pour entrer après l'ouverture de la bougie (minutes)
input group "Risque"
input double InpRisquePct       = 1.0;    // Risque par module (% du capital)
input double InpLevierModule    = 1.0;    // Exposition maximale par module (x capital)
input bool   InpAchats          = true;   // Autoriser les achats
input bool   InpVentes          = true;   // Autoriser les ventes à découvert
input group "Moteurs"
input bool   InpMoteurJour      = true;   // Moteur 1 : cassures journalières (3 modules)
input bool   InpMoteurProfil    = true;   // Moteur 2 : volume profile 4 h (1 module)
input group "Stratégie (réglages testés, à ne pas optimiser)"
input int    InpN1              = 20;     // Cassure rapide (jours)
input int    InpN2              = 55;     // Cassure moyenne (jours)
input int    InpN3              = 100;    // Cassure lente (jours)
input int    InpEmaRapide       = 50;     // EMA rapide
input int    InpEmaLente        = 200;    // EMA lente
input int    InpAtrPeriode      = 20;     // Période de l'ATR
input double InpAtrMultJour     = 2.0;    // Stop du moteur 1 (x ATR)
input double InpAtrMultProfil   = 3.0;    // Stop du moteur 2 (x ATR)
input int    InpProfilJours     = 10;     // Séances dans le volume profile
input long   InpMagic           = 26120;  // Numéro magique de base

#define NB_MODULES   4
#define NB_CASES     60
#define PART_VALEUR  0.70
#define HISTORIQUE   1500

CTrade   trade;
datetime g_bougie[NB_MODULES];    // dernière bougie traitée par module
int      g_attente[NB_MODULES];   // entrée en attente : 1 achat, -1 vente, 0 rien
double   g_distance[NB_MODULES];  // distance du stop de l'entrée en attente
bool     g_sortie[NB_MODULES];    // fermeture au marché à terminer
double   g_stop[NB_MODULES];      // stop voulu, 0 si inconnu
bool     g_arret = false;
bool     g_prevenu = false;       // message d'historique déjà affiché
double   g_flux = 0.0;            // dépôts et retraits, exclus du calcul de la baisse
datetime g_fluxLe = 0;

//+------------------------------------------------------------------+
ENUM_TIMEFRAMES Periode(const int m) { return (m == 3) ? PERIOD_H4 : PERIOD_D1; }
bool   Actif(const int m)            { return (m == 3) ? InpMoteurProfil : InpMoteurJour; }
double Multiple(const int m)         { return (m == 3) ? InpAtrMultProfil : InpAtrMultJour; }
int    Jours(const int m)            { return (m == 0) ? InpN1 : (m == 1) ? InpN2 : InpN3; }
string Cle(const string nom)
  {
   return "RobotOr_" + IntegerToString(AccountInfoInteger(ACCOUNT_LOGIN)) + "_" + _Symbol + "_"
          + IntegerToString(InpMagic) + "_" + nom;
  }

//+------------------------------------------------------------------+
int OnInit()
  {
   if(InpN1 < 2 || InpN2 < 2 || InpN3 < 2 || InpEmaRapide < 1 || InpEmaLente <= InpEmaRapide || InpAtrPeriode < 1
      || InpAtrMultJour <= 0 || InpAtrMultProfil <= 0 || InpProfilJours < 1
      || InpRisquePct <= 0 || InpRisquePct > 5 || InpLevierModule <= 0)
     {
      Print("Réglages invalides (risque accepté : jusqu'à 5 % par module).");
      return INIT_PARAMETERS_INCORRECT;
     }
   if(AccountInfoInteger(ACCOUNT_MARGIN_MODE) != ACCOUNT_MARGIN_MODE_RETAIL_HEDGING)
     {
      Print("Ce robot demande un compte de type « hedging ».");
      return INIT_FAILED;
     }
   if(AccountInfoInteger(ACCOUNT_TRADE_MODE) == ACCOUNT_TRADE_MODE_REAL && !InpAutoriserReel)
     {
      Print("Compte réel détecté : passez InpAutoriserReel à true pour autoriser le trading.");
      return INIT_FAILED;
     }
   if(StringFind(_Symbol, "XAU") < 0 && StringFind(_Symbol, "GOLD") < 0)
      Print("Attention : ce robot a été conçu et testé uniquement sur l'or.");
   trade.SetTypeFillingBySymbol(_Symbol);
   trade.SetDeviationInPoints(100);
   for(int m = 0; m < NB_MODULES; m++)
     {
      g_bougie[m] = 0;
      g_attente[m] = 0;
      g_distance[m] = 0;
      g_sortie[m] = false;
      g_stop[m] = 0;
     }
   g_fluxLe = 0;
   g_arret = GlobalVariableCheck(Cle("arret"));
   if(g_arret)
      Print("Arrêt de sécurité actif. Pour repartir : supprimer la variable globale ", Cle("arret"), " (touche F3).");
   return INIT_SUCCEEDED;
  }

//+------------------------------------------------------------------+
//| Position du module : sélectionnée si trouvée                     |
//+------------------------------------------------------------------+
ulong ChercherPosition(const int m)
  {
   for(int i = PositionsTotal() - 1; i >= 0; i--)
     {
      ulong ticket = PositionGetTicket(i);
      if(ticket > 0 && PositionGetString(POSITION_SYMBOL) == _Symbol && PositionGetInteger(POSITION_MAGIC) == InpMagic + m)
         return ticket;
     }
   return 0;
  }

//+------------------------------------------------------------------+
//| Sens des positions ouvertes d'un moteur (1, -1 ou 0)             |
//+------------------------------------------------------------------+
int SensMoteur(const int m)
  {
   int debut = (m == 3) ? 3 : 0;
   int fin   = (m == 3) ? 3 : 2;
   for(int k = debut; k <= fin; k++)
      if(ChercherPosition(k) > 0)
         return (PositionGetInteger(POSITION_TYPE) == POSITION_TYPE_BUY) ? 1 : -1;
   return 0;
  }

//+------------------------------------------------------------------+
//| Indicateurs sur bougies closes ; r[n-1] = dernière bougie close  |
//+------------------------------------------------------------------+
void Indicateurs(const MqlRates &r[], const int n, int &tendance, double &atr)
  {
   double rapide = r[0].close, lente = r[0].close;
   atr = r[0].high - r[0].low;
   for(int i = 1; i < n; i++)
     {
      rapide += (r[i].close - rapide) * 2.0 / (InpEmaRapide + 1.0);
      lente  += (r[i].close - lente) * 2.0 / (InpEmaLente + 1.0);
      double tr = MathMax(r[i].high, r[i - 1].close) - MathMin(r[i].low, r[i - 1].close);
      atr += (tr - atr) / InpAtrPeriode;
     }
   tendance = (rapide > lente) ? 1 : -1;
  }

//+------------------------------------------------------------------+
int SignalCassure(const MqlRates &r[], const int n, const int jours)
  {
   double haut = r[n - 2].high, bas = r[n - 2].low;
   for(int i = n - 1 - jours; i < n - 1; i++)
     {
      haut = MathMax(haut, r[i].high);
      bas  = MathMin(bas, r[i].low);
     }
   if(r[n - 1].close > haut)
      return 1;
   if(r[n - 1].close < bas)
      return -1;
   return 0;
  }

//+------------------------------------------------------------------+
//| Zone de valeur (70 % du volume) des bougies r[debut..fin-1]      |
//+------------------------------------------------------------------+
void ZoneDeValeur(const MqlRates &r[], const int debut, const int fin, double &vah, double &val)
  {
   double bas = r[debut].low, haut = r[debut].high;
   for(int i = debut; i < fin; i++)
     {
      bas  = MathMin(bas, r[i].low);
      haut = MathMax(haut, r[i].high);
     }
   vah = bas;
   val = bas;
   if(haut <= bas)
      return;
   double pas = (haut - bas) / NB_CASES;
   double p[NB_CASES];
   for(int k = 0; k < NB_CASES; k++)
      p[k] = 0.0;
   double total = 0.0;
   for(int i = debut; i < fin; i++)
     {
      int a = MathMin((int)((r[i].low - bas) / pas), NB_CASES - 1);
      int b = MathMin((int)((r[i].high - bas) / pas), NB_CASES - 1);
      for(int k = a; k <= b; k++)
         p[k] += (double)r[i].tick_volume / (b - a + 1);
      total += (double)r[i].tick_volume;
     }
   int a = 0;
   for(int k = 1; k < NB_CASES; k++)
      if(p[k] > p[a])
         a = k;
   int b = a;
   double somme = p[a];
   while(somme < total * PART_VALEUR && (a > 0 || b < NB_CASES - 1))
     {
      double dessus  = (b < NB_CASES - 1) ? p[b + 1] : -1.0;
      double dessous = (a > 0) ? p[a - 1] : -1.0;
      if(dessus >= dessous)
        {
         b++;
         somme += dessus;
        }
      else
        {
         a--;
         somme += dessous;
        }
     }
   vah = bas + (b + 1) * pas;
   val = bas + a * pas;
  }

//+------------------------------------------------------------------+
//| Sortie de la zone de valeur des séances précédentes              |
//+------------------------------------------------------------------+
int SignalProfil(const MqlRates &r[], const int n)
  {
   datetime jours[];
   int voulu = InpProfilJours + 1;
   // Ouvertures des séances, jusqu'à celle de la dernière bougie close.
   if(CopyTime(_Symbol, PERIOD_D1, r[n - 1].time, voulu, jours) != voulu)
      return 0;
   if(jours[voulu - 1] > r[n - 1].time || r[0].time > jours[0])
      return 0;
   int debut = 0;
   while(debut < n && r[debut].time < jours[0])
      debut++;
   int fin = debut;
   while(fin < n && r[fin].time < jours[voulu - 1])
      fin++;
   if(fin <= debut)
      return 0;
   double vah, val;
   ZoneDeValeur(r, debut, fin, vah, val);
   if(r[n - 1].close > vah && r[n - 2].close <= vah)
      return 1;
   if(r[n - 1].close < val && r[n - 2].close >= val)
      return -1;
   return 0;
  }

//+------------------------------------------------------------------+
double Arrondi(const double prix)
  {
   double pas = SymbolInfoDouble(_Symbol, SYMBOL_TRADE_TICK_SIZE);
   return NormalizeDouble((pas > 0) ? MathRound(prix / pas) * pas : prix, _Digits);
  }

//+------------------------------------------------------------------+
//| Taille : risque en % du capital, exposition et marge plafonnées  |
//+------------------------------------------------------------------+
double Volume(const int sens, const double prix, const double distance)
  {
   ENUM_ORDER_TYPE type = (sens > 0) ? ORDER_TYPE_BUY : ORDER_TYPE_SELL;
   double perte = 0, valeur = 0, marge = 0;
   // OrderCalcProfit convertit dans la devise du compte.
   if(!OrderCalcProfit(type, _Symbol, 1.0, prix, prix - sens * distance, perte)
      || !OrderCalcProfit(ORDER_TYPE_BUY, _Symbol, 1.0, prix, 2.0 * prix, valeur)
      || !OrderCalcMargin(type, _Symbol, 1.0, prix, marge) || perte >= 0 || valeur <= 0)
      return 0;
   double capital = AccountInfoDouble(ACCOUNT_EQUITY);
   double lots = MathMin(capital * InpRisquePct / 100.0 / -perte, capital * InpLevierModule / valeur);
   if(marge > 0)
      lots = MathMin(lots, AccountInfoDouble(ACCOUNT_MARGIN_FREE) * 0.8 / marge);
   double pas = SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_STEP);
   double mini = SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_MIN);
   lots = MathMin(lots, SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_MAX));
   if(pas > 0)
      lots = MathFloor(lots / pas + 1e-9) * pas;
   if(lots < mini)
     {
      PrintFormat("Entrée ignorée : capital trop petit (le lot minimal de %.2f risquerait %.2f, plafond %.2f).",
                  mini, -perte * mini, capital * InpRisquePct / 100.0);
      return 0;
     }
   return NormalizeDouble(lots, 8);
  }

//+------------------------------------------------------------------+
//| Nouvelle bougie : mise à jour du stop, sorties, signal d'entrée  |
//+------------------------------------------------------------------+
void NouvelleBougie(const int m, const datetime bougie)
  {
   MqlRates r[];
   ArraySetAsSeries(r, false);
   int n = CopyRates(_Symbol, Periode(m), 1, HISTORIQUE, r);
   if(n < InpEmaLente * 3 || n < Jours(m) + 2 || r[n - 1].time >= bougie)
     {
      if(!g_prevenu)
         PrintFormat("Historique insuffisant (%d bougies) : faites défiler les graphiques D1 et H4.", n);
      g_prevenu = true;
      return;  // nouvel essai au prochain tick
     }
   g_prevenu = false;
   int tendance;
   double atr;
   Indicateurs(r, n, tendance, atr);
   double distance = Multiple(m) * atr;
   g_bougie[m] = bougie;
   g_attente[m] = 0;
   g_sortie[m] = false;
   g_stop[m] = 0;

   if(ChercherPosition(m) > 0)
     {
      GlobalVariableSet(Cle("fait" + IntegerToString(m)), (double)bougie);
      int sens = (PositionGetInteger(POSITION_TYPE) == POSITION_TYPE_BUY) ? 1 : -1;
      if(sens != tendance)
        {
         g_sortie[m] = true;
         return;
        }
      // Extrême depuis l'entrée, recalculé sur l'historique : résiste à un redémarrage.
      double extreme = PositionGetDouble(POSITION_PRICE_OPEN);
      datetime ouverte = (datetime)PositionGetInteger(POSITION_TIME);
      for(int i = n - 1; i >= 0 && r[i].time + PeriodSeconds(Periode(m)) > ouverte; i--)
         extreme = (sens > 0) ? MathMax(extreme, r[i].high) : MathMin(extreme, r[i].low);
      g_stop[m] = Arrondi(extreme - sens * distance);
      return;
     }
   if(!Actif(m))
      return;
   // Une seule entrée par bougie, même après un redémarrage.
   string cle = Cle("fait" + IntegerToString(m));
   if(GlobalVariableCheck(cle) && (datetime)GlobalVariableGet(cle) >= bougie)
      return;
   int signal = (m == 3) ? SignalProfil(r, n) : SignalCassure(r, n, Jours(m));
   if(signal == 0 || signal != tendance || (signal > 0 && !InpAchats) || (signal < 0 && !InpVentes))
      return;
   if(SensMoteur(m) == -signal)
      return;
   g_attente[m] = signal;
   g_distance[m] = distance;
  }

//+------------------------------------------------------------------+
void Fermer(const int m)
  {
   ulong ticket = ChercherPosition(m);
   if(ticket == 0 || (trade.PositionClose(ticket) && trade.ResultRetcode() == TRADE_RETCODE_DONE))
      g_sortie[m] = false;
  }

//+------------------------------------------------------------------+
//| Applique le stop voulu ; ne l'éloigne jamais du prix             |
//+------------------------------------------------------------------+
void AppliquerStop(const int m, const MqlTick &tick)
  {
   ulong ticket = ChercherPosition(m);
   if(ticket == 0)
     {
      g_stop[m] = 0;
      return;
     }
   int sens = (PositionGetInteger(POSITION_TYPE) == POSITION_TYPE_BUY) ? 1 : -1;
   double actuel = PositionGetDouble(POSITION_SL);
   double prix = (sens > 0) ? tick.bid : tick.ask;
   if(actuel > 0 && sens * (g_stop[m] - actuel) < _Point / 2)
     {
      g_stop[m] = 0;
      return;
     }
   if(sens * (prix - g_stop[m]) <= 0)
     {
      g_sortie[m] = true;  // le prix a déjà dépassé le stop voulu
      g_stop[m] = 0;
      return;
     }
   if(MathAbs(prix - g_stop[m]) < SymbolInfoInteger(_Symbol, SYMBOL_TRADE_STOPS_LEVEL) * _Point)
      return;  // trop près pour le courtier : nouvel essai au prochain tick
   if(trade.PositionModify(ticket, g_stop[m], 0) && trade.ResultRetcode() == TRADE_RETCODE_DONE)
      g_stop[m] = 0;
  }

//+------------------------------------------------------------------+
void Entrer(const int m, const MqlTick &tick)
  {
   if(tick.time > g_bougie[m] + InpDelaiEntreeMin * 60)
     {
      PrintFormat("Module %d : entrée abandonnée, délai dépassé.", m + 1);
      g_attente[m] = 0;
      return;
     }
   if(tick.ask - tick.bid > tick.ask * InpSpreadMaxPct / 100.0)
      return;  // spread trop large (fréquent à l'ouverture) : on patiente
   int sens = g_attente[m];
   double prix = (sens > 0) ? tick.ask : tick.bid;
   double lots = Volume(sens, prix, g_distance[m]);
   if(lots <= 0)
     {
      g_attente[m] = 0;
      return;
     }
   trade.SetExpertMagicNumber(InpMagic + m);
   string note = "RobotOr M" + IntegerToString(m + 1);
   double stop = Arrondi(prix - sens * g_distance[m]);
   bool ok = (sens > 0) ? trade.Buy(lots, _Symbol, 0, stop, 0, note) : trade.Sell(lots, _Symbol, 0, stop, 0, note);
   uint code = trade.ResultRetcode();
   if(ok && (code == TRADE_RETCODE_DONE || code == TRADE_RETCODE_DONE_PARTIAL || code == TRADE_RETCODE_PLACED))
      GlobalVariableSet(Cle("fait" + IntegerToString(m)), (double)g_bougie[m]);
   else
      PrintFormat("Module %d : ordre refusé (%s), nouvel essai à la prochaine bougie.", m + 1, trade.ResultRetcodeDescription());
   g_attente[m] = 0;  // jamais de second envoi : évite tout doublon
  }

//+------------------------------------------------------------------+
//| Coupe tout si la baisse depuis le sommet dépasse la limite.      |
//| Dépôts et retraits sont retirés du calcul.                       |
//+------------------------------------------------------------------+
void SurveillerBaisse(const datetime maintenant)
  {
   if(InpBaisseMaxPct <= 0 || g_arret)
      return;
   if(maintenant >= g_fluxLe + 3600 || g_fluxLe == 0)
     {
      if(!HistorySelect(0, maintenant + 86400))
         return;
      double flux = 0;
      for(int i = HistoryDealsTotal() - 1; i >= 0; i--)
        {
         ulong d = HistoryDealGetTicket(i);
         long type = HistoryDealGetInteger(d, DEAL_TYPE);
         if(type == DEAL_TYPE_BALANCE || type == DEAL_TYPE_CREDIT || type == DEAL_TYPE_BONUS)
            flux += HistoryDealGetDouble(d, DEAL_PROFIT);
        }
      g_flux = flux;
      g_fluxLe = maintenant;
     }
   double capital = AccountInfoDouble(ACCOUNT_EQUITY);
   double gain = capital - g_flux;
   string cle = Cle("sommet");
   if(!GlobalVariableCheck(cle) || gain > GlobalVariableGet(cle))
      GlobalVariableSet(cle, gain);
   double recul = GlobalVariableGet(cle) - gain;
   if(recul <= 0 || recul < (capital + recul) * InpBaisseMaxPct / 100.0)
      return;
   // Un retrait récent peut ressembler à une perte : on relit les flux avant de couper.
   if(g_fluxLe != maintenant)
     {
      g_fluxLe = 0;
      return;
     }
   g_arret = true;
   GlobalVariableSet(Cle("arret"), 1);
   GlobalVariableDel(cle);  // le sommet repart de zéro après une remise en route
   Alert("Robot Or : baisse maximale atteinte, positions fermées et robot arrêté.");
  }

//+------------------------------------------------------------------+
void OnTick()
  {
   MqlTick tick;
   if(!SymbolInfoTick(_Symbol, tick) || tick.bid <= 0 || tick.ask <= 0)
      return;
   if(g_arret)
     {
      if(GlobalVariableCheck(Cle("arret")))
         GlobalVariableSet(Cle("arret"), 1);  // évite l'expiration de la variable après 4 semaines
      else
        {
         g_arret = false;
         Print("Arrêt de sécurité levé : le robot repart.");
        }
     }
   SurveillerBaisse(tick.time);
   for(int m = 0; m < NB_MODULES; m++)
     {
      if(g_arret)
        {
         if(ChercherPosition(m) > 0)
            Fermer(m);
         continue;
        }
      if(!Actif(m) && ChercherPosition(m) == 0)
         continue;  // un moteur coupé gère encore sa position ouverte
      datetime bougie = iTime(_Symbol, Periode(m), 0);
      if(bougie > 0 && bougie != g_bougie[m])
         NouvelleBougie(m, bougie);
     }
   if(g_arret)
      return;
   // Sorties d'abord, entrées ensuite.
   for(int m = 0; m < NB_MODULES; m++)
     {
      if(g_stop[m] > 0)
         AppliquerStop(m, tick);
      if(g_sortie[m])
         Fermer(m);
     }
   for(int m = 0; m < NB_MODULES; m++)
      if(g_attente[m] != 0)
         Entrer(m, tick);
  }
//+------------------------------------------------------------------+
