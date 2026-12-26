# TideEA — the Market Tide Monitor, traded by an EA

Standalone. No Challenge Guardian or other tool needed. Separate from WeeklyPlanEA in this repo.

## How it works
1. The Tide Monitor scheduled task refreshes the market picture Mon–Fri (00:47, 08:47, 13:47 and 18:47 Tallinn) and writes `tide/tide_plan.txt`.
2. `TideEA` downloads the plan every 10 minutes. If the plan is older than its `valid_until_utc` (30 hours), it opens nothing new.
3. **Weekly (tide):** for every pair, tide gap = tide score of base minus quote. Gap of 3 or more = one allowed direction. No hedging.
4. **Daily (force lines):**
   - all 3 lines agree → **FULL** risk, the chosen trigger
   - month line not against the tide, but the week line is → **PULLBACK** risk, CHoCH or pullback entries only (no BOS)
   - month line against the tide → no trades
   - crowd at an extreme on our side → FULL is lowered to PULLBACK
5. **Pairs (prop accounts):** best 3 (FULL first, then biggest gap), never more than 2 trades leaning the same way on one currency.
   **Pairs (My Personal Account):** every pair in the Tide Monitor's Force lines "All 3 agree" tab (any of the 28 majors and crosses where tide, month and week all point the same way). Full risk only, no pullback days, no currency limit, no pair limit. The loss limits still cap how much can be open at once.
6. **Entry:** on the entry chart (M30 default), closed bars only. CHoCH = first break against the current structure; BOS = break with it; pullback = dip through the 20 EMA that closes back with the trend. Stop beyond the swing that made the break (+0.2 ATR), target 2R, stop to entry at 1R.

7. **Week move used up (v1.40):** once a pair has given its move for the week, the EA leaves it alone until the new week starts.
   It never trades the move back the other way (that stays manual), and a lock blocks both directions on that pair for the rest of the week.
   Open trades keep their own stop, target and breakeven. Pick ONE source in the setting *Who decides the week's move is done*:
   - **EA lock** (default): measures how far the pair has moved in the plan direction since this week's open, at its furthest point,
     in average daily ranges (20 days). From **2.0** average days new trades use **half risk**; at **2.5** the pair is locked for the week.
     Also locks a pair after **2 losses in a row** this week. (A normal week moves about 2–2.5 average days in total.)
   - **Tide Monitor pause lines:** the scheduled task writes `pause=NZDUSD,reason` when its research says a pair's move for the week is done.
     The EA locks that pair for the rest of the week, even if a later plan drops the line.
   - **Off:** no lock (v1.30 behaviour).
   Every lock is shown on the panel and written to `Common\Files\TideEA_locks.csv` (time, pair, reason, how far it had moved, price).
   Run each mode for a few weeks and compare: missed continuation vs. losses avoided.

## Risk per trade
| Account | All 3 agree | Pullback day |
|---|---|---|
| Prop challenge | 0.5% | 0.25% |
| My Personal Account | 1.0% | not traded |

Risk is cut automatically if it would bring the account within 0.5% of any loss limit.

## Built-in account rules
| Profile | Daily | Max | Target P1/P2 | Weekend |
|---|---|---|---|---|
| FTMO 2-Step | 5% of size | 10% | 10 / 5 | – |
| FTMO 1-Step | 3% | 10% | 10 | – |
| The5ers High Stakes | 5% of day start | 10% | 8 / 5 | – |
| FundedNext 2-Step | 5% | 10% | 8 / 5 | flat when funded |
| FundedNext 1-Step | 3% | 6% | 10 | flat when funded |
| FundingPips 2-Step | 5% of day start | 10% | 8 / 5 | – |
| FundingPips 1-Step | 3% of day start | 6% | 10 | – |
| My Personal Account | 4% of day start, weekly 8% | 15% trailing from peak | – | – |
| Custom | inputs | inputs | inputs | – |

At a limit it closes its trades and stops until the next day / week (or for good at max loss or target).
Check the numbers against your firm's dashboard; firms change rules.

