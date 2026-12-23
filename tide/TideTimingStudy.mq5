//+------------------------------------------------------------------+
//| TideTimingStudy.mq5  (script)                                    |
//| Question: in a week that really moved one way, which M30 BOS /   |
//| CHoCH entries in that direction were fake-outs, which caught the |
//| real move, and which "ready" signs told them apart?              |
//|                                                                  |
//| Direction comes from hindsight: each week's actual open-to-close |
//| move stands in for a correct Tide call. That isolates TIMING     |
//| from direction. Nothing is traded.                               |
//|                                                                  |
//| Run: drag onto any chart. Results go to MQL5\Files\Common\ (File |
//| > Open Data Folder > ..\..\Common\Files):                        |
//|   TideTiming_events.csv   one line per entry signal              |
//|   TideTiming_summary.txt  the tables to read (send it to Claude) |
//+------------------------------------------------------------------+
#property copyright "TideEA research"
#property version   "1.00"
#property script_show_inputs

input int      InpYears      = 3;      // Years of history
input string   InpSuffix     = "";     // Broker symbol suffix (e.g. .r or m)
input int      InpSwingBars  = 2;      // Swing size (same as TideEA)
input double   InpMinNetPct  = 40;     // Count a week only if its net move is at least this % of the average weekly range
input double   InpStopBufATR = 0.2;    // Same stop rules as TideEA
input double   InpMinStopATR = 0.5;
input double   InpMaxStopATR = 3.0;
input double   InpPartialR   = 2.0;    // Exit model: partial at this R ...
input double   InpPartialPct = 90;     // ... closing this % ...
input double   InpTPFinal    = 4.0;    // ... runner target in R ...
input double   InpLockPips   = 15;     // ... stop to the partial level after this many pips past it
input int      InpMaxHours   = 120;    // Follow each signal for at most this many hours

string CCY[8] = {"USD", "EUR", "GBP", "JPY", "CHF", "CAD", "AUD", "NZD"};
string PAIRS[28] = {"EURUSD","GBPUSD","AUDUSD","NZDUSD","USDJPY","USDCHF","USDCAD",
                    "EURGBP","EURJPY","EURCHF","EURCAD","EURAUD","EURNZD",
                    "GBPJPY","GBPCHF","GBPCAD","GBPAUD","GBPNZD",
                    "AUDJPY","AUDCHF","AUDCAD","AUDNZD","NZDJPY","NZDCHF","NZDCAD",
                    "CADJPY","CADCHF","CHFJPY"};
string gSym[28]; bool gOk[28];

struct SEv
  {
   int pair, dir, type, dow, hour, s1, s2, sb, sq, s4, afterExt, weekNo;
   double firstR;       // +2 = 2R before the stop, -1 = stop first, 0 = neither within the time limit
   double maxR;         // furthest it went (in R) before the original stop
   double resOld;       // TideEA v1.80 exit: TP 2R, breakeven at 1R
   double resNew;       // v1.90 exit: 90% at 2R, runner to 4R, stop to 2R after the lock pips
  };
SEv gE[];

double Pip(const string s) { int d = (int)SymbolInfoInteger(s, SYMBOL_DIGITS); double pt = SymbolInfoDouble(s, SYMBOL_POINT); return (d == 3 || d == 5) ? pt * 10 : pt; }

