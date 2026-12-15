#!/usr/bin/env python3
"""Build tide/tide_plan.txt for TideEA from the Tide Monitor snapshot.

Usage:
  python3 tide/make_tide_plan.py snapshot.json tide/tide_plan.txt
  python3 tide/make_tide_plan.py --check tide/tide_plan.txt

snapshot.json is the Tide Monitor's "snap/latest" document: either {"data": {...}} or the data object itself.
It must contain asOfISO, cur (8 currencies with cb, inv, tr, mo, wk, pct) and optionally
blocks: [{"from_utc": ISO, "to_utc": ISO, "ccy": "USD", "ev": "Fed decision"}]
and pause: [{"p": "NZD/USD", "why": "week move done"}] (pairs whose move for the week looks finished;
TideEA obeys these only when its exhaustion setting is "Tide Monitor pause lines").
"""
import json, sys, re
from datetime import datetime, timedelta, timezone

CCY = ["USD", "EUR", "GBP", "JPY", "CHF", "CAD", "AUD", "NZD"]
VALID_HOURS = 30


def iso(dt):
    return dt.astimezone(timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")


def parse_iso(s):
    s = s.strip().replace("Z", "+00:00")
    dt = datetime.fromisoformat(s)
    if dt.tzinfo is None:
        dt = dt.replace(tzinfo=timezone.utc)
    return dt


def clamp(v, lo, hi):
    return max(lo, min(hi, int(round(float(v)))))


def build(snap):
    d = snap.get("data", snap)
    gen = parse_iso(d["asOfISO"])
    cur = {c["c"]: c for c in d["cur"]}
    missing = [c for c in CCY if c not in cur]
    if missing:
        raise SystemExit("missing currencies: " + ",".join(missing))
    as_of = re.sub(r"[\n=]", " ", str(d.get("asOf", ""))).strip()[:60]
    lines = ["version=1", "generated_utc=" + iso(gen), "valid_until_utc=" + iso(gen + timedelta(hours=VALID_HOURS)),
             "as_of=" + as_of,
             "# ccy=CODE,tide(cb+inv+tr),month,week,crowd_pct,cb,inv,tr"]
    for c in CCY:
        x = cur[c]
        tide = clamp(x["cb"], -2, 2) + clamp(x["inv"], -2, 2) + clamp(x["tr"], -1, 1)
        lines.append("ccy=%s,%d,%d,%d,%d,%d,%d,%d" % (c, tide, clamp(x["mo"], -2, 2), clamp(x["wk"], -2, 2), clamp(x.get("pct", 50), 0, 100),
                                                     clamp(x["cb"], -2, 2), clamp(x["inv"], -2, 2), clamp(x["tr"], -1, 1)))
    lines.append("# block=from_utc,to_utc,CCY,event")
    for b in d.get("blocks", []):
        f, t = parse_iso(b["from_utc"]), parse_iso(b["to_utc"])
        if t < gen or t <= f:
            continue
        ccy = b["ccy"].upper()
        if ccy not in CCY and ccy != "ALL":
            continue
        ev = re.sub(r"[,\n=]", " ", str(b.get("ev", ""))).strip()[:60]
        lines.append("block=%s,%s,%s,%s" % (iso(f), iso(t), ccy, ev))
    lines.append("# pause=PAIR,reason  (the Tide Monitor thinks this pair's move for the week is done)")
    seen = set()
    for x in d.get("pause", []) or []:
        p = x.get("p", "") if isinstance(x, dict) else str(x)
        p = re.sub(r"[^A-Za-z]", "", p).upper()
        if len(p) != 6 or p[:3] not in CCY or p[3:] not in CCY or p[:3] == p[3:] or p in seen:
            continue
        seen.add(p)
        why = re.sub(r"[,\n=]", " ", str(x.get("why", "") if isinstance(x, dict) else "")).strip()[:60]
        lines.append("pause=%s,%s" % (p, why))
    lines.append("end=1")
    return "\n".join(lines) + "\n"


def check(txt):
    errs = []
    ls = [l for l in txt.splitlines() if l and not l.startswith("#")]
    if not ls or ls[0] != "version=1":
        errs.append("first line must be version=1")
    if not ls or ls[-1] != "end=1":
        errs.append("last line must be end=1")
    ccys = [l for l in ls if l.startswith("ccy=")]
    seen = set()
    for l in ccys:
        f = l[4:].split(",")
        if len(f) not in (5, 8) or f[0] not in CCY:
            errs.append("bad ccy line: " + l); continue
        seen.add(f[0])
        try:
            t, m, w, p = map(int, f[1:5])
            if len(f) == 8 and sum(map(int, f[5:8])) != t:
                errs.append("tide is not cb+inv+tr: " + l)
            if not (-5 <= t <= 5 and -2 <= m <= 2 and -2 <= w <= 2 and 0 <= p <= 100):
                errs.append("value out of range: " + l)
        except ValueError:
            errs.append("not a number: " + l)
    if seen != set(CCY):
        errs.append("need all 8 currencies, have " + ",".join(sorted(seen)))
    for l in ls:
        if l.startswith("pause="):
            p = l[6:].split(",")[0]
            if len(p) != 6 or p[:3] not in CCY or p[3:] not in CCY:
                errs.append("bad pause line: " + l)
    for k in ("generated_utc=", "valid_until_utc="):
        v = [l for l in ls if l.startswith(k)]
        if len(v) != 1:
            errs.append("need one " + k)
        else:
            try:
                parse_iso(v[0][len(k):])
            except ValueError:
                errs.append("bad time: " + v[0])
    return errs


if __name__ == "__main__":
    if len(sys.argv) == 3 and sys.argv[1] == "--check":
        e = check(open(sys.argv[2]).read())
        print("OK" if not e else "\n".join(e))
        sys.exit(1 if e else 0)
    if len(sys.argv) != 3:
        print(__doc__); sys.exit(2)
    out = build(json.load(open(sys.argv[1])))
    e = check(out)
    if e:
        print("\n".join(e)); sys.exit(1)
    open(sys.argv[2], "w").write(out)
    print(out)
    print("OK")
