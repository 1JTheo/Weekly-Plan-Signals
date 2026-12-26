//+------------------------------------------------------------------+
//|                                                     TideEA.mq5   |
//|  Trades the Market Tide Monitor plan, fully standalone.          |
//|                                                                  |
//|  WEEKLY  : the tide (central bank + rates + trade) picks the     |
//|            pairs and ONE direction per pair. No hedging.         |
//|  DAILY   : the force lines set the risk level for today:         |
//|            all 3 agree  -> FULL risk, any entry trigger          |
//|            tide agrees, week line against -> PULLBACK risk,      |
//|            pullback/CHoCH entries only                           |
//|            month line against the tide -> no trades              |
//|  ENTRY   : CHoCH (default), BOS or pullback on the entry chart.  |
//|  WEEK    : once a pair's week move is used up (EA measure or the |
//|            Tide Monitor's pause line) it is left alone until     |
//|            next week. Never trades the move back.                |
//|  SAFETY  : built-in prop-firm / personal loss limits, sessions,  |
//|            news blackouts, weekend rule. Nothing else needed.    |
//|                                                                  |
//|  Attach to ONE chart (any symbol). It trades the best pairs from |
//|  the plan. Allow WebRequest for https://raw.githubusercontent.com|
//+------------------------------------------------------------------+
#property copyright "Joseph"
#property version   "1.93"
#property description "Standalone EA for the Market Tide Monitor plan: weekly direction, daily risk level, CHoCH/BOS/pullback entries."
#property description "Built-in rules for FTMO, The5ers, FundedNext, FundingPips and My Personal Account. Attach to ONE chart."

#include <Trade/Trade.mqh>

//--- menus
enum ENUM_DIRSRC
  {
   DIR_PLAN = 0,      // Tide Monitor plan (live)
   DIR_RANDOM,        // Random direction per pair per week (test baseline)
   DIR_BUY,           // Buy only (test)
   DIR_SELL           // Sell only (test)
  };
enum ENUM_TRIGGER
  {
   TRG_CHOCH = 0,     // CHoCH (change of character)
   TRG_BOS,           // BOS (break of structure)
   TRG_PULLBACK,      // Pullback to the 20 EMA
   TRG_ANY            // Any of the three
  };
enum ENUM_PROFILE
  {
   PF_FTMO2 = 0,      // FTMO 2-Step
   PF_FTMO1,          // FTMO 1-Step
   PF_5ERS_HS,        // The5ers High Stakes
   PF_FN2,            // FundedNext Stellar 2-Step
   PF_FN1,            // FundedNext Stellar 1-Step
   PF_FP2,            // FundingPips 2-Step
   PF_FP1,            // FundingPips 1-Step
   PF_PERSONAL,       // My Personal Account
   PF_CUSTOM          // Custom (use the Custom inputs)
  };
enum ENUM_STAGE
  {
   ST_1 = 1,          // Phase 1 / Step 1
   ST_2 = 2,          // Phase 2
   ST_FUNDED = 9      // Funded
  };
enum ENUM_WEEKEND
  {
   WE_AUTO = 0,       // Follow the firm's rule
   WE_YES,            // Always flat before the weekend
   WE_NO              // Never close for the weekend
  };
enum ENUM_EXHAUST
  {
   EX_OFF = 0,        // Off (no exhaustion lock)
   EX_EA,             // EA lock: how far the pair moved this week
   EX_TIDE            // Tide Monitor pause lines
  };

//--- inputs
input group "Plan"
input string       InpPlanURL      = "https://raw.githubusercontent.com/1JTheo/Weekly-Plan-Signals/main/tide/tide_plan.txt"; // Plan file address
input ENUM_DIRSRC  InpDirSource    = DIR_PLAN;  // Where direction comes from
input int          InpMinTideGap   = 3;         // Minimum tide gap between the two currencies
input int          InpCrowdExtreme = 10;        // Crowd extreme (pct <= this or >= 100-this) lowers FULL to PULLBACK
input bool         InpCloseOnFlip  = true;      // Close a trade if the plan flips that pair's direction

input group "Pairs"
input string       InpSymbols      = "";        // Pairs to consider (empty = all 28 majors/crosses)
input string       InpSuffix       = "";        // Broker suffix, e.g. .m
input int          InpMaxPairs     = 3;         // Max pairs per day (best-ranked first)
input int          InpMaxOpen      = 3;         // Max open trades at once (prop accounts)
input int          InpMaxOpenPers  = 0;         // Max open trades, personal account (0 = no limit; loss limits still apply)
input int          InpMaxPerCcy    = 2;         // Max trades leaning the same way on one currency (e.g. 2 x USD long)

input group "Entry"
input ENUM_TRIGGER InpTrigger      = TRG_CHOCH; // Entry trigger
input ENUM_TIMEFRAMES InpEntryTF   = PERIOD_M30;// Entry chart
input int          InpSwingBars    = 2;         // Swing size (bars each side)
input double       InpRR           = 2.0;       // Partial take profit at this R (the old 2R target)
input double       InpPartialPct   = 50;        // % of the trade closed at 2R (timing study: 50% = +12% vs closing all; 0 = off: full TP at the partial R)
input double       InpTPFinal      = 4.0;       // Runner's real take profit, in R (3 to 5)
input double       InpLockPips     = 15;        // Runner: stop moves from entry to the partial level once price is this many pips past it
input double       InpStopBufATR   = 0.2;       // Stop buffer beyond the swing, x ATR
input double       InpMinStopATR   = 0.5;       // Minimum stop, x ATR
input double       InpMaxStopATR   = 3.0;       // Skip if the stop is wider than this, x ATR
input double       InpBreakevenR   = 1.0;       // Move stop to entry at this R (0 = off)
input double       InpMaxSpreadPct = 15;        // Skip if spread is more than this % of the stop

input group "Trading days (when the real move usually comes)"
input bool         InpDayGate      = false;     // Tue-Thu only; Fri only for pairs new on Thu/Fri; no Monday (off: the timing study found the fake-out limit works better)
input bool         InpMonNew       = false;     // Monday: allow pairs that joined All 3 agree on Monday itself (off = no Monday entries)

input group "Fake-out limit (timing study: the strongest sign)"
input int          InpMaxFakes     = 2;         // Stop new trades on a pair after this many fake-outs in the tide direction this week (0 = off)

input group "Shadow log (learning which signs work)"
input bool         InpShadow       = true;      // Record every M30 trigger, its signs and its outcome
input int          InpShadowHours  = 120;       // Follow each trigger for at most this many hours
input bool         InpUploadLogs   = true;      // Send the logs to GitHub tide/logs/ (needs the GitHub token)

input group "Week move used up (exhaustion lock)"
input ENUM_EXHAUST InpExhaust      = EX_EA;     // Who decides the week's move is done (one at a time)
input double       InpSlowADR      = 2.0;       // EA lock: half risk once the week moved this many average days (0 = off)
input double       InpLockADR      = 2.5;       // EA lock: lock the pair for the week at this many average days
input int          InpADRDays      = 20;        // EA lock: days in the average daily range
input int          InpLossLock     = 2;         // EA lock: lock after this many losses in a row this week (0 = off)

input group "Account rules"
input ENUM_PROFILE InpProfile      = PF_PERSONAL; // Which rules to follow
input ENUM_STAGE   InpStage        = ST_1;       // Challenge phase
input double       InpAccountSize  = 0;          // Account size (0 = balance when first attached)
input double       InpBuffer       = 0.5;        // Stop this many % before any loss limit
input ENUM_WEEKEND InpWeekend      = WE_AUTO;    // Weekend rule
input int          InpDayResetHour = 0;          // Daily limit resets at this SERVER hour

input group "Risk per trade (%)"
input double       InpRiskFullProp = 0.5;        // Prop: all 3 lines agree
input double       InpRiskPullProp = 0.25;       // Prop: pullback-only day
input double       InpRiskFullPers = 1.0;        // Personal: all 3 lines agree
input double       InpRiskPullPers = 0.25;       // Personal: not used (personal trades All-3-agree pairs only)

input group "Custom profile"
input double       InpCustDaily    = 5;          // Custom: daily loss %
input double       InpCustMax      = 10;         // Custom: max loss %
input double       InpCustTarget   = 10;         // Custom: profit target % (0 = none)

input group "Timing"
input bool         InpUseSessions  = true;       // Trade only in the pair's own sessions
input bool         InpUseCalendar  = true;       // Also block high-impact MT5 calendar news
input int          InpNewsMinutes  = 15;         // Minutes either side of calendar news
input int          InpTesterGMT    = 2;          // Server UTC offset (Strategy Tester only)

input group "Festive pause (Christmas and New Year: thin, gappy market)"
input bool         InpHoliday      = true;       // Pause new trades over Christmas and New Year
input int          InpHolFromDec   = 21;         // No new trades from this December day (UTC)
input int          InpHolToJan     = 3;          // ...up to and including this January day
input bool         InpHolClose     = true;       // Close open trades before Dec 24 and Dec 31 early closes
input int          InpHolCloseHour = 12;         // Hour (UTC) on Dec 24 and Dec 31 to close them
input bool         InpBankHol      = true;       // Pause pairs whose currency has a bank holiday today (MT5 calendar)
input bool         InpEaster       = true;       // Pause all pairs on Good Friday and Easter Monday
input bool         InpThanks       = true;       // Pause USD pairs on the Friday after US Thanksgiving

input group "Weekly moves (how far each pair and currency moves in a week)"
input int          InpMovesWeeks   = 12;         // Weeks in the average
input bool         InpShowMoves    = true;       // Show the weekly-moves panel on the chart
input string       InpGitToken     = "";         // GitHub token to send the moves to the Tide Monitor page (empty = chart only)
input string       InpGitRepo      = "1JTheo/Weekly-Plan-Signals"; // GitHub repo for the moves file
input string       InpGitPath      = "tide/weekly_moves.json";     // File path in that repo
input int          InpUploadHours  = 2;          // Send the moves file every this many hours

input group "Other"
input long         InpMagic        = 262614;     // Magic number (keep unique)
input bool         InpShowPanel    = true;       // Show the plan dashboard on the chart

//--- currencies
string CCY[8] = {"USD","EUR","GBP","JPY","CHF","CAD","AUD","NZD"};
string PAIRS28[28] = {"EURUSD","GBPUSD","AUDUSD","NZDUSD","USDJPY","USDCHF","USDCAD",
                      "EURGBP","EURJPY","EURCHF","EURAUD","EURNZD","EURCAD",
                      "GBPJPY","GBPCHF","GBPAUD","GBPNZD","GBPCAD",
                      "AUDJPY","AUDCHF","AUDNZD","AUDCAD",
                      "NZDJPY","NZDCHF","NZDCAD","CADJPY","CADCHF","CHFJPY"};

//--- plan
struct SBlock { datetime from, to; string ccy, txt; };
int      gTide[8], gMonth[8], gWeek[8], gPct[8], gCb[8], gInv[8], gTr[8];
string   gAsOf = "";
datetime gGotAt = 0;
bool     gHave[8];
SBlock   gBlk[];
string   gHolCcy = ",", gHolTxt = "";   // currencies on a bank holiday today, and their names
datetime gNextHol = 0;
datetime gGenUTC = 0, gValidUTC = 0;
string   gPlanState = "no plan yet", gNet = "";
datetime gLastPoll = 0;
string   gPause = ",";             // ",NZDUSD,AUDUSD," = pairs the Tide Monitor says are done for the week
string   gPauseWhy[];              // "NZDUSD|reason" for the panel and log
datetime gNextLockChk = 0;

//--- pairs
struct SPair
  {
   string sym, base, quote;
   int    dir;          // +1 buy, -1 sell, 0 none
   int    tier;         // 2 FULL, 1 PULLBACK, 0 SKIP
   int    L, M, W;
   bool   focus;
   string why;          // reason from the plan check
   datetime lastBar;
   string note;
   double move;         // this week's move in the plan direction, in average days (EA lock)
   string lockWhy;      // why the pair is locked for the week ("" = not locked)
   bool   nb;           // a new entry bar closed on this pass (shadow log)
   int    shStops;      // shadow triggers on this pair that hit their stop this week (fake-outs)
   long   shWk;         // week those were counted in
  };
SPair gP[];

//--- shadow log (records triggers and outcomes; never trades)
struct SShadow { datetime t; string sym; int dir; double entry, stop, risk; string pre; };
SShadow  gSh[];
datetime gShResAt = 0, gLogUpAt = 0;
int      gShDone = 0;
string   gLogNet = "";

//--- account rules
struct SRules { string name; double daily, maxl, target, weekly; bool trailing, dayRefFromStart, weekendFlat, personal; };
SRules R;

CTrade trade;
string GP;                       // global-variable prefix
string gLast = "";
datetime gNextCal = 0;
string gNewsCcy = "";            // currencies with news right now, e.g. ",USD,EUR,"

//--- forward declarations
datetime Iso(string s);
void LoadRules();
void UpdateRefs();
double RoomMoney(string &which);
bool TargetHit();
bool ParsePlan(const string txt);
void SaveCache(const string txt);
bool LoadFile(const string name, string &txt);
void Poll();
bool PlanValid();
void BuildPairs();
int RandomDir(const int idx);
void EvaluatePairs();
void EvalOne(const int i);
void RankPairs(const string traded);
int OpenOn(const string sym);
int OpenCount();
string TradedTodaySet();
double OpenRiskMoney();
bool TooMuchCcy(const SPair &p);
void CloseAll(const string why);
void CloseSymbol(const string sym, const string why);
void ManageBreakeven();
void ManageRunner();
void ShadowAdd(const int i);
void TrackJoin(const int i);
string DayGate(const int i);
int FakeCount(const string sym);
void ShadowResolve();
void ShadowLoad();
void UploadLogs();
double WeekMoveADR(const string sym, const int dir);
bool CheckPairLock(const int i);
void CheckLocks();
bool InSession(const string c, const int h);
bool SessionOK(const SPair &p);
string BlockedBy(const SPair &p);
void RefreshCalendar();
bool FridayLate();
bool HolidayPause();
void RefreshHolidays();
string MarketHoliday();
bool ThanksFriday();
bool HolidayClose();
bool WeekendClose();
bool Signal(const string sym, const int dir, int &type, double &stopPrice, double &atr);
bool TriggerAllowed(const int type, const int tier);
double RiskPct(const int tier);
void TryEntry(SPair &p, const int type, double stopPrice, const double atr);
void LogTrade(const SPair &p, const int type, const double lots, const double e, const double sl, const double tp, const double risk);
bool Guard();
void Work();
void Panel();