int StructTrendAt(const string sym, const ENUM_TIMEFRAMES tf, const datetime t)
  {
   int N = 200, n = InpSwingBars;
   double hi[], lo[], cl[];
   // bars that closed before t
   int sh = iBarShift(sym, tf, t) + 1;
   if(CopyHigh(sym, tf, sh, N, hi) < N || CopyLow(sym, tf, sh, N, lo) < N || CopyClose(sym, tf, sh, N, cl) < N) return 0;
   int trend = 0; double shP = 0, slP = 0; bool shU = true, slU = true;
   for(int j = 2 * n; j < N; j++)
     {
      int s = j - n; bool isH = true, isL = true;
      for(int m = 1; m <= n; m++)
        {
         if(hi[s] <= hi[s - m] || hi[s] <= hi[s + m]) isH = false;
         if(lo[s] >= lo[s - m] || lo[s] >= lo[s + m]) isL = false;
        }
      if(isH) { shP = hi[s]; shU = false; }
      if(isL) { slP = lo[s]; slU = false; }
      if(!shU && cl[j] > shP) { shU = true; trend = 1; }
      else if(!slU && cl[j] < slP) { slU = true; trend = -1; }
     }
   return trend;
  }

int SweepAt(const string sym, const int d, const datetime t, const datetime ws)
  {
   int k0 = iBarShift(sym, PERIOD_H4, ws), k1 = iBarShift(sym, PERIOD_H4, t) + 1;   // H4 bars of this week closed before t
   if(k0 < k1) return 0;
   double swept = 0;
   for(int k = k0; k >= k1; k--)
     {
      datetime tk = iTime(sym, PERIOD_H4, k);
      if(tk < ws) continue;
      int ds = iBarShift(sym, PERIOD_D1, tk);
      double ref = d < 0 ? iHigh(sym, PERIOD_D1, ds + 1) : iLow(sym, PERIOD_D1, ds + 1);
      double x   = d < 0 ? iHigh(sym, PERIOD_H4, k) : iLow(sym, PERIOD_H4, k);
      if(ref > 0 && (d < 0 ? x > ref : x < ref)) swept = ref;
     }
   if(swept == 0) return 0;
   double c1 = iClose(sym, PERIOD_H4, k1);
   return (d < 0 ? c1 < swept : c1 > swept) ? 1 : 0;
  }

int FlowAt(const string c, const int want, const datetime t)
  {
   int n = 0;
   for(int i = 0; i < 28; i++)
     {
      if(!gOk[i]) continue;
      string b = StringSubstr(PAIRS[i], 0, 3), q = StringSubstr(PAIRS[i], 3, 3);
      if(b != c && q != c) continue;
      int ds = iBarShift(gSym[i], PERIOD_D1, t), ms = iBarShift(gSym[i], PERIOD_M30, t) + 1;
      double o = iOpen(gSym[i], PERIOD_D1, ds), x = iClose(gSym[i], PERIOD_M30, ms);
      if(o <= 0 || x <= 0) continue;
      double chg = (b == c) ? x - o : o - x;
      if(want * chg > 0) n++;
     }
   return n;
  }