## Install
1. Copy `TideEA.mq5` to `MQL5/Experts/`, compile in MetaEditor (F7), send any errors to Claude.
2. Tools → Options → Expert Advisors: allow algo trading and WebRequest for `https://raw.githubusercontent.com`.
3. Attach to ONE chart (any symbol). Pick the profile and phase. Set the suffix if your broker uses one.

## Testing honestly
The plan has no history, so it can't be backtested. In the Strategy Tester use **Random direction** to measure the entry trigger alone,
or copy a plan to `Common\Files\tide_plan_test.txt`. Live: run on demo for 8–12 weeks; every trade is logged to `Common\Files\TideEA_log.csv`.
Compare against a second demo copy set to **Random direction** with a different magic number. If the plan doesn't beat random, it is not an edge.

## Files
- `TideEA.mq5` — the EA
- `tide_plan.txt` — the current plan (written by the scheduled task)
- `make_tide_plan.py` — builds and checks the plan from the Tide Monitor snapshot

## Weekly moves (v1.50)
- The EA measures, from your broker's weekly candles, each pair's average weekly **range** (high to low) and **net** move (open to close) over the last 12 finished weeks, plus this week so far, and the same per currency (averaged over its 7 pairs).
- Shown on the chart in a second panel (focus pairs and all 8 currencies, with "USED" = this week's range as % of an average week).
- Optional: with a GitHub token set, the EA sends `tide/weekly_moves.json` here every 2 hours, and a scheduled task copies it onto the Tide Monitor page ("Weekly moves" section).
  Token: GitHub → Settings → Developer settings → Fine-grained tokens → only this repository, permission Contents: Read and write, an expiry date. Also add `https://api.github.com` to MT5's WebRequest list.

## v1.60: prop picks come only from "All 3 agree"
- Prop accounts now consider only pairs in the Tide Monitor's "All 3 agree" tab (tide, month and week all point the same way). From those: tide gap 3 or more, best 3 by gap, max 2 trades leaning the same way on one currency. A crowd at an extreme still lowers a pick to pullback risk (0.25%).
- The old "pullback day" pairs (week line against the tide) are no longer traded on prop accounts. Fewer than 3 picks is normal when not enough agreeing pairs pass the gap and currency rules.

## v1.70: festive pause (Christmas and New Year)
- No new trades from Dec 21 to Jan 3 (UTC). Inputs: InpHoliday, InpHolFromDec, InpHolToJan.
- Open trades are closed at 12:00 UTC on Dec 24 and Dec 31 (or the Friday before, if those fall on a weekend), before the early closes. Inputs: InpHolClose, InpHolCloseHour.
- Why: banks closed or half-staffed, thin liquidity, wide spreads and gaps; the big players behind the tide are mostly away.
- The dashboard shows "Festive pause" while it is on; the Tide Monitor page shows the same notice.

## v1.80: thin-market days (holidays)
- Bank holidays: each hour the EA reads today's holidays from the MT5 calendar. A pair pauses (no new trades) when either of its currencies has a bank holiday. EUR counts only euro-area-wide days and Germany/France. Input: InpBankHol.
- Good Friday and Easter Monday: all pairs pause (Easter computed by the EA). Input: InpEaster.
- Friday after US Thanksgiving: USD pairs pause. Input: InpThanks.
- Open trades are not closed on these days; they keep their SL/TP/breakeven.
- Why: no real liquidity, so breaks and CHoCHs are mostly false signals and stop sweeps.
- The calendar is not available in the Strategy Tester, so backtests ignore the bank-holiday block (Easter and Thanksgiving still apply).

## v1.90: partial take profit, runner, shadow log (learning loop)
### Exit
- TP is now a runner target: InpTPFinal (default 4R, use 3 to 5).
- At InpRR (2R) the EA closes InpPartialPct (90%) of the trade.
- Breakeven at 1R stays. After the partial, the stop stays at entry until price is InpLockPips (15 pips) past the 2R level, then it moves to the 2R level.
- A lot too small to split is closed whole at 2R, as before. InpPartialPct = 0 gives the old exit (single TP at InpRR).

### Shadow log (never trades)
- On every closed M30 bar, for each pair in the All 3 agree tab, if a BOS, CHoCH or pullback fires in the tide direction, the EA records it, traded or not, with the "ready" signs:
  - s1_sweep: this week price took out a previous day's high (sell) or low (buy) and the last H4 closed back inside (the early fake-out is done).
  - s2_h4: H4 structure already points the tide's way.
  - s3_base / s3_quote: how many of each currency's 7 pairs move the trade's way today.
  - s4_losses_wk / s4_fakes_wk: losing trades and shadow stop-outs on this pair earlier this week.
- It then follows each one on M5 bars: first (2R or stop first), hours_to_2R, maxR (before the original stop), maxR_runner (before price came back to entry after 1R), ended_by (stop, time, 6R).
- Files: Common\Files\TideEA_shadow_<login>.csv; open records survive restarts (TideEA_shadow_open_*.txt).
- Uploads every InpUploadHours to tide/logs/shadow_<login>.csv and tide/logs/trades_<login>_<magic>.csv (closed trades with result in R). Needs the GitHub token and https://api.github.com in WebRequest.

### Timing study (TideTimingStudy.mq5, a script)
- Replays years of M30 history on the 28 pairs. Each week's real move (hindsight) stands in for a correct Tide call, so it measures timing only.
- For each BOS/CHoCH in the week's direction it records the same signs, whether the entry came before or after the week's extreme against the move, and the result with the old exit (2R + breakeven) and the new exit (90% at 2R + runner).
- Output: Common\Files\TideTiming_summary.txt and TideTiming_events.csv.

### Weekly review
- A scheduled task runs Saturdays 11:17 Tallinn. It reads tide/logs/, writes tide/reports/review_YYYY-MM-DD.md and proposes at most one change, only when the evidence is strong (100+ rows, +8 win-rate points in both halves of the data). The EA is changed only after Joseph approves.

## v1.91: trading days
- From Joseph's manual review: the real move mostly comes Tuesday to Thursday; pairs that join "All 3 agree" on Thursday or Friday can still move before the week ends.
- Rule (InpDayGate, on): no Monday entries; Tuesday to Thursday normal; Friday only for pairs that joined All 3 agree on Thursday or Friday. InpMonNew lets a pair that joined on Monday itself trade on Monday (off by default).
- The EA remembers when each pair joined the tab this week (first plan of the week counts as joining). A pair that drops out and comes back counts as new from its return.
- The shadow log still records Monday and Friday triggers, with joined_day and hours_since_joined, so the weekly review can check the rule.
- Note: the first time the EA runs mid-week, every pair counts as joining that day.

## v1.92: fake-out limit (from the timing study)
- Timing study (3 years, 28 pairs, 19,185 entries; see the project doc "Tide timing study results"): the number of earlier fake-outs on a pair that week is the strongest sign. 0 fake-outs: 52.8% win, +0.44R; 1: 46.9%, +0.32R; 2+: about 41%, +0.16R. Better on 28 of 28 pairs.
- Rule (InpMaxFakes = 2): after 2 BOS/CHoCH signals in the tide direction hit their stop before 2R this week (traded or not, counted by the shadow log), the pair takes no new trades until next week. Needs InpShadow on. Counts survive restarts.
- The v1.91 day rule is now off by default (InpDayGate = false): the first signal of the week was the best entry even on Monday (54% with no earlier fake-out); the Monday losses were mostly second and third attempts.

## v1.93: partial close 50% (all accounts)
- Timing study second run: of trades reaching 2R, the runner ended back at entry 24.6%, at the 2R lock 41.0%, at 4R 34.3% (average 2.19R vs 2.0R). Average per trade: close 100% +0.268R, 90% +0.275R, 50% +0.301R (+12%), 0% +0.334R.
- Default InpPartialPct is now 50 on every account (Joseph's choice: prop and personal alike). The runner never adds losses: the stop is at entry by then.