//+------------------------------------------------------------------+
//| helpers                                                          |
//+------------------------------------------------------------------+
double GVg(const string k, const double d) { string n = GP + k; return GlobalVariableCheck(n) ? GlobalVariableGet(n) : d; }
void   GVs(const string k, const double v) { GlobalVariableSet(GP + k, v); }
void   Note(const string s) { gLast = TimeToString(TimeCurrent(), TIME_MINUTES) + " " + s; Print("[TideEA] ", s); }
bool   Tester() { return (bool)MQLInfoInteger(MQL_TESTER); }
datetime UtcNow() { return Tester() ? TimeCurrent() - InpTesterGMT * 3600 : TimeGMT(); }
int    Ci(const string c) { for(int i = 0; i < 8; i++) if(CCY[i] == c) return i; return -1; }
int    Sgn(const int v) { return v > 0 ? 1 : (v < 0 ? -1 : 0); }
string DirTxt(const int d) { return d > 0 ? "BUY" : (d < 0 ? "SELL" : "-"); }
string TierTxt(const int t) { return t == 2 ? "FULL" : (t == 1 ? "PULLBACK" : "SKIP"); }

datetime Iso(string s)
  {
   StringTrimLeft(s); StringTrimRight(s);
   StringReplace(s, "Z", "");
   StringReplace(s, "T", " ");
   StringReplace(s, "-", ".");
   return StringToTime(s);
  }

long DayKey(const datetime t)  { return (long)((t - (datetime)(InpDayResetHour * 3600)) / 86400); }
long WeekKey(const datetime t) { return (DayKey(t) + 3) / 7; }   // weeks start Monday

//+------------------------------------------------------------------+
//| account rules                                                    |
//+------------------------------------------------------------------+
void LoadRules()
  {
   bool F = (InpStage == ST_FUNDED);
   R.name = ""; R.daily = 0; R.maxl = 0; R.target = 0; R.weekly = 0;
   R.trailing = false; R.dayRefFromStart = false; R.weekendFlat = false; R.personal = false;
   switch(InpProfile)
     {
      case PF_FTMO2:   R.name = "FTMO 2-Step";            R.daily = 5; R.maxl = 10; R.target = F ? 0 : (InpStage == ST_1 ? 10 : 5); break;
      case PF_FTMO1:   R.name = "FTMO 1-Step";            R.daily = 3; R.maxl = 10; R.target = F ? 0 : 10; break;
      case PF_5ERS_HS: R.name = "The5ers High Stakes";    R.daily = 5; R.maxl = 10; R.target = F ? 0 : (InpStage == ST_1 ? 8 : 5); R.dayRefFromStart = true; break;
      case PF_FN2:     R.name = "FundedNext 2-Step";      R.daily = 5; R.maxl = 10; R.target = F ? 0 : (InpStage == ST_1 ? 8 : 5); R.weekendFlat = F; break;
      case PF_FN1:     R.name = "FundedNext 1-Step";      R.daily = 3; R.maxl = 6;  R.target = F ? 0 : 10; R.weekendFlat = F; break;
      case PF_FP2:     R.name = "FundingPips 2-Step";     R.daily = 5; R.maxl = 10; R.target = F ? 0 : (InpStage == ST_1 ? 8 : 5); R.dayRefFromStart = true; break;
      case PF_FP1:     R.name = "FundingPips 1-Step";     R.daily = 3; R.maxl = 6;  R.target = F ? 0 : 10; R.dayRefFromStart = true; break;
      case PF_PERSONAL:R.name = "My Personal Account";    R.daily = 4; R.weekly = 8; R.maxl = 15; R.trailing = true; R.dayRefFromStart = true; R.personal = true; break;
      default:         R.name = "Custom";                 R.daily = InpCustDaily; R.maxl = InpCustMax; R.target = F ? 0 : InpCustTarget; break;
     }
   if(InpWeekend == WE_YES) R.weekendFlat = true;
   if(InpWeekend == WE_NO)  R.weekendFlat = false;
  }

double Size() { return GVg("size", AccountInfoDouble(ACCOUNT_BALANCE)); }

// keeps day / week reference values and the equity peak up to date
void UpdateRefs()
  {
   datetime now = TimeCurrent();
   double bal = AccountInfoDouble(ACCOUNT_BALANCE), eq = AccountInfoDouble(ACCOUNT_EQUITY);
   long dk = DayKey(now), wk = WeekKey(now);
   if((long)GVg("dk", -1) != dk)
     {
      GVs("dk", (double)dk);
      GVs("dayref", MathMax(bal, eq));
      GVs("daystartbal", bal);
      if((long)GVg("lockday", -1) != dk) GVs("lockday", -1);
     }
   if((long)GVg("wk", -1) != wk) { GVs("wk", (double)wk); GVs("weekref", MathMax(bal, eq)); }
   if(eq > GVg("peak", 0)) GVs("peak", eq);
  }

// money still allowed to lose before the NEAREST limit (buffer already taken off)
double RoomMoney(string &which)
  {
   double eq = AccountInfoDouble(ACCOUNT_EQUITY), size = Size();
   double buf = size * InpBuffer / 100.0;
   double room = DBL_MAX; which = "";
   if(R.daily > 0)
     {
      double ref   = GVg("dayref", eq);
      double base  = R.dayRefFromStart ? ref : size;
      double floor = ref - base * R.daily / 100.0;
      double r = eq - floor - buf;
      if(r < room) { room = r; which = "daily"; }
     }
   if(R.weekly > 0)
     {
      double ref = GVg("weekref", eq);
      double r = eq - (ref - ref * R.weekly / 100.0) - buf;
      if(r < room) { room = r; which = "weekly"; }
     }
   if(R.maxl > 0)
     {
      double floor = R.trailing ? GVg("peak", eq) * (1.0 - R.maxl / 100.0) : size * (1.0 - R.maxl / 100.0);
      double r = eq - floor - buf;
      if(r < room) { room = r; which = "max loss"; }
     }
   return room;
  }

bool TargetHit()
  {
   if(R.target <= 0) return false;
   return AccountInfoDouble(ACCOUNT_EQUITY) >= Size() * (1.0 + R.target / 100.0);
  }

//+------------------------------------------------------------------+
//| plan file                                                        |
//+------------------------------------------------------------------+
bool ParsePlan(const string txt)
  {
   string lines[];
   int n = StringSplit(txt, '\n', lines);
   bool ver = false, end = false;
   int tide[8], mo[8], wk[8], pct[8], cb[8], inv[8], tr[8]; bool have[8]; string asof = "";
   ArrayInitialize(cb, 99); ArrayInitialize(inv, 99); ArrayInitialize(tr, 99);
   for(int c = 0; c < 8; c++) have[c] = false;
   ArrayInitialize(pct, 50);
   ArrayInitialize(tide, 0); ArrayInitialize(mo, 0); ArrayInitialize(wk, 0);
   SBlock blk[]; datetime gen = 0, val = 0;
   string pause = ","; string pwhy[];
   for(int i = 0; i < n; i++)
     {
      string l = lines[i]; StringTrimLeft(l); StringTrimRight(l);
      if(l == "" || StringGetCharacter(l, 0) == '#') continue;
      int eqp = StringFind(l, "=");
      if(eqp < 0) continue;
      string k = StringSubstr(l, 0, eqp), v = StringSubstr(l, eqp + 1);
      if(k == "version") ver = (v == "1");
      else if(k == "generated_utc") gen = Iso(v);
      else if(k == "valid_until_utc") val = Iso(v);
      else if(k == "end") end = true;
      else if(k == "as_of") asof = v;
      else if(k == "ccy")
        {
         string f[]; if(StringSplit(v, ',', f) < 5) continue;
         int c = Ci(f[0]); if(c < 0) continue;
         tide[c] = (int)StringToInteger(f[1]); mo[c] = (int)StringToInteger(f[2]);
         wk[c] = (int)StringToInteger(f[3]); pct[c] = (int)StringToInteger(f[4]); have[c] = true;
         if(ArraySize(f) >= 8) { cb[c] = (int)StringToInteger(f[5]); inv[c] = (int)StringToInteger(f[6]); tr[c] = (int)StringToInteger(f[7]); }
        }
      else if(k == "block")
        {
         string f[]; if(StringSplit(v, ',', f) < 3) continue;
         int b = ArraySize(blk); ArrayResize(blk, b + 1);
         blk[b].from = Iso(f[0]); blk[b].to = Iso(f[1]); blk[b].ccy = f[2];
         blk[b].txt = ArraySize(f) > 3 ? f[3] : "";
        }
      else if(k == "pause")
        {
         // pause=NZDUSD,reason  -> the Tide Monitor thinks this pair's week move is done
         string f[]; if(StringSplit(v, ',', f) < 1) continue;
         string pr = f[0]; StringTrimLeft(pr); StringTrimRight(pr); StringToUpper(pr); StringReplace(pr, "/", "");
         if(StringLen(pr) != 6 || Ci(StringSubstr(pr, 0, 3)) < 0 || Ci(StringSubstr(pr, 3, 3)) < 0) continue;
         if(StringFind(pause, "," + pr + ",") < 0) pause += pr + ",";
         int w = ArraySize(pwhy); ArrayResize(pwhy, w + 1);
         pwhy[w] = pr + "|" + (ArraySize(f) > 1 ? f[1] : "");
        }
     }
   if(!ver || !end || gen == 0 || val == 0) return false;
   for(int c = 0; c < 8; c++) if(!have[c]) return false;
   for(int c = 0; c < 8; c++)
     {
      gTide[c] = tide[c]; gMonth[c] = mo[c]; gWeek[c] = wk[c]; gPct[c] = pct[c]; gHave[c] = true;
      gCb[c] = cb[c]; gInv[c] = inv[c]; gTr[c] = tr[c];
     }
   gAsOf = asof;
   ArrayResize(gBlk, ArraySize(blk));
   for(int b = 0; b < ArraySize(blk); b++) gBlk[b] = blk[b];
   gPause = pause;
   ArrayResize(gPauseWhy, ArraySize(pwhy));
   for(int w = 0; w < ArraySize(pwhy); w++) gPauseWhy[w] = pwhy[w];
   gGenUTC = gen; gValidUTC = val;
   return true;
  }

void SaveCache(const string txt)
  {
   int h = FileOpen("TideEA_plan.txt", FILE_WRITE | FILE_TXT | FILE_COMMON | FILE_ANSI);
   if(h == INVALID_HANDLE) return;
   FileWriteString(h, txt); FileClose(h);
  }
bool LoadFile(const string name, string &txt)
  {
   int h = FileOpen(name, FILE_READ | FILE_TXT | FILE_COMMON | FILE_ANSI);
   if(h == INVALID_HANDLE) return false;
   txt = "";
   while(!FileIsEnding(h)) txt += FileReadString(h) + "\n";
   FileClose(h);
   return StringLen(txt) > 0;
  }

void Poll()
  {
   gLastPoll = TimeLocal();
   if(Tester())
     {
      string t;
      if(InpDirSource == DIR_PLAN && LoadFile("tide_plan_test.txt", t) && ParsePlan(t)) gNet = "test plan from Common\\Files\\tide_plan_test.txt";
      else if(InpDirSource == DIR_PLAN) gNet = "Tester: put tide_plan_test.txt in Common\\Files, or use a test direction";
      return;
     }
   string url = InpPlanURL + (StringFind(InpPlanURL, "?") < 0 ? "?" : "&") + "t=" + IntegerToString((long)TimeLocal());
   char data[], res[]; string hdr;
   ResetLastError();
   int code = WebRequest("GET", url, "", 5000, data, res, hdr);
   if(code == 200)
     {
      string txt = CharArrayToString(res, 0, WHOLE_ARRAY, CP_UTF8);
      if(ParsePlan(txt)) { SaveCache(txt); gGotAt = TimeLocal(); gNet = "downloaded " + TimeToString(TimeLocal(), TIME_MINUTES) + " (your PC time)"; }
      else gNet = "plan file is incomplete, keeping the last good one";
     }
   else
     {
      gNet = (code == -1) ? "WebRequest blocked: add https://raw.githubusercontent.com in Tools > Options > Expert Advisors"
                          : "plan download failed (HTTP " + IntegerToString(code) + ")";
      if(gGenUTC == 0) { string c; if(LoadFile("TideEA_plan.txt", c)) ParsePlan(c); }
     }
  }

bool PlanValid()
  {
   if(InpDirSource != DIR_PLAN) return true;
   if(gGenUTC == 0) { gPlanState = "no plan yet"; return false; }
   if(!Tester() && UtcNow() > gValidUTC) { gPlanState = "plan EXPIRED " + TimeToString(gValidUTC) + " UTC - no new trades"; return false; }
   gPlanState = "plan " + TimeToString(gGenUTC, TIME_DATE | TIME_MINUTES) + " UTC, valid to " + TimeToString(gValidUTC, TIME_DATE | TIME_MINUTES);
   return true;
  }

//+------------------------------------------------------------------+
//| pairs: direction, tier and ranking                               |
//+------------------------------------------------------------------+
void BuildPairs()
  {
   string list[];
   int n;
   if(InpSymbols == "") { n = 28; ArrayResize(list, 28); for(int i = 0; i < 28; i++) list[i] = PAIRS28[i]; }
   else
     {
      string s = InpSymbols; StringReplace(s, " ", ""); StringToUpper(s);
      n = StringSplit(s, ',', list);
     }
   ArrayResize(gP, 0);
   for(int i = 0; i < n; i++)
     {
      string sym = list[i] + InpSuffix;
      if(!SymbolSelect(sym, true)) continue;
      string b = SymbolInfoString(sym, SYMBOL_CURRENCY_BASE), q = SymbolInfoString(sym, SYMBOL_CURRENCY_PROFIT);
      if(Ci(b) < 0 || Ci(q) < 0) continue;
      int k = ArraySize(gP); ArrayResize(gP, k + 1);
      gP[k].sym = sym; gP[k].base = b; gP[k].quote = q;
      gP[k].dir = 0; gP[k].tier = 0; gP[k].focus = false; gP[k].lastBar = 0; gP[k].note = ""; gP[k].why = "";
      gP[k].L = 0; gP[k].M = 0; gP[k].W = 0;
      gP[k].move = 0; gP[k].lockWhy = "";
     }
  }

int RandomDir(const int idx)
  {
   long wk = WeekKey(TimeCurrent());
   MathSrand((uint)(wk * 131 + idx * 17 + 7));
   return (MathRand() % 2 == 0) ? 1 : -1;
  }