void OnStart()
  {
   for(int i = 0; i < 28; i++) { gSym[i] = PAIRS[i] + InpSuffix; gOk[i] = SymbolSelect(gSym[i], true); }
   datetime from = TimeCurrent() - (datetime)(InpYears * 365 * 86400);
   int found = 0;
   for(int i = 0; i < 28; i++) if(gOk[i]) found++;
   if(found == 0) { Alert("TideTimingStudy: no pairs found. Check the suffix."); return; }
   ArrayResize(gE, 0, 100000);

   for(int pi = 0; pi < 28; pi++)
     {
      if(!gOk[pi]) continue;
      string sym = gSym[pi];
      Comment("Timing study: " + sym + " (" + IntegerToString(pi + 1) + "/28) ...");
      MqlRates w[], r[];
      int nw = CopyRates(sym, PERIOD_W1, from - 14 * 7 * 86400, TimeCurrent(), w);
      int nr = CopyRates(sym, PERIOD_M30, from, TimeCurrent(), r);
      if(nw < 20 || nr < 500) { Print(sym, ": not enough history (W1 ", nw, ", M30 ", nr, "). Open its M30 chart and scroll back, then run again."); continue; }
      double pip = Pip(sym);
      // when each week made its high and its low (one pass)
      datetime hiT[], loT[]; double hiV[], loV[];
      ArrayResize(hiT, nw); ArrayResize(loT, nw); ArrayResize(hiV, nw); ArrayResize(loV, nw);
      for(int k = 0; k < nw; k++) { hiT[k] = 0; loT[k] = 0; hiV[k] = -DBL_MAX; loV[k] = DBL_MAX; }
      int wk = 0;
      for(int k = 0; k < nr; k++)
        {
         while(wk + 1 < nw && w[wk + 1].time <= r[k].time) wk++;
         if(r[k].time < w[wk].time) continue;
         if(r[k].high > hiV[wk]) { hiV[wk] = r[k].high; hiT[wk] = r[k].time; }
         if(r[k].low < loV[wk])  { loV[wk] = r[k].low;  loT[wk] = r[k].time; }
        }

      // structure engine over the whole M30 history, same rules as TideEA's Signal()
      int n = InpSwingBars, trend = 0; double shP = 0, slP = 0; int shI = -1, slI = -1; bool shU = true, slU = true;
      int wi = 0; int prevWeekIdx = -1; int fakes = 0;
      for(int j = 2 * n; j < nr - 1; j++)
        {
         int s = j - n; bool isH = true, isL = true;
         for(int m = 1; m <= n; m++)
           {
            if(r[s].high <= r[s - m].high || r[s].high <= r[s + m].high) isH = false;
            if(r[s].low >= r[s - m].low || r[s].low >= r[s + m].low) isL = false;
           }
         if(isH) { shP = r[s].high; shI = s; shU = false; }
         if(isL) { slP = r[s].low; slI = s; slU = false; }
         int evt = 0, edir = 0; double est = 0;
         if(!shU && shI >= 0 && r[j].close > shP)
           { evt = (trend == -1) ? 2 : 1; edir = 1; shU = true; trend = 1; est = r[shI].low; for(int m = shI; m <= j; m++) est = MathMin(est, r[m].low); }
         else if(!slU && slI >= 0 && r[j].close < slP)
           { evt = (trend == 1) ? 2 : 1; edir = -1; slU = true; trend = -1; est = r[slI].high; for(int m = slI; m <= j; m++) est = MathMax(est, r[m].high); }
         if(evt == 0) continue;

         // which week is this, and which way did it really go?
         datetime t = r[j + 1].time;                       // entry at the next bar's open
         while(wi + 1 < nw && w[wi + 1].time <= t) wi++;
         if(wi < 12 || wi >= nw - 1) continue;              // need 12 weeks before; skip the unfinished current week
         if(wi != prevWeekIdx) { prevWeekIdx = wi; fakes = 0; }
         double avgRng = 0; for(int k = wi - 12; k < wi; k++) avgRng += w[k].high - w[k].low; avgRng /= 12.0;
         double net = w[wi].close - w[wi].open;
         if(avgRng <= 0 || MathAbs(net) < InpMinNetPct / 100.0 * avgRng) continue;
         int d = net > 0 ? 1 : -1;
         if(edir != d) continue;                            // only entries in the week's real direction
         MqlDateTime u; TimeToStruct(t, u);
         if(u.day_of_week == 5 && u.hour >= 18) continue;   // EA: no new trades late Friday (server time)

         // ATR(14) on M30 and the stop, as in TideEA
         if(j < 15) continue;
         double atr = 0; for(int k = j - 13; k <= j; k++) atr += MathMax(r[k].high, r[k - 1].close) - MathMin(r[k].low, r[k - 1].close); atr /= 14.0;
         double e = r[j + 1].open;
         double st = d > 0 ? est - InpStopBufATR * atr : est + InpStopBufATR * atr;
         if((d > 0 && st >= e) || (d < 0 && st <= e)) continue;
         double R1 = MathAbs(e - st);
         if(R1 < InpMinStopATR * atr) { R1 = InpMinStopATR * atr; st = d > 0 ? e - R1 : e + R1; }
         if(R1 > InpMaxStopATR * atr) continue;

         datetime extT = (d < 0) ? hiT[wi] : loT[wi];       // when the week's extreme against the move was made

         // walk forward: first 2R vs the original stop, max R, and the two exit models
         double maxR = 0, firstR = 0, resOld = 0, resNew = 0;
         bool be = false, stopHit = false, done1 = false, done2 = false, part = false, lock = false;
         double lockR = InpPartialR + InpLockPips * pip / R1;
         for(int k = j + 1; k < nr; k++)
           {
            if(r[k].time - t > InpMaxHours * 3600) break;
            double adv = (d > 0 ? e - r[k].low : r[k].high - e) / R1;    // worst point of the bar, in R against
            double fav = (d > 0 ? r[k].high - e : e - r[k].low) / R1;    // best point of the bar, in R with
            // inside one bar the bad side is assumed to come first (conservative)
            if(!stopHit)
              {
               if(adv >= 1) { stopHit = true; if(firstR == 0) firstR = -1; }
               else { maxR = MathMax(maxR, fav); if(firstR == 0 && fav >= 2) firstR = 2; }
              }
            if(!done1)                                       // old exit: TP 2R, breakeven at 1R
              {
               if(!be && adv >= 1)          { resOld = -1; done1 = true; }
               else if(be && adv >= 0)      { resOld = 0;  done1 = true; }
               else if(fav >= InpPartialR)  { resOld = InpPartialR; done1 = true; }
              }
            if(!done2)                                       // new exit: 90% at 2R, runner
              {
               if(!part)
                 {
                  if(!be && adv >= 1)         { resNew = -1; done2 = true; }
                  else if(be && adv >= 0)     { resNew = 0;  done2 = true; }
                  else if(fav >= InpPartialR) part = true;
                 }
               if(part && !done2)
                 {
                  double runner = 0; bool fin = false;
                  if(lock && -adv <= InpPartialR) { runner = InpPartialR; fin = true; }   // back to the 2R level
                  else if(!lock && adv >= 0)      { runner = 0; fin = true; }             // back to entry
                  else if(fav >= InpTPFinal)      { runner = InpTPFinal; fin = true; }
                  if(!fin && fav >= lockR) lock = true;
                  if(fin) { resNew = InpPartialPct / 100.0 * InpPartialR + (1 - InpPartialPct / 100.0) * runner; done2 = true; }
                 }
              }
            if(fav >= 1) be = true;
            if(done1 && done2 && (stopHit || maxR >= 6)) break;
           }
         if(!done2 && part) resNew = InpPartialPct / 100.0 * InpPartialR;   // runner still open at the time limit: count the rest as 0

         int ix = ArraySize(gE); ArrayResize(gE, ix + 1, 100000);
         gE[ix].pair = pi; gE[ix].dir = d; gE[ix].type = evt; gE[ix].dow = u.day_of_week; gE[ix].hour = u.hour;
         gE[ix].s1 = SweepAt(sym, d, t, w[wi].time);
         gE[ix].s2 = StructTrendAt(sym, PERIOD_H4, t) == d ? 1 : 0;
         gE[ix].sb = FlowAt(StringSubstr(PAIRS[pi], 0, 3), d, t);
         gE[ix].sq = FlowAt(StringSubstr(PAIRS[pi], 3, 3), -d, t);
         gE[ix].s4 = fakes;
         gE[ix].afterExt = (extT > 0 && t > extT) ? 1 : 0;
         gE[ix].weekNo = wi;
         gE[ix].firstR = firstR; gE[ix].maxR = maxR; gE[ix].resOld = resOld; gE[ix].resNew = resNew;
         if(firstR == -1) fakes++;
        }
     }
   Comment("");
   WriteEvents();
   WriteSummary();
   Alert("TideTimingStudy done: " + IntegerToString(ArraySize(gE)) + " entries. Files are in the Common\\Files folder.");
  }

