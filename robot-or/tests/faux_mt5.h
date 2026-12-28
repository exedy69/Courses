// Faux MetaTrader 5 minimal : juste ce qu'utilise RobotOr.mq5, pour le tester sous Linux.
#pragma once
#include <sys/types.h>
#include <algorithm>
#include <cmath>
#include <cstdint>
#include <cstdio>
#include <map>
#include <string>
#include <vector>
using std::string;
typedef int64_t datetime;   // ulong et uint viennent de sys/types.h
enum ENUM_TIMEFRAMES { PERIOD_H4 = 14400, PERIOD_D1 = 86400 };
enum { INIT_SUCCEEDED, INIT_FAILED, INIT_PARAMETERS_INCORRECT };
enum { ACCOUNT_LOGIN, ACCOUNT_MARGIN_MODE, ACCOUNT_TRADE_MODE, ACCOUNT_EQUITY, ACCOUNT_MARGIN_FREE };
enum { ACCOUNT_MARGIN_MODE_RETAIL_HEDGING = 2, ACCOUNT_TRADE_MODE_DEMO = 0, ACCOUNT_TRADE_MODE_REAL = 2 };
enum { POSITION_SYMBOL, POSITION_MAGIC, POSITION_TYPE, POSITION_TIME, POSITION_PRICE_OPEN, POSITION_SL };
enum { POSITION_TYPE_BUY, POSITION_TYPE_SELL };
enum ENUM_ORDER_TYPE { ORDER_TYPE_BUY, ORDER_TYPE_SELL };
enum { SYMBOL_TRADE_TICK_SIZE, SYMBOL_VOLUME_STEP, SYMBOL_VOLUME_MIN, SYMBOL_VOLUME_MAX, SYMBOL_TRADE_STOPS_LEVEL };
enum { TRADE_RETCODE_PLACED = 10008, TRADE_RETCODE_DONE = 10009, TRADE_RETCODE_DONE_PARTIAL = 10010 };
enum { DEAL_TYPE, DEAL_PROFIT }; enum { DEAL_TYPE_BUY, DEAL_TYPE_SELL, DEAL_TYPE_BALANCE, DEAL_TYPE_CREDIT, DEAL_TYPE_BONUS };
struct MqlRates { datetime time; double open, high, low, close; long tick_volume; };
struct MqlTick { datetime time; double bid, ask; };