void EvaluatePairs()
  {
   string traded = TradedTodaySet();
   for(int i = 0; i < ArraySize(gP); i++)
     {
      int oldDir = gP[i].dir, oldTier = gP[i].tier;
      EvalOne(i);
      TrackJoin(i);
      if(gP[i].dir != oldDir || gP[i].tier != oldTier) { gP[i].note = ""; gNextLockChk = 0; }
     }
   CheckLocks();
   RankPairs(traded);
  }

void EvalOne(const int i)
  {
      gP[i].dir = 0; gP[i].tier = 0; gP[i].focus = false; gP[i].why = "";
      if(InpDirSource == DIR_RANDOM) { gP[i].dir = RandomDir(i); gP[i].tier = 2; gP[i].L = 0; return; }
      if(InpDirSource == DIR_BUY)    { gP[i].dir = 1;  gP[i].tier = 2; return; }
      if(InpDirSource == DIR_SELL)   { gP[i].dir = -1; gP[i].tier = 2; return; }
      int b = Ci(gP[i].base), q = Ci(gP[i].quote);
      if(!gHave[b] || !gHave[q]) return;
      int L = gTide[b] - gTide[q], M = gMonth[b] - gMonth[q], W = gWeek[b] - gWeek[q];
      gP[i].L = L; gP[i].M = M; gP[i].W = W;
      if(R.personal)
        {
         // personal account = the Tide Monitor "All 3 agree" tab (all 28 pairs): tide, month and week all point the same way
         int d0 = Sgn(L);
         if(d0 != 0 && Sgn(M) == d0 && Sgn(W) == d0) { gP[i].dir = d0; gP[i].tier = 2; }
         else gP[i].why = "not all 3 lines agree";
         return;
        }
      // prop accounts: only pairs from the "All 3 agree" tab, then the best of those by tide gap
      int d = Sgn(L);
      if(d == 0 || Sgn(M) != d || Sgn(W) != d) { gP[i].why = "not all 3 lines agree"; return; }
      if(MathAbs(L) < InpMinTideGap) { gP[i].why = "all 3 agree, but tide gap below " + IntegerToString(InpMinTideGap); return; }
      gP[i].dir = d;
      gP[i].tier = 2;
      // crowd already on our side at an extreme = squeeze risk -> lower FULL to PULLBACK
      int E = InpCrowdExtreme;
      bool squeeze = (d > 0) ? (gPct[b] >= 100 - E || gPct[q] <= E) : (gPct[b] <= E || gPct[q] >= 100 - E);
      if(squeeze && gP[i].tier == 2) { gP[i].tier = 1; gP[i].why = "crowd extreme: pullback only"; }
  }

void RankPairs(const string traded)
  {
   // rank: FULL before PULLBACK, then bigger tide gap; best InpMaxPairs become focus
   int idx[]; ArrayResize(idx, ArraySize(gP));
   int m = 0;
   for(int i = 0; i < ArraySize(gP); i++) if(gP[i].tier > 0) idx[m++] = i;
   for(int a = 0; a < m; a++)
      for(int c = a + 1; c < m; c++)
        {
         SPair x = gP[idx[a]], y = gP[idx[c]];
         bool better = (y.tier > x.tier) || (y.tier == x.tier && MathAbs(y.L) > MathAbs(x.L));
         if(better) { int t = idx[a]; idx[a] = idx[c]; idx[c] = t; }
        }
   if(R.personal)
     {
      // personal: every pair where all 3 agree, plus any pair with an open trade
      for(int i = 0; i < ArraySize(gP); i++) if(gP[i].tier == 2 || OpenOn(gP[i].sym) != 0) gP[i].focus = true;
      return;
     }
   int want = InpMaxPairs;
   // pairs that already traded today or are open keep their place
   int ex[8]; ArrayInitialize(ex, 0);   // currency leaning of the chosen pairs
   for(int i = 0; i < ArraySize(gP); i++)
      if(StringFind(traded, "," + gP[i].sym + ",") >= 0 || OpenOn(gP[i].sym) != 0)
        {
         gP[i].focus = true; want--;
         ex[Ci(gP[i].base)] += gP[i].dir; ex[Ci(gP[i].quote)] -= gP[i].dir;
        }
   for(int a = 0; a < m && want > 0; a++)
     {
      int i = idx[a];
      if(gP[i].focus) continue;
      if(gP[i].lockWhy != "") continue;                   // week move used up: give the slot to another pair
      int b = Ci(gP[i].base), q = Ci(gP[i].quote);
      if(MathAbs(ex[b] + gP[i].dir) > InpMaxPerCcy || MathAbs(ex[q] - gP[i].dir) > InpMaxPerCcy) continue;  // spread the risk
      gP[i].focus = true; want--;
      ex[b] += gP[i].dir; ex[q] -= gP[i].dir;
     }
  }

//+------------------------------------------------------------------+
//| positions                                                        |
//+------------------------------------------------------------------+
int OpenOn(const string sym)   // +1 buy open, -1 sell open, 0 none
  {
   for(int i = PositionsTotal() - 1; i >= 0; i--)
     {
      if(PositionGetSymbol(i) != sym) continue;
      if(PositionGetInteger(POSITION_MAGIC) != InpMagic) continue;
      return PositionGetInteger(POSITION_TYPE) == POSITION_TYPE_BUY ? 1 : -1;
     }
   return 0;
  }
int OpenCount()
  {
   int c = 0;
   for(int i = PositionsTotal() - 1; i >= 0; i--)
      if(PositionGetTicket(i) > 0 && PositionGetInteger(POSITION_MAGIC) == InpMagic) c++;
   return c;
  }
// ",EURUSD,GBPJPY," = pairs this EA opened a trade on today
string TradedTodaySet()
  {
   string out = ",";
   datetime from = (datetime)(DayKey(TimeCurrent()) * 86400 + InpDayResetHour * 3600);
   if(!HistorySelect(from, TimeCurrent() + 60)) return out;
   for(int i = HistoryDealsTotal() - 1; i >= 0; i--)
     {
      ulong t = HistoryDealGetTicket(i);
      if(HistoryDealGetInteger(t, DEAL_MAGIC) != InpMagic) continue;
      if(HistoryDealGetInteger(t, DEAL_ENTRY) != DEAL_ENTRY_IN) continue;
      string sy = HistoryDealGetString(t, DEAL_SYMBOL);
      if(StringFind(out, "," + sy + ",") < 0) out += sy + ",";
     }
   return out;
  }
// money lost if every open trade of this EA hits its stop
double OpenRiskMoney()
  {
   double sum = 0;
   for(int i = PositionsTotal() - 1; i >= 0; i--)
     {
      ulong t = PositionGetTicket(i);
      if(t == 0 || PositionGetInteger(POSITION_MAGIC) != InpMagic) continue;
      string s = PositionGetString(POSITION_SYMBOL);
      double op = PositionGetDouble(POSITION_PRICE_OPEN), sl = PositionGetDouble(POSITION_SL), v = PositionGetDouble(POSITION_VOLUME);
      if(sl <= 0) continue;
      bool buy = PositionGetInteger(POSITION_TYPE) == POSITION_TYPE_BUY;
      double p = 0;
      if(OrderCalcProfit(buy ? ORDER_TYPE_BUY : ORDER_TYPE_SELL, s, v, op, sl, p) && p < 0) sum += -p;
     }
   return sum;
  }
// would a new trade push one currency past InpMaxPerCcy trades in the same direction?
bool TooMuchCcy(const SPair &p)
  {
   int ex[8]; ArrayInitialize(ex, 0);
   for(int i = PositionsTotal() - 1; i >= 0; i--)
     {
      ulong t = PositionGetTicket(i);
      if(t == 0 || PositionGetInteger(POSITION_MAGIC) != InpMagic) continue;
      string s = PositionGetString(POSITION_SYMBOL);
      int d = PositionGetInteger(POSITION_TYPE) == POSITION_TYPE_BUY ? 1 : -1;
      int b = Ci(SymbolInfoString(s, SYMBOL_CURRENCY_BASE)), q = Ci(SymbolInfoString(s, SYMBOL_CURRENCY_PROFIT));
      if(b >= 0) ex[b] += d;
      if(q >= 0) ex[q] -= d;
     }
   int b = Ci(p.base), q = Ci(p.quote);
   return MathAbs(ex[b] + p.dir) > InpMaxPerCcy || MathAbs(ex[q] - p.dir) > InpMaxPerCcy;
  }

void CloseAll(const string why)
  {
   for(int i = PositionsTotal() - 1; i >= 0; i--)
     {
      ulong t = PositionGetTicket(i);
      if(t == 0 || PositionGetInteger(POSITION_MAGIC) != InpMagic) continue;
      trade.PositionClose(t);
     }
   Note("closed all trades: " + why);
  }
void CloseSymbol(const string sym, const string why)
  {
   for(int i = PositionsTotal() - 1; i >= 0; i--)
     {
      ulong t = PositionGetTicket(i);
      if(t == 0 || PositionGetInteger(POSITION_MAGIC) != InpMagic || PositionGetString(POSITION_SYMBOL) != sym) continue;
      trade.PositionClose(t);
      Note(sym + " closed: " + why);
     }
  }
void ManageBreakeven()
  {
   if(InpBreakevenR <= 0) return;
   for(int i = PositionsTotal() - 1; i >= 0; i--)
     {
      ulong t = PositionGetTicket(i);
      if(t == 0 || PositionGetInteger(POSITION_MAGIC) != InpMagic) continue;
      string s = PositionGetString(POSITION_SYMBOL);
      double op = PositionGetDouble(POSITION_PRICE_OPEN), sl = PositionGetDouble(POSITION_SL), tp = PositionGetDouble(POSITION_TP);
      if(sl <= 0) continue;
      bool buy = PositionGetInteger(POSITION_TYPE) == POSITION_TYPE_BUY;
      if((buy && sl >= op) || (!buy && sl <= op)) continue;           // already at entry or better
      double r = MathAbs(op - sl);
      double px = buy ? SymbolInfoDouble(s, SYMBOL_BID) : SymbolInfoDouble(s, SYMBOL_ASK);
      double gain = buy ? px - op : op - px;
      if(gain >= InpBreakevenR * r)
        {
         double pt = SymbolInfoDouble(s, SYMBOL_POINT);
         double nsl = NormalizeDouble(buy ? op + pt : op - pt, (int)SymbolInfoInteger(s, SYMBOL_DIGITS));
         if(trade.PositionModify(t, nsl, tp)) Note(s + " stop moved to entry");
        }
     }
  }

// at InpRR (2R): close InpPartialPct (90%) and let the rest run to InpTPFinal (4R).
// the stop stays at entry (breakeven) until price is InpLockPips past the 2R level, then it moves to 2R.
void ManageRunner()
  {
   if(InpPartialPct <= 0) return;
   for(int i = PositionsTotal() - 1; i >= 0; i--)
     {
      ulong t = PositionGetTicket(i);
      if(t == 0 || PositionGetInteger(POSITION_MAGIC) != InpMagic) continue;
      string s = PositionGetString(POSITION_SYMBOL);
      string id = IntegerToString(PositionGetInteger(POSITION_IDENTIFIER));
      double op = PositionGetDouble(POSITION_PRICE_OPEN), sl = PositionGetDouble(POSITION_SL), tp = PositionGetDouble(POSITION_TP);
      double vol = PositionGetDouble(POSITION_VOLUME);
      bool buy = PositionGetInteger(POSITION_TYPE) == POSITION_TYPE_BUY;
      double r0 = GVg("r" + id, 0);
      if(r0 <= 0 && tp > 0 && InpTPFinal > 0) r0 = MathAbs(tp - op) / InpTPFinal;   // fallback after a restart
      if(r0 <= 0) continue;
      int dg = (int)SymbolInfoInteger(s, SYMBOL_DIGITS);
      double pt = SymbolInfoDouble(s, SYMBOL_POINT);
      double px = buy ? SymbolInfoDouble(s, SYMBOL_BID) : SymbolInfoDouble(s, SYMBOL_ASK);
      double gain = buy ? px - op : op - px;
      double lvl = buy ? op + InpRR * r0 : op - InpRR * r0;
      if(GVg("pd" + id, 0) == 0)
        {
         if(gain < InpRR * r0) continue;
         double step = SymbolInfoDouble(s, SYMBOL_VOLUME_STEP), vmin = SymbolInfoDouble(s, SYMBOL_VOLUME_MIN);
         double cut = MathFloor(vol * InpPartialPct / 100.0 / step + 1e-9) * step;
         if(cut < vmin || vol - cut < vmin - 1e-9)
           {
            // too small to split: take the whole trade at the partial R, as before
            if(trade.PositionClose(t)) Note(s + " closed at " + DoubleToString(InpRR, 1) + "R (lot too small to split)");
            continue;
           }
         if(trade.PositionClosePartial(t, cut))
           {
            GVs("pd" + id, 1);
            Note(s + " " + DoubleToString(InpPartialPct, 0) + "% closed at " + DoubleToString(InpRR, 1) + "R, runner aims for " + DoubleToString(InpTPFinal, 1) + "R");
           }
         continue;
        }
      bool locked = buy ? (sl >= lvl - pt) : (sl > 0 && sl <= lvl + pt);
      if(locked) continue;
      if(gain >= InpRR * r0 + InpLockPips * PipSize(s))
        {
         double nsl = NormalizeDouble(lvl, dg);
         if(trade.PositionModify(t, nsl, tp)) Note(s + " runner: stop moved to the " + DoubleToString(InpRR, 1) + "R level");
        }
     }
  }

//+------------------------------------------------------------------+
//| week move used up: lock a pair until next week                   |
//|  EA lock  : the pair already moved InpLockADR average days in    |
//|             the plan direction since this week's open (half risk |
//|             from InpSlowADR), or lost InpLossLock times in a row |
//|  Tide lock: the plan file has pause=PAIR                         |
//|  A lock never opens the other direction. Open trades keep their  |
//|  own stop and target. Locks last until the new week starts.      |
//+------------------------------------------------------------------+
string PairKey(const SPair &p) { return p.base + p.quote; }