void WriteEvents()
  {
   int h = FileOpen("TideTiming_events.csv", FILE_WRITE | FILE_TXT | FILE_COMMON | FILE_ANSI);
   if(h == INVALID_HANDLE) return;
   string days[] = {"Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat"};
   FileWriteString(h, "pair,dir,trigger,day,hour_server,s1_sweep,s2_h4,s3_base,s3_quote,s4_fakes_before,after_week_extreme,first,maxR,result_old,result_new\n");
   for(int k = 0; k < ArraySize(gE); k++)
      FileWriteString(h, PAIRS[gE[k].pair] + "," + (gE[k].dir > 0 ? "BUY" : "SELL") + "," + (gE[k].type == 2 ? "CHoCH" : "BOS") + "," + days[gE[k].dow] + "," +
                      IntegerToString(gE[k].hour) + "," + IntegerToString(gE[k].s1) + "," + IntegerToString(gE[k].s2) + "," + IntegerToString(gE[k].sb) + "," +
                      IntegerToString(gE[k].sq) + "," + IntegerToString(gE[k].s4) + "," + IntegerToString(gE[k].afterExt) + "," +
                      (gE[k].firstR > 0 ? "2R" : (gE[k].firstR < 0 ? "stop" : "none")) + "," + DoubleToString(gE[k].maxR, 2) + "," +
                      DoubleToString(gE[k].resOld, 2) + "," + DoubleToString(gE[k].resNew, 2) + "\n");
   FileClose(h);
  }