struct Pos { ulong ticket; long magic; int type; datetime time; double prix, sl, lots; };
struct Marche {
  std::vector<MqlRates> h4, d1; size_t ih4 = 0, id1 = 0;  // bougies en cours
  MqlTick tick{}; std::vector<Pos> pos; Pos* choisie = nullptr; ulong suivant = 1;
  double solde = 10000, depots = 10000, pasLot = 1e-6, miniLot = 1e-6, spread = 0; int mode = ACCOUNT_TRADE_MODE_DEMO, marge = 2;
  std::map<string, double> gv; int alertes = 0, refus = 0;
  double equity() { double e = solde; for (auto& p : pos) e += (p.type ? -1 : 1) * p.lots * 100 * ((p.type ? tick.ask : tick.bid) - p.prix); return e; }
  void clore(size_t k, double prix, const char* motif) {
    Pos p = pos[k]; int s = p.type ? -1 : 1; solde += s * p.lots * 100 * (prix - p.prix);
    printf("T %ld %d %ld %ld %.3f %.3f %s\n", p.magic % 10, s, (long)p.time, (long)tick.time, p.prix, prix, motif);
    pos.erase(pos.begin() + k); choisie = nullptr;
  }
} M;
const string _Symbol = "XAUUSD"; const int _Digits = 3; const double _Point = 0.001;
template <class T> const T& arg(const T& x) { return x; }
inline const char* arg(const string& x) { return x.c_str(); }
template <class... A> void PrintFormat(const char* f, const A&... a) { fprintf(stderr, f, arg(a)...); fputc('\n', stderr); }
inline void ecrire(const string& s) { fputs(s.c_str(), stderr); }
template <class... A> void Print(const A&... a) { (ecrire(a), ...); fputc('\n', stderr); }
template <class... A> void Alert(const A&... a) { M.alertes++; Print(a...); }
inline string IntegerToString(long x) { return std::to_string(x); }
inline int StringFind(const string& a, const string& b) { auto p = a.find(b); return p == string::npos ? -1 : (int)p; }
template <class A, class B> auto MathMax(A a, B b) { return a > b ? a : b; }
template <class A, class B> auto MathMin(A a, B b) { return a < b ? a : b; }
inline double MathAbs(double x) { return fabs(x); } inline double MathRound(double x) { return round(x); }
inline double MathFloor(double x) { return floor(x); }
inline double NormalizeDouble(double x, int n) { double p = pow(10, n); return round(x * p) / p; }
template <class T> void ArraySetAsSeries(T&, bool) {}
inline int PeriodSeconds(ENUM_TIMEFRAMES p) { return p; }
inline bool GlobalVariableCheck(const string& k) { return M.gv.count(k); }
inline double GlobalVariableGet(const string& k) { return M.gv[k]; }
inline void GlobalVariableSet(const string& k, double v) { M.gv[k] = v; }
inline void GlobalVariableDel(const string& k) { M.gv.erase(k); }
inline long AccountInfoInteger(int k) { return k == ACCOUNT_MARGIN_MODE ? M.marge : k == ACCOUNT_TRADE_MODE ? M.mode : 1; }
inline double AccountInfoDouble(int) { return M.equity(); }
inline double SymbolInfoDouble(const string&, int k) { return k == SYMBOL_TRADE_TICK_SIZE ? 0.001 : k == SYMBOL_VOLUME_STEP ? M.pasLot : k == SYMBOL_VOLUME_MIN ? M.miniLot : 1e6; }
inline long SymbolInfoInteger(const string&, int) { return 0; }
inline bool SymbolInfoTick(const string&, MqlTick& t) { t = M.tick; return true; }
inline int PositionsTotal() { return (int)M.pos.size(); }
inline ulong PositionGetTicket(int i) { M.choisie = &M.pos[i]; return M.pos[i].ticket; }
inline string PositionGetString(int) { return _Symbol; }
inline long PositionGetInteger(int k) { return k == POSITION_MAGIC ? M.choisie->magic : k == POSITION_TYPE ? M.choisie->type : M.choisie->time; }
inline double PositionGetDouble(int k) { return k == POSITION_SL ? M.choisie->sl : M.choisie->prix; }
inline bool OrderCalcProfit(ENUM_ORDER_TYPE t, const string&, double l, double a, double b, double& p) { p = (t ? -1 : 1) * l * 100 * (b - a); return true; }
inline bool OrderCalcMargin(ENUM_ORDER_TYPE, const string&, double l, double p, double& m) { m = l * 100 * p / 100; return true; }
inline bool HistorySelect(datetime, datetime) { return true; }
inline int HistoryDealsTotal() { return 1; } inline ulong HistoryDealGetTicket(int) { return 1; }
inline long HistoryDealGetInteger(ulong, int) { return DEAL_TYPE_BALANCE; } inline double HistoryDealGetDouble(ulong, int) { return M.depots; }
inline datetime iTime(const string&, ENUM_TIMEFRAMES p, int) { return p == PERIOD_H4 ? M.h4[M.ih4].time : M.d1[M.id1].time; }
// Bougie en cours = indice 0, comme dans MetaTrader ; r est rangé de la plus ancienne à la plus récente.
inline int CopyRates(const string&, ENUM_TIMEFRAMES p, int debut, int nb, std::vector<MqlRates>& r) {
  auto& s = p == PERIOD_H4 ? M.h4 : M.d1; long fin = (long)(p == PERIOD_H4 ? M.ih4 : M.id1) - debut + 1;
  if (fin <= 0) return -1;
  long a = std::max(0L, fin - nb); r.assign(s.begin() + a, s.begin() + fin); return (int)r.size();
}
inline int CopyTime(const string&, ENUM_TIMEFRAMES, datetime depuis, int nb, std::vector<datetime>& t) {
  long k = (long)M.id1; while (k >= 0 && M.d1[k].time > depuis) k--;
  t.clear(); for (long i = std::max(0L, k - nb + 1); i <= k; i++) t.push_back(M.d1[i].time); return (int)t.size();
}
struct CTrade {
  long magic = 0; uint code = 0;
  void SetTypeFillingBySymbol(const string&) {} void SetDeviationInPoints(int) {} void SetExpertMagicNumber(long m) { magic = m; }
  bool ouvrir(int type, double lots, double sl) {
    double prix = type ? M.tick.bid : M.tick.ask;
    if (lots <= 0 || (type ? sl <= prix : sl >= prix)) { M.refus++; code = 0; return false; }
    M.pos.push_back({M.suivant++, magic, type, M.tick.time, prix, sl, lots}); code = TRADE_RETCODE_DONE; return true;
  }
  bool Buy(double l, const string&, double, double sl, double, const string&) { return ouvrir(0, l, sl); }
  bool Sell(double l, const string&, double, double sl, double, const string&) { return ouvrir(1, l, sl); }
  bool PositionClose(ulong t) { for (size_t k = 0; k < M.pos.size(); k++) if (M.pos[k].ticket == t) { M.clore(k, M.pos[k].type ? M.tick.ask : M.tick.bid, "marche"); code = TRADE_RETCODE_DONE; return true; } return false; }
  bool PositionModify(ulong t, double sl, double) { for (auto& p : M.pos) if (p.ticket == t) { p.sl = sl; code = TRADE_RETCODE_DONE; return true; } return false; }
  uint ResultRetcode() { return code; } string ResultRetcodeDescription() { return std::to_string(code); }
};