// how far the pair has moved this week in the plan direction, in average daily ranges (-1 = no data)
double WeekMoveADR(const string sym, const int dir)
  {
   int nd = MathMax(5, InpADRDays);
   double hi[], lo[];
   if(CopyHigh(sym, PERIOD_D1, 1, nd, hi) < nd || CopyLow(sym, PERIOD_D1, 1, nd, lo) < nd) return -1;
   double adr = 0;
   for(int i = 0; i < nd; i++) adr += hi[i] - lo[i];
   adr /= nd;
   double wo = iOpen(sym, PERIOD_W1, 0), wh = iHigh(sym, PERIOD_W1, 0), wl = iLow(sym, PERIOD_W1, 0);
   if(adr <= 0 || wo <= 0 || wh <= 0 || wl <= 0) return -1;
   // the furthest point reached this week counts: a move that went 2.5 days and came back is still used up
   return dir > 0 ? (wh - wo) / adr : (wo - wl) / adr;
  }

// losses in a row on this pair this week (the newest trades decide; a winner resets the count)
int LossStreak(const string sym)
  {
   datetime from = iTime(sym, PERIOD_W1, 0);
   if(from == 0 || !HistorySelect(from, TimeCurrent() + 60)) return 0;
   int streak = 0;
   int n = HistoryDealsTotal();
   for(int i = 0; i < n; i++)
     {
      ulong t = HistoryDealGetTicket(i);
      if(t == 0 || HistoryDealGetInteger(t, DEAL_MAGIC) != InpMagic || HistoryDealGetString(t, DEAL_SYMBOL) != sym) continue;
      long en = HistoryDealGetInteger(t, DEAL_ENTRY);
      if(en != DEAL_ENTRY_OUT && en != DEAL_ENTRY_OUT_BY) continue;
      double pr = HistoryDealGetDouble(t, DEAL_PROFIT);     // before costs, so a breakeven exit is not a loss
      if(pr < 0) streak++;
      else if(pr > 0) streak = 0;
     }
   return streak;
  }

bool LockCodeActive(const int code)
  {
   if(InpExhaust == EX_EA)   return code == 1 || code == 2;
   if(InpExhaust == EX_TIDE) return code == 3;
   return false;
  }

string PauseReason(const string key)
  {
   for(int w = 0; w < ArraySize(gPauseWhy); w++)
      if(StringFind(gPauseWhy[w], key + "|") == 0) return StringSubstr(gPauseWhy[w], 7);
   return "";
  }

string LockText(const SPair &p, const int code)
  {
   string key = PairKey(p);
   if(code == 1) return "week move used (" + DoubleToString(GVg("lv_" + key, 0), 1) + " avg days)";
   if(code == 2) return IntegerToString((int)GVg("lv_" + key, 0)) + " losses in a row this week";
   if(code == 3) return "Tide Monitor: week move done";
   return "";
  }

void LogLock(const SPair &p, const int code, const double val, const string extra)
  {
   bool isNew = !FileIsExist("TideEA_locks.csv", FILE_COMMON);
   int h = FileOpen("TideEA_locks.csv", FILE_READ | FILE_WRITE | FILE_CSV | FILE_COMMON | FILE_ANSI, ',');
   if(h == INVALID_HANDLE) return;
   FileSeek(h, 0, SEEK_END);
   if(isNew) FileWrite(h, "time", "account", "symbol", "plan_dir", "mode", "reason", "value", "price", "detail", "plan_utc");
   string why = code == 1 ? "week move used" : (code == 2 ? "losses in a row" : "tide pause");
   FileWrite(h, TimeToString(TimeCurrent()), AccountInfoInteger(ACCOUNT_LOGIN), p.sym, DirTxt(p.dir), EnumToString(InpExhaust), why,
             DoubleToString(val, 2), DoubleToString(SymbolInfoDouble(p.sym, SYMBOL_BID), (int)SymbolInfoInteger(p.sym, SYMBOL_DIGITS)),
             extra, TimeToString(gGenUTC));
   FileClose(h);
  }

void LockPair(SPair &p, const int code, const double val, const string extra)
  {
   string key = PairKey(p);
   GVs("lk_" + key, (double)WeekKey(TimeCurrent()));
   GVs("lr_" + key, code);
   GVs("lv_" + key, val);
   p.lockWhy = LockText(p, code);
   Note(p.sym + " locked for the week: " + p.lockWhy + (extra != "" ? " - " + extra : ""));
   LogLock(p, code, val, extra);
  }

// refresh one pair's lock; returns true if it is locked this week
bool CheckPairLock(const int i)
  {
   gP[i].lockWhy = "";
   if(InpExhaust == EX_OFF) return false;
   string key = PairKey(gP[i]);
   long wk = WeekKey(TimeCurrent());
   int code = (int)GVg("lr_" + key, 0);
   if((long)GVg("lk_" + key, -1) == wk && LockCodeActive(code))
     {
      gP[i].lockWhy = LockText(gP[i], code);
      if(InpExhaust == EX_EA && gP[i].dir != 0) gP[i].move = WeekMoveADR(gP[i].sym, gP[i].dir);
      return true;
     }
   if(InpExhaust == EX_TIDE)
     {
      if(StringFind(gPause, "," + key + ",") >= 0) { LockPair(gP[i], 3, 0, PauseReason(key)); return true; }
      return false;
     }
   // EA lock
   if(gP[i].dir == 0) { gP[i].move = 0; return false; }
   double mv = WeekMoveADR(gP[i].sym, gP[i].dir);
   gP[i].move = mv;
   if(InpLockADR > 0 && mv >= InpLockADR) { LockPair(gP[i], 1, mv, ""); return true; }
   if(InpLossLock > 0)
     {
      int ls = LossStreak(gP[i].sym);
      if(ls >= InpLossLock) { LockPair(gP[i], 2, ls, ""); return true; }
     }
   return false;
  }

void CheckLocks()
  {
   if(TimeCurrent() < gNextLockChk) return;
   gNextLockChk = TimeCurrent() + 60;
   for(int i = 0; i < ArraySize(gP); i++) CheckPairLock(i);
  }

//+------------------------------------------------------------------+
//| time filters                                                     |
//+------------------------------------------------------------------+
bool InSession(const string c, const int h)
  {
   if(c == "JPY" || c == "AUD" || c == "NZD") return h >= 0 && h < 9;     // Tokyo
   if(c == "EUR" || c == "GBP" || c == "CHF") return h >= 7 && h < 16;    // London
   if(c == "USD" || c == "CAD") return h >= 12 && h < 21;                 // New York
   return false;
  }
bool SessionOK(const SPair &p)
  {
   if(!InpUseSessions) return true;
   MqlDateTime u; TimeToStruct(UtcNow(), u);
   return InSession(p.base, u.hour) || InSession(p.quote, u.hour);
  }
string BlockedBy(const SPair &p)
  {
   datetime u = UtcNow();
   string mh = MarketHoliday();
   if(mh != "") return mh + " (thin market)";
   if(ThanksFriday() && (p.base == "USD" || p.quote == "USD")) return "day after Thanksgiving (thin USD)";
   if(StringFind(gHolCcy, "," + p.base + ",") >= 0)  return p.base + " bank holiday";
   if(StringFind(gHolCcy, "," + p.quote + ",") >= 0) return p.quote + " bank holiday";
   for(int b = 0; b < ArraySize(gBlk); b++)
      if(u >= gBlk[b].from && u <= gBlk[b].to && (gBlk[b].ccy == p.base || gBlk[b].ccy == p.quote || gBlk[b].ccy == "ALL"))
         return gBlk[b].txt == "" ? gBlk[b].ccy + " event" : gBlk[b].txt;
   if(StringFind(gNewsCcy, "," + p.base + ",") >= 0 || StringFind(gNewsCcy, "," + p.quote + ",") >= 0) return "calendar news";
   return "";
  }
void RefreshCalendar()
  {
   if(!InpUseCalendar || Tester() || TimeCurrent() < gNextCal) return;
   gNextCal = TimeCurrent() + 60;
   gNewsCcy = ",";
   datetime now = TimeTradeServer();
   for(int c = 0; c < 8; c++)
     {
      MqlCalendarValue v[];
      if(CalendarValueHistory(v, now - InpNewsMinutes * 60, now + InpNewsMinutes * 60, NULL, CCY[c]) <= 0) continue;
      for(int j = 0; j < ArraySize(v); j++)
        {
         MqlCalendarEvent e;
         if(CalendarEventById(v[j].event_id, e) && e.importance == CALENDAR_IMPORTANCE_HIGH) { gNewsCcy += CCY[c] + ","; break; }
        }
     }
  }
// --- thin-market days: no real liquidity, so signals are mostly noise (false breaks, stop sweeps)
datetime EasterSunday(const int y)
  {
   int a = y % 19, b = y / 100, c = y % 100, d = b / 4, e = b % 4, f = (b + 8) / 25, g = (b - f + 1) / 3;
   int h = (19 * a + b - d - g + 15) % 30, i = c / 4, k = c % 4, l = (32 + 2 * e + 2 * i - h - k) % 7;
   int m = (a + 11 * h + 22 * l) / 451, mon = (h + l - 7 * m + 114) / 31, day = ((h + l - 7 * m + 114) % 31) + 1;
   return StringToTime(StringFormat("%04d.%02d.%02d", y, mon, day));
  }
string MarketHoliday()
  {
   if(!InpEaster) return "";
   datetime u = UtcNow(), d0 = u - (u % 86400);
   MqlDateTime t; TimeToStruct(u, t);
   datetime es = EasterSunday(t.year);
   if(d0 == es - 2 * 86400) return "Good Friday";
   if(d0 == es + 86400)     return "Easter Monday";
   return "";
  }
bool ThanksFriday()
  {
   if(!InpThanks) return false;
   MqlDateTime t; TimeToStruct(UtcNow(), t);
   return t.mon == 11 && t.day_of_week == 5 && t.day >= 23 && t.day <= 29;   // day after the 4th Thursday
  }
void RefreshHolidays()
  {
   if(!InpBankHol || Tester() || TimeCurrent() < gNextHol) return;
   gNextHol = TimeCurrent() + 3600;
   gHolCcy = ","; gHolTxt = "";
   datetime s = TimeTradeServer(), d0 = s - (s % 86400);
   for(int c = 0; c < 8; c++)
     {
      MqlCalendarValue v[];
      if(CalendarValueHistory(v, d0, d0 + 86399, NULL, CCY[c]) <= 0) continue;
      for(int j = 0; j < ArraySize(v); j++)
        {
         MqlCalendarEvent e; MqlCalendarCountry k;
         if(!CalendarEventById(v[j].event_id, e) || e.type != CALENDAR_TYPE_HOLIDAY) continue;
         if(!CalendarCountryById(e.country_id, k)) continue;
         // EUR: count only euro-area-wide days and Germany/France, not every member's local holiday
         if(CCY[c] == "EUR" && k.code != "EU" && k.code != "DE" && k.code != "FR") continue;
         gHolCcy += CCY[c] + ",";
         gHolTxt += (gHolTxt == "" ? "" : ", ") + CCY[c] + " " + e.name;
         break;
        }
     }
  }
// when did this pair join the All 3 agree tab this week? (first plan of the week counts as Monday)
void TrackJoin(const int i)
  {
   string k = gP[i].sym;
   int sL = Sgn(gP[i].L);
   bool in3 = (sL != 0 && Sgn(gP[i].M) == sL && Sgn(gP[i].W) == sL);
   long wk = WeekKey(TimeCurrent());
   if(!in3) { if(GlobalVariableCheck(GP + "jw" + k)) { GlobalVariableDel(GP + "jw" + k); GlobalVariableDel(GP + "j" + k); } return; }
   if((long)GVg("jw" + k, -1) != wk) { GVs("jw" + k, (double)wk); GVs("j" + k, (double)UtcNow()); }
  }
datetime JoinedAt(const string sym) { return (datetime)(long)GVg("j" + sym, 0); }

// fake-outs this week: BOS/CHoCH signals in the tide direction (traded or not) that hit their stop before 2R.
// counted by the shadow log, kept in global variables so a restart does not forget them.
int FakeCount(const string sym)
  {
   if((long)GVg("fkw" + sym, -1) != WeekKey(TimeCurrent())) return 0;
   return (int)GVg("fk" + sym, 0);
  }
void FakeAdd(const string sym, const datetime t)
  {
   long wk = WeekKey(t);
   if(wk != WeekKey(TimeCurrent())) return;                         // an old week's record resolving late
   if((long)GVg("fkw" + sym, -1) != wk) { GVs("fkw" + sym, (double)wk); GVs("fk" + sym, 0); }
   GVs("fk" + sym, GVg("fk" + sym, 0) + 1);
  }

// the real move mostly comes Tue-Thu; a pair that only joined All 3 agree on Thu/Fri can still move Thu/Fri
string DayGate(const int i)
  {
   if(!InpDayGate || InpDirSource != DIR_PLAN) return "";
   MqlDateTime u; TimeToStruct(UtcNow(), u);
   MqlDateTime j; TimeToStruct(JoinedAt(gP[i].sym), j);
   bool joinedToday = JoinedAt(gP[i].sym) > 0 && j.day_of_week == u.day_of_week && UtcNow() - JoinedAt(gP[i].sym) < 86400;
   if(u.day_of_week == 1) return (InpMonNew && joinedToday) ? "" : "no Monday entries (fake-out day)";
   if(u.day_of_week >= 2 && u.day_of_week <= 4) return "";
   if(u.day_of_week == 5)
     {
      bool lateJoin = JoinedAt(gP[i].sym) > 0 && (j.day_of_week == 4 || j.day_of_week == 5) && UtcNow() - JoinedAt(gP[i].sym) < 2 * 86400;
      return lateJoin ? "" : "Friday: only pairs new on Thu/Fri";
     }
   return "weekend";
  }

bool FridayLate()
  {
   MqlDateTime u; TimeToStruct(UtcNow(), u);
   return u.day_of_week == 5 && u.hour >= 18;
  }
// festive weeks: Christmas Eve to New Year. Banks are closed or half-staffed, liquidity is thin,
// spreads widen and price can gap on small orders, so the tide's big players are mostly away.
bool HolidayPause()
  {
   if(!InpHoliday) return false;
   MqlDateTime u; TimeToStruct(UtcNow(), u);
   return (u.mon == 12 && u.day >= InpHolFromDec) || (u.mon == 1 && u.day <= InpHolToJan);
  }
bool HolidayClose()
  {
   if(!InpHoliday || !InpHolClose) return false;
   MqlDateTime u; TimeToStruct(UtcNow(), u);
   if(u.mon != 12 || (u.day != 24 && u.day != 31 && u.day != 23 && u.day != 30)) return false;
   // Dec 24 / Dec 31 from the close hour; if they fall on a weekend, the Friday before (Dec 23 / Dec 30 only when Friday)
   if(u.day == 24 || u.day == 31) return u.hour >= InpHolCloseHour;
   return u.day_of_week == 5 && u.hour >= InpHolCloseHour;
  }
