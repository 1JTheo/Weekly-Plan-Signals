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