// one line of the summary for the entries that pass 'keep'
string Line(const string name, const bool &keep[])
  {
   int n = 0, win = 0; double so = 0, sn = 0;
   for(int k = 0; k < ArraySize(gE); k++)
     {
      if(!keep[k]) continue;
      n++; if(gE[k].firstR > 0) win++; so += gE[k].resOld; sn += gE[k].resNew;
     }
   if(n == 0) return StringFormat("%-34s %6d\n", name, 0);
   return StringFormat("%-34s %6d   %5.1f%%   %+6.3f   %+6.3f\n", name, n, 100.0 * win / n, so / n, sn / n);
  }

void WriteSummary()
  {
   int N = ArraySize(gE);
   bool keep[]; ArrayResize(keep, N);
   string out = "TIDE TIMING STUDY  (" + IntegerToString(InpYears) + " years, weeks with net move >= " + DoubleToString(InpMinNetPct, 0) + "% of average range)\n";
   out += "Direction = each week's real move (hindsight), so this measures TIMING only.\n";
   out += "win = 2R reached before the stop.  avgR old = TP 2R + breakeven at 1R.  avgR new = 90% at 2R, runner to 4R.\n\n";
   out += StringFormat("%-34s %6s   %6s   %6s   %6s\n", "GROUP", "n", "win", "avgR old", "avgR new");
   for(int k = 0; k < N; k++) keep[k] = true; out += Line("ALL entries with the week's move", keep);
   for(int k = 0; k < N; k++) keep[k] = gE[k].type == 2; out += Line("  CHoCH", keep);
   for(int k = 0; k < N; k++) keep[k] = gE[k].type == 1; out += Line("  BOS", keep);
   out += "\nBY DAY (server time)\n";
   string days[] = {"Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat"};
   for(int dd = 0; dd <= 5; dd++) { for(int k = 0; k < N; k++) keep[k] = gE[k].dow == dd; out += Line("  " + days[dd], keep); }
   out += "\nSIGN 1: early fake-out already swept and reclaimed (H4)\n";
   for(int k = 0; k < N; k++) keep[k] = gE[k].s1 == 1; out += Line("  yes", keep);
   for(int k = 0; k < N; k++) keep[k] = gE[k].s1 == 0; out += Line("  no", keep);
   out += "\nSIGN 2: H4 structure already with the move\n";
   for(int k = 0; k < N; k++) keep[k] = gE[k].s2 == 1; out += Line("  yes", keep);
   for(int k = 0; k < N; k++) keep[k] = gE[k].s2 == 0; out += Line("  no", keep);
   out += "\nSIGN 3: both currencies moving the trade's way in N of their 7 pairs today\n";
   for(int th = 3; th <= 7; th++) { for(int k = 0; k < N; k++) keep[k] = gE[k].sb >= th && gE[k].sq >= th; out += Line("  both >= " + IntegerToString(th), keep); }
   for(int k = 0; k < N; k++) keep[k] = gE[k].sb < 4 || gE[k].sq < 4; out += Line("  either below 4", keep);
   out += "\nSIGN 4: fake-outs (stopped signals) on this pair earlier in the week\n";
   for(int f = 0; f <= 3; f++) { for(int k = 0; k < N; k++) keep[k] = (f < 3 ? gE[k].s4 == f : gE[k].s4 >= 3); out += Line("  " + (f < 3 ? IntegerToString(f) : "3+"), keep); }
   out += "\nCOMBINATIONS\n";
   for(int k = 0; k < N; k++) keep[k] = gE[k].s1 == 1 && gE[k].s2 == 1; out += Line("  sweep + H4", keep);
   for(int k = 0; k < N; k++) keep[k] = gE[k].s2 == 1 && gE[k].sb >= 5 && gE[k].sq >= 5; out += Line("  H4 + basket>=5", keep);
   for(int k = 0; k < N; k++) keep[k] = gE[k].s1 == 1 && gE[k].sb >= 5 && gE[k].sq >= 5; out += Line("  sweep + basket>=5", keep);
   for(int k = 0; k < N; k++) keep[k] = gE[k].s1 == 1 && gE[k].s2 == 1 && gE[k].sb >= 5 && gE[k].sq >= 5; out += Line("  sweep + H4 + basket>=5", keep);
   out += "\nHINDSIGHT CHECK (not usable live): entry after the week's extreme against the move was made\n";
   for(int k = 0; k < N; k++) keep[k] = gE[k].afterExt == 1; out += Line("  after the extreme (real move)", keep);
   for(int k = 0; k < N; k++) keep[k] = gE[k].afterExt == 0; out += Line("  before it (fake-out zone)", keep);
   out += "  -> a good sign is one whose 'yes' group looks like the 'after the extreme' line.\n";
   // how often did the sign say yes in each zone
   int a1 = 0, b1 = 0, na = 0, nb = 0;
   for(int k = 0; k < N; k++) { if(gE[k].afterExt == 1) { na++; if(gE[k].s1 == 1 && gE[k].s2 == 1) a1++; } else { nb++; if(gE[k].s1 == 1 && gE[k].s2 == 1) b1++; } }
   if(na > 0 && nb > 0) out += StringFormat("  sweep + H4 said yes on %.0f%% of real-move entries and %.0f%% of fake-out-zone entries\n", 100.0 * a1 / na, 100.0 * b1 / nb);
   // day the week's extreme against the move formed
   out += "\nRUNNER: how far winners went (max R before the stop), share of 2R winners reaching:\n";
   int w2 = 0, w3 = 0, w4 = 0, w5 = 0;
   for(int k = 0; k < N; k++) if(gE[k].firstR > 0) { w2++; if(gE[k].maxR >= 3) w3++; if(gE[k].maxR >= 4) w4++; if(gE[k].maxR >= 5) w5++; }
   if(w2 > 0) out += StringFormat("  3R %.0f%%   4R %.0f%%   5R %.0f%%   (of %d winners)\n", 100.0 * w3 / w2, 100.0 * w4 / w2, 100.0 * w5 / w2, w2);
   int h = FileOpen("TideTiming_summary.txt", FILE_WRITE | FILE_TXT | FILE_COMMON | FILE_ANSI);
   if(h == INVALID_HANDLE) return;
   FileWriteString(h, out);
   FileClose(h);
   Print(out);
  }
//+------------------------------------------------------------------+