bool WeekendClose()
  {
   MqlDateTime u; TimeToStruct(UtcNow(), u);
   return u.day_of_week == 5 && u.hour >= 20;
  }

//+------------------------------------------------------------------+
//| structure engine (closed bars only)                              |
//+------------------------------------------------------------------+
// type: 1 = BOS, 2 = CHoCH, 3 = pullback.  stopPrice = protective swing.
bool Signal(const string sym, const int dir, int &type, double &stopPrice, double &atr)
  {
   int N = 300, n = InpSwingBars;
   double hi[], lo[], cl[], op[];
   if(CopyHigh(sym, InpEntryTF, 1, N, hi) < N || CopyLow(sym, InpEntryTF, 1, N, lo) < N ||
      CopyClose(sym, InpEntryTF, 1, N, cl) < N || CopyOpen(sym, InpEntryTF, 1, N, op) < N) return false;
   // ATR(14) and EMA(20) on the same closed bars
   atr = 0;
   for(int i = N - 14; i < N; i++) atr += MathMax(hi[i], cl[i - 1]) - MathMin(lo[i], cl[i - 1]);
   atr /= 14.0;
   double ema[]; ArrayResize(ema, N); ema[0] = cl[0];
   double k = 2.0 / 21.0;
   for(int i = 1; i < N; i++) ema[i] = cl[i] * k + ema[i - 1] * (1 - k);

   int trend = 0;
   double shP = 0, slP = 0; int shI = -1, slI = -1; bool shUsed = true, slUsed = true;
   int lastType = 0, lastDir = 0; double lastStop = 0;
   for(int j = 2 * n; j < N; j++)
     {
      // swing at j-n is confirmed once bar j has closed
      int s = j - n; bool isH = true, isL = true;
      for(int m = 1; m <= n; m++)
        {
         if(hi[s] <= hi[s - m] || hi[s] <= hi[s + m]) isH = false;
         if(lo[s] >= lo[s - m] || lo[s] >= lo[s + m]) isL = false;
        }
      if(isH) { shP = hi[s]; shI = s; shUsed = false; }
      if(isL) { slP = lo[s]; slI = s; slUsed = false; }
      int evt = 0, edir = 0; double est = 0;
      if(!shUsed && shI >= 0 && cl[j] > shP)
        {
         evt = (trend == -1) ? 2 : 1; edir = 1; shUsed = true; trend = 1;
         est = lo[shI]; for(int m = shI; m <= j; m++) est = MathMin(est, lo[m]);
        }
      else if(!slUsed && slI >= 0 && cl[j] < slP)
        {
         evt = (trend == 1) ? 2 : 1; edir = -1; slUsed = true; trend = -1;
         est = hi[slI]; for(int m = slI; m <= j; m++) est = MathMax(est, hi[m]);
        }
      if(j == N - 1) { lastType = evt; lastDir = edir; lastStop = est; }
     }
   int jl = N - 1;
   type = 0;
   if(lastType > 0 && lastDir == dir) { type = lastType; stopPrice = lastStop; }
   else if(trend == dir)
     {
      // pullback: the bar dipped through the 20 EMA and closed back on the trend side
      bool pb = (dir > 0) ? (lo[jl] <= ema[jl] && cl[jl] > ema[jl] && cl[jl] > op[jl])
                          : (hi[jl] >= ema[jl] && cl[jl] < ema[jl] && cl[jl] < op[jl]);
      if(pb)
        {
         type = 3; stopPrice = (dir > 0) ? lo[jl] : hi[jl];
         for(int m = jl - 4; m <= jl; m++) stopPrice = (dir > 0) ? MathMin(stopPrice, lo[m]) : MathMax(stopPrice, hi[m]);
        }
     }
   return type > 0;
  }

bool TriggerAllowed(const int type, const int tier)
  {
   if(tier == 1 && type == 1) return false;                // pullback day: no BOS chasing
   if(InpTrigger == TRG_ANY) return true;
   if(InpTrigger == TRG_CHOCH) return type == 2;
   if(InpTrigger == TRG_BOS) return type == 1;
   return type == 3;
  }
string TrigName() { return InpTrigger == TRG_CHOCH ? "a CHoCH" : (InpTrigger == TRG_BOS ? "a BOS" : (InpTrigger == TRG_PULLBACK ? "a pullback" : "any trigger")); }
string TypeTxt(const int t) { return t == 1 ? "BOS" : (t == 2 ? "CHoCH" : "Pullback"); }

//+------------------------------------------------------------------+
//| entry                                                            |
//+------------------------------------------------------------------+
double RiskPct(const int tier)
  {
   if(R.personal) return tier == 2 ? InpRiskFullPers : InpRiskPullPers;
   return tier == 2 ? InpRiskFullProp : InpRiskPullProp;
  }

void TryEntry(SPair &p, const int type, double stopPrice, const double atr)
  {
   string sym = p.sym; int dir = p.dir;
   int dg = (int)SymbolInfoInteger(sym, SYMBOL_DIGITS);
   double ask = SymbolInfoDouble(sym, SYMBOL_ASK), bid = SymbolInfoDouble(sym, SYMBOL_BID);
   double entry = dir > 0 ? ask : bid;
   double sl = dir > 0 ? stopPrice - InpStopBufATR * atr : stopPrice + InpStopBufATR * atr;
   double dist = MathAbs(entry - sl);
   if((dir > 0 && sl >= entry) || (dir < 0 && sl <= entry)) { p.note = TypeTxt(type) + " skipped: price already past the stop"; return; }
   if(dist < InpMinStopATR * atr) { dist = InpMinStopATR * atr; sl = dir > 0 ? entry - dist : entry + dist; }
   if(dist > InpMaxStopATR * atr) { p.note = TypeTxt(type) + " skipped: stop too wide"; Note(sym + " " + p.note); return; }
   if((ask - bid) > dist * InpMaxSpreadPct / 100.0) { p.note = TypeTxt(type) + " skipped: spread too wide"; Note(sym + " " + p.note); return; }
   double tpR = (InpPartialPct > 0 && InpTPFinal > InpRR) ? InpTPFinal : InpRR;  // runner TP, or the old single TP
   double tp = dir > 0 ? entry + tpR * dist : entry - tpR * dist;
   sl = NormalizeDouble(sl, dg); tp = NormalizeDouble(tp, dg);

   // risk: tier %, cut to the room left before the nearest limit
   double riskMoney = AccountInfoDouble(ACCOUNT_BALANCE) * RiskPct(p.tier) / 100.0;
   bool slow = (InpExhaust == EX_EA && InpSlowADR > 0 && p.move >= InpSlowADR);
   if(slow) riskMoney *= 0.5;                                        // most of the week's move is behind us
   string which; double room = RoomMoney(which) - OpenRiskMoney();
   if(room < riskMoney)
     {
      if(room < riskMoney * 0.4) { p.note = "skipped: too close to the " + which + " limit"; Note(sym + " " + p.note); return; }
      riskMoney = room;
     }
   double lossPerLot = 0;
   if(!OrderCalcProfit(dir > 0 ? ORDER_TYPE_BUY : ORDER_TYPE_SELL, sym, 1.0, entry, sl, lossPerLot) || lossPerLot >= 0) return;
   lossPerLot = -lossPerLot;
   double step = SymbolInfoDouble(sym, SYMBOL_VOLUME_STEP), vmin = SymbolInfoDouble(sym, SYMBOL_VOLUME_MIN), vmax = SymbolInfoDouble(sym, SYMBOL_VOLUME_MAX);
   double lots = MathFloor(riskMoney / lossPerLot / step) * step;
   if(lots < vmin) { p.note = "skipped: smallest lot would risk too much"; Note(sym + " " + p.note); return; }
   lots = MathMin(lots, vmax);

   string cmt = "Tide " + (p.tier == 2 ? "F " : "P ") + TypeTxt(type) + (slow ? " half" : "");
   bool ok = dir > 0 ? trade.Buy(lots, sym, 0, sl, tp, cmt) : trade.Sell(lots, sym, 0, sl, tp, cmt);
   if(ok)
     {
      p.note = DirTxt(dir) + " " + DoubleToString(lots, 2) + " lots (" + TypeTxt(type) + ", " + TierTxt(p.tier) + (slow ? ", half risk" : "") + ")";
      Note(sym + " " + p.note);
      LogTrade(p, type, lots, entry, sl, tp, riskMoney);
      GVs("r" + IntegerToString((long)trade.ResultOrder()), dist);   // 1R in price, for the partial and the runner
     }
   else Note(sym + " order failed: " + trade.ResultRetcodeDescription());
  }

void LogTrade(const SPair &p, const int type, const double lots, const double e, const double sl, const double tp, const double risk)
  {
   bool isNew = !FileIsExist("TideEA_log.csv", FILE_COMMON);
   int h = FileOpen("TideEA_log.csv", FILE_READ | FILE_WRITE | FILE_CSV | FILE_COMMON | FILE_ANSI, ',');
   if(h == INVALID_HANDLE) return;
   FileSeek(h, 0, SEEK_END);
   if(isNew) FileWrite(h, "time", "account", "profile", "symbol", "dir", "tier", "trigger", "tide", "month", "week", "lots", "entry", "sl", "tp", "risk_money", "plan_utc", "source");
   FileWrite(h, TimeToString(TimeCurrent()), AccountInfoInteger(ACCOUNT_LOGIN), R.name, p.sym, DirTxt(p.dir), TierTxt(p.tier), TypeTxt(type),
             p.L, p.M, p.W, DoubleToString(lots, 2), DoubleToString(e, 5), DoubleToString(sl, 5), DoubleToString(tp, 5),
             DoubleToString(risk, 2), TimeToString(gGenUTC), EnumToString(InpDirSource));
   FileClose(h);
  }

//+------------------------------------------------------------------+
//| main loop                                                        |
//+------------------------------------------------------------------+
string gLock = "";

bool Guard()
  {
   UpdateRefs();
   long dk = DayKey(TimeCurrent()), wk = WeekKey(TimeCurrent());
   if(GVg("done", 0) > 0) { gLock = "profit target reached - trading stopped"; return false; }
   if(GVg("lockmax", 0) > 0) { gLock = "max loss limit reached - trading stopped"; return false; }
   if((long)GVg("lockday", -1) == dk) { gLock = "daily limit reached - back tomorrow"; return false; }
   if((long)GVg("lockweek", -1) == wk) { gLock = "weekly limit reached - back next week"; return false; }
   gLock = "";
   if(TargetHit()) { CloseAll("profit target reached"); GVs("done", 1); gLock = "profit target reached"; return false; }
   string which; double room = RoomMoney(which);
   if(room <= 0)
     {
      CloseAll(which + " limit (with buffer) reached");
      if(which == "daily") GVs("lockday", (double)dk);
      else if(which == "weekly") GVs("lockweek", (double)wk);
      else GVs("lockmax", 1);
      return false;
     }
   if(R.weekendFlat && WeekendClose() && OpenCount() > 0) CloseAll("weekend rule");
   if(HolidayClose() && OpenCount() > 0) CloseAll("festive close: market shuts for Christmas / New Year");
   return true;
  }

void Work()
  {
   if(!Guard()) return;
   ManageBreakeven();
   ManageRunner();
   if(!Tester() && TimeLocal() - gLastPoll >= 600) Poll();
   if(!PlanValid()) return;
   RefreshCalendar();
   RefreshHolidays();
   EvaluatePairs();

   for(int i = 0; i < ArraySize(gP); i++)
     {
      int open = OpenOn(gP[i].sym);
      if(open != 0 && InpCloseOnFlip && InpDirSource == DIR_PLAN && gP[i].dir != 0 && open != gP[i].dir) CloseSymbol(gP[i].sym, "plan direction changed");
     }

   for(int i = 0; i < ArraySize(gP); i++)
     {
      datetime bt = iTime(gP[i].sym, InpEntryTF, 0);
      if(bt == 0 || bt == gP[i].lastBar) continue;      // act once per new closed bar
      gP[i].lastBar = bt;
      gP[i].nb = true;
      if(!gP[i].focus || gP[i].dir == 0 || gP[i].tier == 0) continue;
      if(OpenOn(gP[i].sym) != 0) continue;              // one trade per pair, never both directions
      if(CheckPairLock(i)) { gP[i].note = "locked for the week: " + gP[i].lockWhy; continue; }
      int maxOpen = R.personal ? InpMaxOpenPers : InpMaxOpen;
      if(maxOpen > 0 && OpenCount() >= maxOpen) { gP[i].note = "max open trades"; continue; }
      if(!R.personal && TooMuchCcy(gP[i])) { gP[i].note = "already enough trades on " + gP[i].base + "/" + gP[i].quote; continue; }
      if(FridayLate()) { gP[i].note = "no new trades late Friday"; continue; }
      if(HolidayPause()) { gP[i].note = "festive pause: no new trades"; continue; }
      string dgw = DayGate(i);
      if(dgw != "") { gP[i].note = dgw; continue; }
      if(InpMaxFakes > 0 && FakeCount(gP[i].sym) >= InpMaxFakes) { gP[i].note = IntegerToString(FakeCount(gP[i].sym)) + " fake-outs this week: done with this pair"; continue; }
      if(!SessionOK(gP[i])) { gP[i].note = "outside its sessions"; continue; }
      string blk = BlockedBy(gP[i]);
      if(blk != "") { gP[i].note = "blocked: " + blk; continue; }
      int type; double stp, atr;
      if(!Signal(gP[i].sym, gP[i].dir, type, stp, atr)) { gP[i].note = "waiting for " + (gP[i].tier == 2 ? TrigName() : "a CHoCH or pullback"); continue; }
      if(!TriggerAllowed(type, gP[i].tier)) { gP[i].note = TypeTxt(type) + " seen, not the chosen trigger"; continue; }
      TryEntry(gP[i], type, stp, atr);
     }

   // shadow log: every trigger on the All 3 agree pairs, traded or not, with its signs
   for(int i = 0; i < ArraySize(gP); i++)
      if(gP[i].nb) { gP[i].nb = false; ShadowAdd(i); }
   ShadowResolve();
   UploadLogs();
  }

//--- chart dashboard: shows exactly what came from the Tide Monitor, and the maths behind every pick
#define PNL "TideEA_"
int gRows = 0;

