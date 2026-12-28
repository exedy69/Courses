// Rejoue des bougies dans RobotOr.mq5. Usage : banc D1.csv H4.csv jour|profil [redemarre]
#include "faux_mt5.h"
#include "RobotOr.gen.h"
#include <cassert>
#include <cstring>
#include <fstream>
#include <sstream>
static std::vector<MqlRates> lire(const char* f) {
  std::ifstream s(f); string l; getline(s, l); std::vector<MqlRates> r;
  while (getline(s, l)) { std::replace(l.begin(), l.end(), ',', ' '); std::istringstream i(l); MqlRates b; double v; i >> b.time >> b.open >> b.high >> b.low >> b.close >> v; b.tick_volume = (long)v; r.push_back(b); }
  return r;
}
static void prix(datetime t, double p) { M.tick = {t, p - M.spread / 2, p + M.spread / 2}; }
static void stops(const MqlRates& b, bool ouverture) {
  for (size_t k = M.pos.size(); k-- > 0;) {
    Pos& p = M.pos[k];
    if (ouverture) { if (p.type ? b.open >= p.sl : b.open <= p.sl) M.clore(k, b.open, "stop"); }
    else if (p.type ? b.high >= p.sl : b.low <= p.sl) M.clore(k, p.sl, "stop");
  }
}
int main(int c, char** v) {
  M.d1 = lire(v[1]); M.h4 = lire(v[2]);
  bool jour = !strcmp(v[3], "jour"), redemarre = c > 4;
  InpMoteurJour = jour; InpMoteurProfil = !jour; InpBaisseMaxPct = 25;
  // Garde-fous du démarrage.
  M.mode = ACCOUNT_TRADE_MODE_REAL; assert(OnInit() == INIT_FAILED); M.mode = ACCOUNT_TRADE_MODE_DEMO;
  M.marge = 0; assert(OnInit() == INIT_FAILED); M.marge = 2; assert(OnInit() == INIT_SUCCEEDED);
  auto& s = jour ? M.d1 : M.h4; size_t& i = jour ? M.id1 : M.ih4;
  for (i = 1; i < s.size(); i++) {
    if (!jour) while (M.id1 + 1 < M.d1.size() && M.d1[M.id1 + 1].time <= s[i].time) M.id1++;
    if (redemarre) assert(OnInit() == INIT_SUCCEEDED);
    prix(s[i].time, s[i].open); stops(s[i], true); OnTick(); OnTick();
    if (redemarre) { OnInit(); OnTick(); }
    stops(s[i], false); prix(s[i].time + 60, s[i].close);
    if (redemarre) { OnInit(); OnTick(); }
  }
  i--;
  printf("FIN %.2f\n", M.equity()); assert(M.refus == 0 && M.alertes == 0);
  if (jour) {  // Arrêt d'urgence, retrait d'argent, puis remise en route.
    M.pos.clear(); M.solde = 10000; M.depots = 10000; M.gv.clear(); g_arret = false; g_fluxLe = 0; OnTick();
    M.tick.time += 7200; M.solde -= 4000; M.depots -= 4000; OnTick(); assert(!g_arret);
    M.solde -= 3000; OnTick(); M.tick.time += 1; OnTick(); assert(g_arret && M.alertes == 1);
    GlobalVariableDel(Cle("arret")); OnTick(); assert(!g_arret);
    M.miniLot = 1; assert(Volume(1, 4000, 100) == 0);                       // lot minimal trop risqué
    M.miniLot = M.pasLot = 0.01; M.solde = 100000; assert(fabs(Volume(1, 4000, 100) - 0.10) < 1e-9);  // 1 % = 1000 $
    fprintf(stderr, "garde-fous OK\n");
  }
}
