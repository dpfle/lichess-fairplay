# Stage: DESCRIBE (descriptive summaries, outcome-free).
import json, os, glob, numpy as np, pandas as pd
users = [l.strip() for l in open("data/apisample_users.csv")]
JUNE = pd.Timestamp("2025-06-01", tz="UTC").value//10**6
recs, games = [], []
for u in users:
    fa, fb = f"cache/{u}_first.ndjson", f"cache/{u}_rapid.ndjson"
    if not (os.path.exists(fa) and os.path.exists(fb)): continue
    ta, tb = open(fa).read(), open(fb).read()
    if ta.startswith("HTTP") or tb.startswith("HTTP"):
        recs.append(dict(user=u, status="unavailable")); continue
    g0 = json.loads(ta.splitlines()[0]) if ta.strip() else None
    new = g0 is not None and g0["createdAt"] >= JUNE - 6*3600*1000 and g0["speed"] == "rapid"
    prior = g0 is not None and g0["createdAt"] < JUNE - 6*3600*1000
    first_nonrapid = g0 is not None and not prior and g0["speed"] != "rapid"
    uid = u.lower(); rows = []
    for line in tb.splitlines():
        g = json.loads(line)
        side = "white" if g["players"]["white"].get("user", {}).get("id") == uid else "black"
        osd = "black" if side == "white" else "white"
        me, op = g["players"][side], g["players"][osd]
        if op.get("user", {}).get("title") == "BOT": continue
        sc = 0.5 if "winner" not in g else (1.0 if g["winner"] == side else 0.0)
        rows.append(dict(user=u, t=g["createdAt"], r=me.get("rating"), ro=op.get("rating"), d=me.get("ratingDiff"),
                         prov=me.get("provisional", False), score=sc, source=g.get("source"), status=g["status"],
                         plies=len(g.get("moves", "").split()), tc=f'{g.get("clock",{}).get("initial")}+{g.get("clock",{}).get("increment")}'))
    gm = pd.DataFrame(rows)
    if len(gm): gm = gm.sort_values("t"); gm["idx"] = np.arange(1, len(gm)+1); games.append(gm)
    recs.append(dict(user=u, status="ok", new=new, prior=prior, first_nonrapid=first_nonrapid, n=len(gm)))
R = pd.DataFrame(recs); G = pd.concat(games)
R.to_csv("data/api_users.csv", index=False); G.to_csv("data/api_games.csv", index=False)
print("sampled", len(users), "fetched", len(R), "unavailable (404, closed or similar)", (R.status=="unavailable").sum())
ok = R[R.status=="ok"]
print("prior game in 3-month lookback:", ok.prior.mean().round(3), "| first observed game non-rapid (no prior):", ok.first_nonrapid.mean().round(3), "| new & rapid-first:", ok.new.mean().round(3))
E = ok[ok.new]
print("eligible-new n =", len(E))
for N in (10,15,20,30,50,60):
    print(f"  reach N={N} rapid (non-BOT) games by 2025-08-31: {(E.n>=N).mean():.3f}")
print("  games quantiles (capped at 60):", E.n.quantile([.25,.5,.75,.9]).to_dict())
G = G[G.user.isin(E.user)]
print("missing ratingDiff share:", G.d.isna().mean().round(4), "| first game rating==1500 share:", (G[G.idx==1].r==1500).mean().round(3))
print("source of first 10 games:", G[G.idx<=10].source.value_counts(normalize=True).round(3).to_dict())
print("source of game 1:", G[G.idx==1].source.value_counts(normalize=True).round(3).to_dict())
# rating convergence
dec = G.groupby("idx").agg(med_absdiff=("d", lambda x: x.abs().median()), prov=("prov", "mean"), n=("d", "size"))
print(dec.loc[[1,2,3,5,8,10,12,15,20,25,30,40,50]].round(2).to_string())
out = []
for K in (5,10,15):
    for u, gm in G.groupby("user"):
        if len(gm) < K: continue
        k = gm[gm.idx <= K]
        E_ = 1/(1+10**(-(k.r-k.ro)/400))
        after = gm.iloc[K-1].r + (gm.iloc[K-1].d or 0)
        S20 = gm.iloc[19].r + (gm.iloc[19].d or 0) if len(gm) >= 20 else np.nan
        sandbag = ((k.score==0) & (k.plies<=10) & k.status.isin(["resign","timeout","outoftime"])).sum()
        out.append(dict(K=K, user=u, A=(1-k.score).sum(), Aa=(E_-k.score).sum(), losses=(k.score==0).sum(),
                        score=k.score.mean(), after=after, S20=S20, tour=k.source.isin(["arena","swiss"]).mean(),
                        swiss=(k.source=="swiss").mean(), pool=(k.source=="pool").mean(), sandbag=sandbag, reach20=len(gm)>=20))
X = pd.DataFrame(out); X.to_csv("data/api_exposure.csv", index=False)
for K, x in X.groupby("K"):
    print(f"\nK={K}: accounts {len(x)}; A mean {x.A.mean():.2f} sd {x.A.std():.2f}; Aa mean {x.Aa.mean():.2f} sd {x.Aa.std():.2f}; corr(A,Aa) {x[['A','Aa']].corr().iloc[0,1]:.2f}")
    print(f"   engine-like: score>=0.9 {(x.score>=0.9).mean():.3f}; rating after K>=1900 {(x.after>=1900).mean():.3f}; either {((x.score>=0.9)|(x.after>=1900)).mean():.3f}; stricter 0.8/1800 {((x.score>=0.8)|(x.after>=1800)).mean():.3f}")
    print(f"   tournament share mean {x.tour.mean():.3f}; any tournament game {(x.tour>0).mean():.3f}; all-tournament {(x.tour==1).mean():.3f}; pool share mean {x.pool.mean():.3f}")
    print(f"   sandbag screen (>=3 quick losses): {(x.sandbag>=3).mean():.3f}; >=1: {(x.sandbag>=1).mean():.3f}")
    y = x.dropna(subset=["S20"])
    if len(y) > 20:
        b = np.polyfit(y.S20, y.A, 1); res = y.A - np.polyval(b, y.S20)
        b2 = np.polyfit(y.S20, y.A, 3); res2 = y.A - np.polyval(b2, y.S20)
        print(f"   among reach-20 (n={len(y)}): sd(A)={y.A.std():.2f}, sd(A|S20) linear={res.std():.2f}, cubic={res2.std():.2f}; corr(A,S20)={y[['A','S20']].corr().iloc[0,1]:.2f}")
    lo = x[x.score <= 0.2]
    if len(lo): print(f"   floor check: accounts with score<=0.2 (n={len(lo)}): A mean {lo.A.mean():.2f}; Aa mean {lo.Aa.mean():.2f}; Aa sd {lo.Aa.std():.2f}; Aa rank pct among all {lo.Aa.rank().mean():.0f}")
    print("   P(reach 20) by A tertile:", x.groupby(pd.qcut(x.A, 3, duplicates='drop'), observed=True).reach20.mean().round(2).to_dict())