string Pad(string t, const int w) { while(StringLen(t) < w) t += " "; return t; }
string PadL(string t, const int w) { while(StringLen(t) < w) t = " " + t; return t; }
string Sg(const int v) { return v > 0 ? "+" + IntegerToString(v) : IntegerToString(v); }

void Row(const int r, const string t, const color c)
  {
   string n = PNL + "r" + IntegerToString(r);
   if(ObjectFind(0, n) < 0)
     {
      ObjectCreate(0, n, OBJ_LABEL, 0, 0, 0);
      ObjectSetInteger(0, n, OBJPROP_CORNER, CORNER_LEFT_UPPER);
      ObjectSetInteger(0, n, OBJPROP_XDISTANCE, 14);
      ObjectSetInteger(0, n, OBJPROP_YDISTANCE, 26 + r * 15);
      ObjectSetString(0, n, OBJPROP_FONT, "Consolas");
      ObjectSetInteger(0, n, OBJPROP_FONTSIZE, 9);
      ObjectSetInteger(0, n, OBJPROP_SELECTABLE, false);
      ObjectSetInteger(0, n, OBJPROP_HIDDEN, true);
     }
   ObjectSetString(0, n, OBJPROP_TEXT, StringSubstr(t, 0, 63));
   ObjectSetInteger(0, n, OBJPROP_COLOR, c);
  }

void Panel()
  {
   if(!InpShowPanel) return;
   color W = clrWhite, G = C'150,160,170', UP = C'90,200,255', DN = C'255,130,100', Y = C'255,210,90';
   int r = 0;
   string which; double room = RoomMoney(which);
   double size = Size();
   Row(r++, "TIDE EA  |  " + R.name, W);
   if(InpDirSource != DIR_PLAN) Row(r++, "TEST MODE: " + EnumToString(InpDirSource), Y);
   else
     {
      Row(r++, "Tide Monitor snapshot: " + (gAsOf == "" ? "(none yet)" : gAsOf), Y);
      Row(r++, "Plan valid to " + TimeToString(gValidUTC, TIME_DATE | TIME_MINUTES) + " UTC", PlanValid() ? G : DN);
      if(gNet != "") Row(r++, gNet, G);
     }
   Row(r++, "Room before " + which + " limit: " + DoubleToString(room / size * 100.0, 2) + "% of account", G);
   if(gLock != "") Row(r++, ">> " + gLock, DN);
   if(InpShadow) Row(r++, "Shadow log: following " + IntegerToString(ArraySize(gSh)) + ", recorded " + IntegerToString(gShDone) + (gLogNet != "" ? " | " + gLogNet : ""), G);
   if(InpDayGate) Row(r++, "Days: Tue-Thu; Fri only pairs new on Thu/Fri; no Monday", G);
   if(InpMaxFakes > 0) Row(r++, "Fake-out limit: a pair stops after " + IntegerToString(InpMaxFakes) + " fake-outs in a week", G);
   if(InpPartialPct > 0) Row(r++, "Exit: " + DoubleToString(InpPartialPct, 0) + "% at " + DoubleToString(InpRR, 1) + "R, rest to " + DoubleToString(InpTPFinal, 1) + "R, stop to " + DoubleToString(InpRR, 1) + "R +" + DoubleToString(InpLockPips, 0) + "p", G);
   if(HolidayPause()) Row(r++, ">> Festive pause: no new trades until Jan " + IntegerToString(InpHolToJan + 1), Y);
   else if(MarketHoliday() != "") Row(r++, ">> " + MarketHoliday() + ": thin market, no new trades", Y);
   if(ThanksFriday()) Row(r++, ">> Day after Thanksgiving: no new USD trades", Y);
   if(gHolTxt != "") Row(r++, StringSubstr("Bank holiday (pairs paused): " + gHolTxt, 0, 62), Y);
   if(InpExhaust == EX_EA)
      Row(r++, "Week lock: EA (half risk " + DoubleToString(InpSlowADR, 1) + ", lock " + DoubleToString(InpLockADR, 1) + " avg days" +
          (InpLossLock > 0 ? ", " + IntegerToString(InpLossLock) + " losses)" : ")"), G);
   else if(InpExhaust == EX_TIDE)
     {
      string pl = gPause; StringReplace(pl, ",", " "); StringTrimLeft(pl); StringTrimRight(pl);
      Row(r++, "Week lock: Tide Monitor pauses: " + (pl == "" ? "none" : pl), G);
     }
   else Row(r++, "Week lock: OFF", G);

   if(InpDirSource == DIR_PLAN && gGenUTC > 0)
     {
      Row(r++, "", W);
      Row(r++, "CCY   CB  INV TRADE = TIDE   MONTH  WEEK  CROWD", W);
      int ord[8]; for(int k = 0; k < 8; k++) ord[k] = k;          // strongest tide first, like the page's Tide board
      for(int a = 1; a < 8; a++) { int v = ord[a], z = a - 1; while(z >= 0 && gTide[ord[z]] < gTide[v]) { ord[z + 1] = ord[z]; z--; } ord[z + 1] = v; }
      for(int k = 0; k < 8; k++)
        {
         int c = ord[k];
         string parts = gCb[c] == 99 ? "  ?   ?    ? " : PadL(Sg(gCb[c]), 4) + PadL(Sg(gInv[c]), 5) + PadL(Sg(gTr[c]), 6);
         string line = Pad(CCY[c], 4) + parts + "  =" + PadL(Sg(gTide[c]), 5) + PadL(Sg(gMonth[c]), 8) + PadL(Sg(gWeek[c]), 6) + PadL(IntegerToString(gPct[c]), 7);
         Row(r++, line, gTide[c] > 0 ? UP : (gTide[c] < 0 ? DN : G));
        }
     }

   Row(r++, "", W);
   Row(r++, "PAIR     TIDE GAP          MONTH WEEK  PLAN", W);
   for(int i = 0; i < ArraySize(gP); i++)
     {
      if(!gP[i].focus) continue;
      int b = Ci(gP[i].base), q = Ci(gP[i].quote);
      string gap = InpDirSource == DIR_PLAN ? Sg(gTide[b]) + " - (" + Sg(gTide[q]) + ") = " + Sg(gP[i].L) : "test";
      string wm = (InpExhaust == EX_EA && gP[i].move > 0) ? " wk " + DoubleToString(gP[i].move, 1) : "";
      Row(r++, Pad(gP[i].sym, 9) + Pad(gap, 18) + PadL(Sg(gP[i].M), 5) + PadL(Sg(gP[i].W), 5) + "  " + DirTxt(gP[i].dir) + " " + TierTxt(gP[i].tier) + wm,
          gP[i].lockWhy != "" ? G : (gP[i].dir > 0 ? UP : DN));
      string msg = gP[i].lockWhy != "" ? "LOCKED for the week: " + gP[i].lockWhy : (gP[i].note != "" ? gP[i].note : gP[i].why);
      if(msg != "") Row(r++, "   " + msg, gP[i].lockWhy != "" ? Y : G);
     }
   // next no-trade window
   datetime u = UtcNow(); int nb = -1;
   for(int k = 0; k < ArraySize(gBlk); k++) if(gBlk[k].to >= u && (nb < 0 || gBlk[k].from < gBlk[nb].from)) nb = k;
   if(nb >= 0)
     {
      Row(r++, "", W);
      Row(r++, "Next block: " + gBlk[nb].ccy + " " + gBlk[nb].txt, Y);
      Row(r++, "   " + TimeToString(gBlk[nb].from, TIME_DATE | TIME_MINUTES) + " to " + TimeToString(gBlk[nb].to, TIME_MINUTES) + " UTC", G);
     }
   Row(r++, "", W);
   Row(r++, "Last: " + gLast, G);

   for(int k = r; k < gRows; k++) ObjectDelete(0, PNL + "r" + IntegerToString(k));
   gRows = r;
   ObjectSetInteger(0, PNL + "bg", OBJPROP_YSIZE, 36 + r * 15);
   ChartRedraw();
  }

void PanelBg()
  {
   if(!InpShowPanel) return;
   string n = PNL + "bg";       // created BEFORE the text, or MT5 draws it on top of the text
   ObjectCreate(0, n, OBJ_RECTANGLE_LABEL, 0, 0, 0);
   ObjectSetInteger(0, n, OBJPROP_CORNER, CORNER_LEFT_UPPER);
   ObjectSetInteger(0, n, OBJPROP_XDISTANCE, 4);
   ObjectSetInteger(0, n, OBJPROP_YDISTANCE, 18);
   ObjectSetInteger(0, n, OBJPROP_XSIZE, 470);
   ObjectSetInteger(0, n, OBJPROP_YSIZE, 300);
   ObjectSetInteger(0, n, OBJPROP_BGCOLOR, C'20,28,36');
   ObjectSetInteger(0, n, OBJPROP_BORDER_TYPE, BORDER_FLAT);
   ObjectSetInteger(0, n, OBJPROP_COLOR, C'60,75,90');
   ObjectSetInteger(0, n, OBJPROP_SELECTABLE, false);
   ObjectSetInteger(0, n, OBJPROP_HIDDEN, true);
  }


//+------------------------------------------------------------------+
//| weekly moves: average weekly range and net move per pair and     |
//| currency over the last N finished weeks, plus this week so far   |
//+------------------------------------------------------------------+
struct SMove
  {
   bool   ok;
   double rngP, netP, rngPct, netPct;           // averages (pips / %)
   double wkRngP, wkNetP, wkRngPct, wkNetPct;    // this week so far (net is signed)
   double hist[];                                // signed net % per finished week, oldest first
   double histR[];                               // range % per finished week
  };
SMove    gMv[];
double   gCcyRng[8], gCcyNet[8], gCcyWkRng[8], gCcyWkNet[8];
bool     gCcyOk[8];
datetime gMovesAt = 0, gUploadAt = 0, gWeekOpen = 0;
string   gMovesNet = "";
int      gRows2 = 0;

double PipSize(const string sym)
  {
   int d = (int)SymbolInfoInteger(sym, SYMBOL_DIGITS);
   double pt = SymbolInfoDouble(sym, SYMBOL_POINT);
   return (d == 3 || d == 5) ? pt * 10.0 : pt;
  }

void ComputeMoves()
  {
   int N = MathMax(2, InpMovesWeeks);
   ArrayResize(gMv, ArraySize(gP));
   for(int i = 0; i < ArraySize(gP); i++)
     {
      gMv[i].ok = false;
      MqlRates rt[];
      int got = CopyRates(gP[i].sym, PERIOD_W1, 0, N + 1, rt);     // oldest first; last = this week
      if(got < 3) continue;
      double pip = PipSize(gP[i].sym);
      int nf = got - 1;                                            // finished weeks
      ArrayResize(gMv[i].hist, nf); ArrayResize(gMv[i].histR, nf);
      double sr = 0, sn = 0, srp = 0, snp = 0;
      for(int k = 0; k < nf; k++)
        {
         double o = rt[k].open; if(o <= 0) continue;
         double rg = rt[k].high - rt[k].low, nt = rt[k].close - rt[k].open;
         sr += rg / pip; sn += MathAbs(nt) / pip;
         srp += rg / o * 100.0; snp += MathAbs(nt) / o * 100.0;
         gMv[i].hist[k] = nt / o * 100.0; gMv[i].histR[k] = rg / o * 100.0;
        }
      gMv[i].rngP = sr / nf; gMv[i].netP = sn / nf; gMv[i].rngPct = srp / nf; gMv[i].netPct = snp / nf;
      MqlRates c = rt[got - 1];
      gMv[i].wkRngP = (c.high - c.low) / pip; gMv[i].wkNetP = (c.close - c.open) / pip;
      gMv[i].wkRngPct = c.open > 0 ? (c.high - c.low) / c.open * 100.0 : 0;
      gMv[i].wkNetPct = c.open > 0 ? (c.close - c.open) / c.open * 100.0 : 0;
      gWeekOpen = c.time;
      gMv[i].ok = true;
     }
   // currencies: average over every pair that holds the currency, oriented so + = the currency got stronger
   for(int c = 0; c < 8; c++)
     {
      gCcyOk[c] = false; gCcyRng[c] = 0; gCcyNet[c] = 0; gCcyWkRng[c] = 0; gCcyWkNet[c] = 0;
      int np = 0, nw = 0; double net = 0;
      int maxw = 0;
      for(int i = 0; i < ArraySize(gP); i++) if(gMv[i].ok && (Ci(gP[i].base) == c || Ci(gP[i].quote) == c)) maxw = MathMax(maxw, ArraySize(gMv[i].hist));
      if(maxw == 0) continue;
      for(int k = 0; k < maxw; k++)
        {
         double sum = 0; int n = 0;
         for(int i = 0; i < ArraySize(gP); i++)
           {
            if(!gMv[i].ok) continue;
            int sg = Ci(gP[i].base) == c ? 1 : (Ci(gP[i].quote) == c ? -1 : 0);
            if(sg == 0) continue;
            int off = maxw - ArraySize(gMv[i].hist);
            if(k < off) continue;
            sum += sg * gMv[i].hist[k - off]; n++;
           }
         if(n > 0) { net += MathAbs(sum / n); nw++; }
        }
      double rsum = 0, wr = 0, wn = 0;
      for(int i = 0; i < ArraySize(gP); i++)
        {
         if(!gMv[i].ok) continue;
         int sg = Ci(gP[i].base) == c ? 1 : (Ci(gP[i].quote) == c ? -1 : 0);
         if(sg == 0) continue;
         rsum += gMv[i].rngPct; wr += gMv[i].wkRngPct; wn += sg * gMv[i].wkNetPct; np++;
        }
      if(np == 0 || nw == 0) continue;
      gCcyRng[c] = rsum / np; gCcyNet[c] = net / nw; gCcyWkRng[c] = wr / np; gCcyWkNet[c] = wn / np;
      gCcyOk[c] = true;
     }
   gMovesAt = TimeCurrent();
  }

string Num(const double v, const int d) { return DoubleToString(v, d); }
string Iso8601(const datetime t) { MqlDateTime m; TimeToStruct(t, m); return StringFormat("%04d-%02d-%02dT%02d:%02d:%02dZ", m.year, m.mon, m.day, m.hour, m.min, m.sec); }

string MovesJson()
  {
   string broker = AccountInfoString(ACCOUNT_COMPANY); StringReplace(broker, "\"", "'"); StringReplace(broker, "\\", "/");
   string j = "{\"v\":1,\"generated_utc\":\"" + Iso8601(TimeGMT()) + "\",\"broker\":\"" + broker +
              "\",\"weeks\":" + IntegerToString(InpMovesWeeks) + ",\"week_open_server\":\"" + TimeToString(gWeekOpen, TIME_DATE) + "\",\"pairs\":{";
   bool first = true;
   for(int i = 0; i < ArraySize(gP); i++)
     {
      if(!gMv[i].ok) continue;
      string name = gP[i].base + gP[i].quote;
      j += (first ? "" : ",") + "\"" + name + "\":{\"rng\":" + Num(gMv[i].rngP, 1) + ",\"net\":" + Num(gMv[i].netP, 1) +
           ",\"rngPct\":" + Num(gMv[i].rngPct, 3) + ",\"netPct\":" + Num(gMv[i].netPct, 3) +
           ",\"wkRng\":" + Num(gMv[i].wkRngP, 1) + ",\"wkNet\":" + Num(gMv[i].wkNetP, 1) +
           ",\"wkRngPct\":" + Num(gMv[i].wkRngPct, 3) + ",\"wkNetPct\":" + Num(gMv[i].wkNetPct, 3) + "}";
      first = false;
     }
   j += "},\"ccy\":{";
   first = true;
   for(int c = 0; c < 8; c++)
     {
      if(!gCcyOk[c]) continue;
      j += (first ? "" : ",") + "\"" + CCY[c] + "\":{\"rngPct\":" + Num(gCcyRng[c], 3) + ",\"netPct\":" + Num(gCcyNet[c], 3) +
           ",\"wkRngPct\":" + Num(gCcyWkRng[c], 3) + ",\"wkNetPct\":" + Num(gCcyWkNet[c], 3) + "}";
      first = false;
     }
   return j + "}}";
  }

// sends the moves file to GitHub, so the Tide Monitor page can show it
// PUT one file into the GitHub repo (creates or replaces it). Returns "" when it worked, else what went wrong.
string GitPut(const string path, const string content, const string msg)
  {
   string url = "https://api.github.com/repos/" + InpGitRepo + "/contents/" + path;
   string hdr = "Authorization: Bearer " + InpGitToken + "\r\nUser-Agent: TideEA\r\nAccept: application/vnd.github+json\r\nX-GitHub-Api-Version: 2022-11-28\r\n";
   char empty[], res[]; string rh;
   int code = WebRequest("GET", url + "?ref=main", hdr, 10000, empty, res, rh);
   if(code == -1) return "add https://api.github.com to WebRequest URLs";
   string sha = "";
   if(code == 200)
     {
      string body = CharArrayToString(res, 0, WHOLE_ARRAY, CP_UTF8);
      int a = StringFind(body, "\"sha\":\"");
      if(a >= 0) { a += 7; int b = StringFind(body, "\"", a); if(b > a) sha = StringSubstr(body, a, b - a); }
     }
   else if(code != 404) return "GitHub said " + IntegerToString(code) + " (check the token)";
   uchar src[], key[], dst[];
   int n = StringToCharArray(content, src, 0, WHOLE_ARRAY, CP_UTF8);
   ArrayResize(src, n - 1);                                    // drop the trailing zero
   if(CryptEncode(CRYPT_BASE64, src, key, dst) <= 0) return "encoding failed";
   string b64 = CharArrayToString(dst);
   StringReplace(b64, "\r", ""); StringReplace(b64, "\n", "");
   string put = "{\"message\":\"" + msg + "\",\"branch\":\"main\",\"content\":\"" + b64 + "\"" +
                (sha != "" ? ",\"sha\":\"" + sha + "\"" : "") + "}";
   char data[];
   int m = StringToCharArray(put, data, 0, WHOLE_ARRAY, CP_UTF8);
   ArrayResize(data, m - 1);
   code = WebRequest("PUT", url, hdr + "Content-Type: application/json\r\n", 20000, data, res, rh);
   return (code == 200 || code == 201) ? "" : "GitHub said " + IntegerToString(code);
  }

void UploadMoves()
  {
   if(InpGitToken == "" || Tester()) return;
   gUploadAt = TimeLocal();
   string e = GitPut(InpGitPath, MovesJson(), "Weekly moves " + Iso8601(TimeGMT()) + " (TideEA)");
   gMovesNet = (e == "") ? "moves sent to the Tide Monitor " + TimeToString(TimeLocal(), TIME_MINUTES) : "moves not sent: " + e;
  }

void Row2(const int r, const string t, const color c)
  {
   string n = PNL + "m" + IntegerToString(r);
   if(ObjectFind(0, n) < 0)
     {
      ObjectCreate(0, n, OBJ_LABEL, 0, 0, 0);
      ObjectSetInteger(0, n, OBJPROP_CORNER, CORNER_LEFT_UPPER);
      ObjectSetInteger(0, n, OBJPROP_XDISTANCE, 494);
      ObjectSetInteger(0, n, OBJPROP_YDISTANCE, 26 + r * 15);
      ObjectSetString(0, n, OBJPROP_FONT, "Consolas");
      ObjectSetInteger(0, n, OBJPROP_FONTSIZE, 9);
      ObjectSetInteger(0, n, OBJPROP_SELECTABLE, false);
      ObjectSetInteger(0, n, OBJPROP_HIDDEN, true);
     }
   ObjectSetString(0, n, OBJPROP_TEXT, StringSubstr(t, 0, 63));
   ObjectSetInteger(0, n, OBJPROP_COLOR, c);
  }

string Pc(const double v, const bool sign)
  {
   string t = DoubleToString(v, 2) + "%";
   return (sign && v > 0) ? "+" + t : t;
  }

void PanelMoves()
  {
   if(!InpShowMoves) return;
   color W = clrWhite, G = C'150,160,170', UP = C'90,200,255', DN = C'255,130,100', Y = C'255,210,90';
   int r = 0;
   Row2(r++, "WEEKLY MOVES  (last " + IntegerToString(InpMovesWeeks) + " weeks, your broker's prices)", W);
   if(InpGitToken != "") Row2(r++, gMovesNet == "" ? "sending to the Tide Monitor..." : gMovesNet, G);
   else Row2(r++, "chart only (no GitHub token set)", G);
   Row2(r++, "", W);
   Row2(r++, "CCY   AVG RANGE  AVG NET   THIS WEEK RANGE  NET", W);
   for(int c = 0; c < 8; c++)
     {
      if(!gCcyOk[c]) continue;
      Row2(r++, Pad(CCY[c], 6) + PadL(Pc(gCcyRng[c], false), 9) + PadL(Pc(gCcyNet[c], false), 9) +
           PadL(Pc(gCcyWkRng[c], false), 17) + PadL(Pc(gCcyWkNet[c], true), 8), gCcyWkNet[c] > 0 ? UP : (gCcyWkNet[c] < 0 ? DN : G));
     }
   Row2(r++, "", W);
   Row2(r++, "PAIR     AVG RNG  AVG NET | THIS WK RNG   NET  USED", W);
   for(int i = 0; i < ArraySize(gP); i++)
     {
      if(!gP[i].focus || !gMv[i].ok) continue;
      double used = gMv[i].rngP > 0 ? gMv[i].wkRngP / gMv[i].rngP * 100.0 : 0;
      string net = (gMv[i].wkNetP > 0 ? "+" : "") + DoubleToString(gMv[i].wkNetP, 0);
      Row2(r++, Pad(gP[i].sym, 9) + PadL(DoubleToString(gMv[i].rngP, 0) + "p", 7) + PadL(DoubleToString(gMv[i].netP, 0) + "p", 9) + " |" +
           PadL(DoubleToString(gMv[i].wkRngP, 0) + "p", 12) + PadL(net + "p", 7) + PadL(DoubleToString(used, 0) + "%", 6),
           used >= 100 ? Y : (gMv[i].wkNetP > 0 ? UP : DN));
     }
   Row2(r++, "", W);
   Row2(r++, "RANGE = high to low.  NET = open to close.  USED = this", G);
   Row2(r++, "week's range as % of the average week (100%+ = full week).", G);
   for(int k = r; k < gRows2; k++) ObjectDelete(0, PNL + "m" + IntegerToString(k));
   gRows2 = r;
   ObjectSetInteger(0, PNL + "bg2", OBJPROP_YSIZE, 36 + r * 15);
   ChartRedraw();
  }

void PanelMovesBg()
  {
   if(!InpShowMoves) return;
   string n = PNL + "bg2";
   ObjectCreate(0, n, OBJ_RECTANGLE_LABEL, 0, 0, 0);
   ObjectSetInteger(0, n, OBJPROP_CORNER, CORNER_LEFT_UPPER);
   ObjectSetInteger(0, n, OBJPROP_XDISTANCE, 484);
   ObjectSetInteger(0, n, OBJPROP_YDISTANCE, 18);
   ObjectSetInteger(0, n, OBJPROP_XSIZE, 440);
   ObjectSetInteger(0, n, OBJPROP_YSIZE, 300);
   ObjectSetInteger(0, n, OBJPROP_BGCOLOR, C'20,28,36');
   ObjectSetInteger(0, n, OBJPROP_BORDER_TYPE, BORDER_FLAT);
   ObjectSetInteger(0, n, OBJPROP_COLOR, C'60,75,90');
   ObjectSetInteger(0, n, OBJPROP_SELECTABLE, false);
   ObjectSetInteger(0, n, OBJPROP_HIDDEN, true);
  }

void MovesTick()
  {
   if(TimeCurrent() - gMovesAt >= 900 || gMovesAt == 0) ComputeMoves();
   if(InpGitToken != "" && !Tester() && (gUploadAt == 0 || TimeLocal() - gUploadAt >= InpUploadHours * 3600)) UploadMoves();
   PanelMoves();
  }


//+------------------------------------------------------------------+
//| shadow log: every M30 trigger on an All 3 agree pair, traded or  |
//| not, with the "is the real move here?" signs and what happened   |
//| next. Nothing here places or changes a trade.                    |
//|  s1 sweep : this week price took out a previous day's high (for a|
//|             sell; low for a buy) and the last H4 closed back     |
//|             inside, i.e. the fake-out against the tide is done   |
//|  s2 h4    : H4 structure already points the tide's way           |
//|  s3 base/quote : of each currency's 7 pairs, how many move the   |
//|             trade's way today (real flow shows across the basket)|
//|  s4       : losing trades and shadow fake-outs on this pair      |
//|             earlier this week                                    |
//+------------------------------------------------------------------+

string ShFile()     { return "TideEA_shadow_" + IntegerToString(AccountInfoInteger(ACCOUNT_LOGIN)) + ".csv"; }
string ShOpenFile() { return "TideEA_shadow_open_" + IntegerToString(AccountInfoInteger(ACCOUNT_LOGIN)) + "_" + IntegerToString(InpMagic) + ".txt"; }

int StructTrend(const string sym, const ENUM_TIMEFRAMES tf)
  {
   int N = 200, n = InpSwingBars;
   double hi[], lo[], cl[];
   if(CopyHigh(sym, tf, 1, N, hi) < N || CopyLow(sym, tf, 1, N, lo) < N || CopyClose(sym, tf, 1, N, cl) < N) return 0;
   int trend = 0; double shP = 0, slP = 0; bool shUsed = true, slUsed = true;
   for(int j = 2 * n; j < N; j++)
     {
      int s = j - n; bool isH = true, isL = true;
      for(int m = 1; m <= n; m++)
        {
         if(hi[s] <= hi[s - m] || hi[s] <= hi[s + m]) isH = false;
         if(lo[s] >= lo[s - m] || lo[s] >= lo[s + m]) isL = false;
        }
      if(isH) { shP = hi[s]; shUsed = false; }
      if(isL) { slP = lo[s]; slUsed = false; }
      if(!shUsed && cl[j] > shP) { shUsed = true; trend = 1; }
      else if(!slUsed && cl[j] < slP) { slUsed = true; trend = -1; }
     }
   return trend;
  }

int SignSweep(const string sym, const int d)
  {
   datetime ws = iTime(sym, PERIOD_W1, 0);
   int nb = iBarShift(sym, PERIOD_H4, ws);
   if(nb < 1) return 0;
   double swept = 0;
   for(int k = nb; k >= 1; k--)
     {
      datetime tk = iTime(sym, PERIOD_H4, k);
      int ds = iBarShift(sym, PERIOD_D1, tk);
      double ref = d < 0 ? iHigh(sym, PERIOD_D1, ds + 1) : iLow(sym, PERIOD_D1, ds + 1);
      double x   = d < 0 ? iHigh(sym, PERIOD_H4, k) : iLow(sym, PERIOD_H4, k);
      if(ref > 0 && (d < 0 ? x > ref : x < ref)) swept = ref;
     }
   if(swept == 0) return 0;
   double c1 = iClose(sym, PERIOD_H4, 1);
   return (d < 0 ? c1 < swept : c1 > swept) ? 1 : 0;
  }

// how many of currency c's pairs show c moving the 'want' way today (+1 stronger, -1 weaker)
int CcyFlow(const string c, const int want)
  {
   int n = 0;
   for(int i = 0; i < ArraySize(gP); i++)
     {
      if(gP[i].base != c && gP[i].quote != c) continue;
      double o = iOpen(gP[i].sym, PERIOD_D1, 0), x = iClose(gP[i].sym, InpEntryTF, 1);
      if(o <= 0 || x <= 0) continue;
      double chg = (gP[i].base == c) ? x - o : o - x;
      if(want * chg > 0) n++;
     }
   return n;
  }

int WeekLosses(const string sym)
  {
   if(!HistorySelect(iTime(sym, PERIOD_W1, 0), TimeCurrent())) return 0;
   int n = 0;
   for(int k = HistoryDealsTotal() - 1; k >= 0; k--)
     {
      ulong d = HistoryDealGetTicket(k);
      if(HistoryDealGetInteger(d, DEAL_MAGIC) != InpMagic || HistoryDealGetString(d, DEAL_SYMBOL) != sym) continue;
      if(HistoryDealGetInteger(d, DEAL_ENTRY) != DEAL_ENTRY_OUT) continue;
      if(HistoryDealGetDouble(d, DEAL_PROFIT) + HistoryDealGetDouble(d, DEAL_SWAP) + HistoryDealGetDouble(d, DEAL_COMMISSION) < 0) n++;
     }
   return n;
  }

bool OpenedSince(const string sym, const datetime t)
  {
   for(int i = PositionsTotal() - 1; i >= 0; i--)
     {
      ulong k = PositionGetTicket(i);
      if(k == 0 || PositionGetInteger(POSITION_MAGIC) != InpMagic || PositionGetString(POSITION_SYMBOL) != sym) continue;
      if((datetime)PositionGetInteger(POSITION_TIME) >= t) return true;
     }
   return false;
  }

string JoinTxt(const string sym)
  {
   datetime jt = JoinedAt(sym);
   if(jt <= 0) return ",";
   MqlDateTime j; TimeToStruct(jt, j);
   string days[] = {"Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat"};
   return days[j.day_of_week] + "," + DoubleToString((double)(UtcNow() - jt) / 3600.0, 1);
  }
string Clean(string x) { StringReplace(x, ",", ";"); StringReplace(x, "|", "/"); StringReplace(x, "\n", " "); return x; }

void ShadowSave()
  {
   int h = FileOpen(ShOpenFile(), FILE_WRITE | FILE_TXT | FILE_COMMON | FILE_ANSI);
   if(h == INVALID_HANDLE) return;
   for(int k = 0; k < ArraySize(gSh); k++)
      FileWriteString(h, IntegerToString((long)gSh[k].t) + "|" + gSh[k].sym + "|" + IntegerToString(gSh[k].dir) + "|" +
                      DoubleToString(gSh[k].entry, 6) + "|" + DoubleToString(gSh[k].stop, 6) + "|" + DoubleToString(gSh[k].risk, 6) + "|" + gSh[k].pre + "\n");
   FileClose(h);
  }

void ShadowLoad()
  {
   ArrayResize(gSh, 0);
   if(!FileIsExist(ShOpenFile(), FILE_COMMON)) return;
   int h = FileOpen(ShOpenFile(), FILE_READ | FILE_TXT | FILE_COMMON | FILE_ANSI);
   if(h == INVALID_HANDLE) return;
   while(!FileIsEnding(h))
     {
      string ln = FileReadString(h), f[];
      if(StringSplit(ln, '|', f) < 7) continue;
      int k = ArraySize(gSh); ArrayResize(gSh, k + 1);
      gSh[k].t = (datetime)StringToInteger(f[0]); gSh[k].sym = f[1]; gSh[k].dir = (int)StringToInteger(f[2]);
      gSh[k].entry = StringToDouble(f[3]); gSh[k].stop = StringToDouble(f[4]); gSh[k].risk = StringToDouble(f[5]); gSh[k].pre = f[6];
     }
   FileClose(h);
  }

void ShadowAdd(const int i)
  {
   if(!InpShadow) return;
   int d = 0;
   if(InpDirSource == DIR_PLAN)
     {
      int sL = Sgn(gP[i].L);
      if(sL != 0 && Sgn(gP[i].M) == sL && Sgn(gP[i].W) == sL) d = sL;     // the All 3 agree tab
     }
   else d = gP[i].dir;
   if(d == 0) return;
   string sym = gP[i].sym;
   int type; double stp, atr;
   if(!Signal(sym, d, type, stp, atr)) return;
   double entry = d > 0 ? SymbolInfoDouble(sym, SYMBOL_ASK) : SymbolInfoDouble(sym, SYMBOL_BID);
   double stop = d > 0 ? stp - InpStopBufATR * atr : stp + InpStopBufATR * atr;
   if((d > 0 && stop >= entry) || (d < 0 && stop <= entry)) return;
   double dist = MathAbs(entry - stop);
   if(dist < InpMinStopATR * atr) { dist = InpMinStopATR * atr; stop = d > 0 ? entry - dist : entry + dist; }

   datetime bt = iTime(sym, InpEntryTF, 0);
   bool traded = OpenedSince(sym, bt) && OpenOn(sym) == d;
   string why = traded ? "traded" : (OpenOn(sym) != 0 ? "a trade already open" : (!gP[i].focus ? "not one of the picks" : Clean(gP[i].note)));
   MqlDateTime u; TimeToStruct(UtcNow(), u);
   string days[] = {"Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat"};
   int b = d > 0 ? 1 : -1;
   string pre = TimeToString(UtcNow(), TIME_DATE | TIME_MINUTES) + "," + IntegerToString(AccountInfoInteger(ACCOUNT_LOGIN)) + "," + Clean(R.name) + "," +
                sym + "," + DirTxt(d) + "," + TypeTxt(type) + "," + TierTxt(gP[i].tier) + "," + (gP[i].focus ? "1" : "0") + "," + (traded ? "1" : "0") + "," + why + "," +
                days[u.day_of_week] + "," + IntegerToString(u.hour) + "," +
                IntegerToString(SignSweep(sym, d)) + "," + IntegerToString(StructTrend(sym, PERIOD_H4) == d ? 1 : 0) + "," +
                IntegerToString(CcyFlow(gP[i].base, b)) + "," + IntegerToString(CcyFlow(gP[i].quote, -b)) + "," +
                IntegerToString(WeekLosses(sym)) + "," + IntegerToString(FakeCount(sym)) + "," +
                IntegerToString(gP[i].L) + "," + DoubleToString(dist / PipSize(sym), 1) + "," + JoinTxt(sym);
   int k = ArraySize(gSh); ArrayResize(gSh, k + 1);
   gSh[k].t = bt; gSh[k].sym = sym; gSh[k].dir = d; gSh[k].entry = entry; gSh[k].stop = stop; gSh[k].risk = dist; gSh[k].pre = pre;
   ShadowSave();
  }

// follows each open record on M5 bars: did 2R come before the stop, and how far did it run
void ShadowResolve()
  {
   if(!InpShadow || ArraySize(gSh) == 0 || TimeCurrent() - gShResAt < 60) return;
   gShResAt = TimeCurrent();
   bool changed = false;
   for(int k = ArraySize(gSh) - 1; k >= 0; k--)
     {
      MqlRates r[];
      int n = CopyRates(gSh[k].sym, PERIOD_M5, gSh[k].t, TimeCurrent(), r);
      if(n <= 0) continue;
      int d = gSh[k].dir; double e = gSh[k].entry, st = gSh[k].stop, R1 = gSh[k].risk;
      string first = ""; double maxR = 0, maxRun = 0, hrs2 = -1; bool be = false, runOn = true, ended = false; string endBy = "";
      for(int j = 0; j < n - 1; j++)                                      // closed M5 bars only
        {
         bool hitStop = d > 0 ? r[j].low <= st : r[j].high >= st;
         if(hitStop) { if(first == "") first = "stop"; ended = true; endBy = "stop"; break; }
         double fav = (d > 0 ? r[j].high - e : e - r[j].low) / R1;
         if(runOn && be && (d > 0 ? r[j].low <= e : r[j].high >= e)) runOn = false;   // a runner at breakeven would be out here
         maxR = MathMax(maxR, fav);
         if(runOn) maxRun = MathMax(maxRun, fav);
         if(fav >= 1) be = true;
         if(first == "" && fav >= 2) { first = "2R"; hrs2 = (double)(r[j].time - gSh[k].t) / 3600.0; }
         if(maxR >= 6) { ended = true; endBy = "6R"; break; }
         if(r[j].time - gSh[k].t >= InpShadowHours * 3600) { ended = true; endBy = "time"; break; }
        }
      if(!ended) continue;
      if(first == "") first = "none";
      bool isNew = !FileIsExist(ShFile(), FILE_COMMON);
      int h = FileOpen(ShFile(), FILE_READ | FILE_WRITE | FILE_TXT | FILE_COMMON | FILE_ANSI);
      if(h == INVALID_HANDLE) continue;
      FileSeek(h, 0, SEEK_END);
      if(isNew) FileWriteString(h, "time_utc,account,profile,symbol,dir,trigger,tier,pick,traded,why,day,hour_utc,s1_sweep,s2_h4,s3_base,s3_quote,s4_losses_wk,s4_fakes_wk,tide_gap,risk_pips,joined_day,hours_since_joined,first,hours_to_2R,maxR,maxR_runner,ended_by\n");
      FileWriteString(h, gSh[k].pre + "," + first + "," + (hrs2 < 0 ? "" : DoubleToString(hrs2, 1)) + "," + DoubleToString(maxR, 2) + "," +
                      DoubleToString(MathMin(maxRun, maxR), 2) + "," + endBy + "\n");
      FileClose(h);
      if(first == "stop" && StringFind(gSh[k].pre, ",Pullback,") < 0) FakeAdd(gSh[k].sym, gSh[k].t);
      gShDone++;
      int last = ArraySize(gSh) - 1;
      for(int m = k; m < last; m++) gSh[m] = gSh[m + 1];
      ArrayResize(gSh, last);
      changed = true;
     }
   if(changed) ShadowSave();
  }

string ReadTail(const string file, const int maxLines)
  {
   if(!FileIsExist(file, FILE_COMMON)) return "";
   int h = FileOpen(file, FILE_READ | FILE_TXT | FILE_COMMON | FILE_ANSI);
   if(h == INVALID_HANDLE) return "";
   string lines[]; int n = 0;
   while(!FileIsEnding(h)) { string ln = FileReadString(h); if(ln == "") continue; ArrayResize(lines, n + 1, 1000); lines[n++] = ln; }
   FileClose(h);
   string out = n > 0 ? lines[0] + "\n" : "";                       // keep the header
   for(int k = MathMax(1, n - maxLines); k < n; k++) out += lines[k] + "\n";
   return out;
  }

// closed trades of this EA, last 120 days: one line per trade, result in money and in R
string ClosedTrades()
  {
   string out = "position,symbol,dir,open_utc,close_utc,profit,result_R,partial_done\n";
   if(!HistorySelect(TimeCurrent() - 120 * 86400, TimeCurrent())) return out;
   long ids[]; int n = 0;
   for(int k = 0; k < HistoryDealsTotal(); k++)
     {
      ulong d = HistoryDealGetTicket(k);
      if(HistoryDealGetInteger(d, DEAL_MAGIC) != InpMagic || HistoryDealGetInteger(d, DEAL_ENTRY) != DEAL_ENTRY_IN) continue;
      ArrayResize(ids, n + 1); ids[n++] = HistoryDealGetInteger(d, DEAL_POSITION_ID);
     }
   for(int i = 0; i < n; i++)
     {
      if(!HistorySelectByPosition(ids[i])) continue;
      string sym = "", dir = ""; datetime to = 0, tc = 0; double pr = 0, risk = 0; bool closed = false;
      for(int k = 0; k < HistoryDealsTotal(); k++)
        {
         ulong d = HistoryDealGetTicket(k);
         long en = HistoryDealGetInteger(d, DEAL_ENTRY);
         pr += HistoryDealGetDouble(d, DEAL_PROFIT) + HistoryDealGetDouble(d, DEAL_SWAP) + HistoryDealGetDouble(d, DEAL_COMMISSION);
         if(en == DEAL_ENTRY_IN)
           {
            sym = HistoryDealGetString(d, DEAL_SYMBOL); to = (datetime)HistoryDealGetInteger(d, DEAL_TIME);
            dir = HistoryDealGetInteger(d, DEAL_TYPE) == DEAL_TYPE_BUY ? "BUY" : "SELL";
            double r1 = GVg("r" + IntegerToString(ids[i]), 0), lossPerLot = 0, p0 = HistoryDealGetDouble(d, DEAL_PRICE), v = HistoryDealGetDouble(d, DEAL_VOLUME);
            if(r1 > 0 && OrderCalcProfit(dir == "BUY" ? ORDER_TYPE_BUY : ORDER_TYPE_SELL, sym, v, p0, dir == "BUY" ? p0 - r1 : p0 + r1, lossPerLot)) risk = -lossPerLot;
           }
         else { tc = (datetime)HistoryDealGetInteger(d, DEAL_TIME); closed = true; }
        }
      if(!closed) continue;
      out += IntegerToString(ids[i]) + "," + sym + "," + dir + "," + TimeToString(to) + "," + TimeToString(tc) + "," + DoubleToString(pr, 2) + "," +
             (risk > 0 ? DoubleToString(pr / risk, 2) : "") + "," + (GVg("pd" + IntegerToString(ids[i]), 0) > 0 ? "1" : "0") + "\n";
     }
   return out;
  }

void UploadLogs()
  {
   if(!InpUploadLogs || InpGitToken == "" || Tester()) return;
   if(gLogUpAt != 0 && TimeLocal() - gLogUpAt < InpUploadHours * 3600) return;
   gLogUpAt = TimeLocal();
   string acc = IntegerToString(AccountInfoInteger(ACCOUNT_LOGIN)), stamp = Iso8601(TimeGMT());
   string e1 = "", e2 = "";
   string sh = ReadTail(ShFile(), 5000);
   if(sh != "") e1 = GitPut("tide/logs/shadow_" + acc + ".csv", sh, "Shadow log " + acc + " " + stamp + " (TideEA)");
   e2 = GitPut("tide/logs/trades_" + acc + "_" + IntegerToString(InpMagic) + ".csv", ClosedTrades(), "Closed trades " + acc + " " + stamp + " (TideEA)");
   gLogNet = (e1 == "" && e2 == "") ? "logs sent to GitHub " + TimeToString(TimeLocal(), TIME_MINUTES) : "logs not sent: " + (e1 != "" ? e1 : e2);
  }

//+------------------------------------------------------------------+
int OnInit()
  {
   GP = "TideEA_" + IntegerToString(AccountInfoInteger(ACCOUNT_LOGIN)) + "_" + IntegerToString(InpMagic) + "_";
   if(Tester()) GlobalVariablesDeleteAll(GP);
   LoadRules();
   if(InpAccountSize > 0) GVs("size", InpAccountSize);
   else if(!GlobalVariableCheck(GP + "size")) GVs("size", AccountInfoDouble(ACCOUNT_BALANCE));
   trade.SetExpertMagicNumber(InpMagic);
   trade.SetDeviationInPoints(20);
   BuildPairs();
   if(ArraySize(gP) == 0) { Alert("TideEA: none of the pairs exist on this broker. Check the suffix setting."); return INIT_FAILED; }
   ObjectsDeleteAll(0, PNL);
   PanelBg();
   PanelMovesBg();
   Poll();
   ShadowLoad();
   EventSetTimer(1);
   Note("started: " + R.name + ", " + IntegerToString(ArraySize(gP)) + " pairs watched");
   return INIT_SUCCEEDED;
  }
void OnDeinit(const int reason) { EventKillTimer(); ObjectsDeleteAll(0, PNL); }
void OnTimer() { if(Tester()) return; Work(); Panel(); MovesTick(); }
void OnTick()  { if(Tester()) { Work(); Panel(); } }
//+------------------------------------------------------------------+
