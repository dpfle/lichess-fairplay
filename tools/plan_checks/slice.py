"""Stage: WRANGLE (data processing, outcome-free).

Stream a byte-prefix of a Lichess .pgn.zst dump from stdin; write one TSV row per game (all speeds).
Header-only plus a ply count from movetext. Does NOT keep Termination except Abandoned/Normal/Time flags
(no rules-infraction tabulation before prereg freeze)."""
import sys, io, re, time, zstandard
CMT = re.compile(r"\{[^}]*\}")
MOVENO = re.compile(r"^\d+\.(\.\.)?$")
RES = {"1-0", "0-1", "1/2-1/2", "*"}
def plies(mt):
    mt = CMT.sub(" ", mt)
    n = 0
    for t in mt.split():
        if MOVENO.match(t) or t in RES: continue
        if re.match(r"^\d+\.", t): t = re.sub(r"^\d+\.+", "", t)
        if t: n += 1
    return n
cols = ["id","event","white","black","result","date","time","welo","belo","wdiff","bdiff","wtitle","btitle","tc","term","plies"]
out = sys.stdout
out.write("\t".join(cols) + "\n")
dctx = zstandard.ZstdDecompressor(max_window_size=2**31)
reader = io.TextIOWrapper(dctx.stream_reader(sys.stdin.buffer, read_across_frames=True), encoding="utf-8", errors="replace")
h = {}; mt = []; n = 0; t0 = time.time()
def flush():
    global n
    if not h: return
    term = h.get("Termination", "")
    term = term if term in ("Normal", "Time forfeit", "Abandoned") else ("other" if term else "")
    row = [h.get("Site","").rsplit("/",1)[-1], h.get("Event",""), h.get("White",""), h.get("Black",""), h.get("Result",""),
           h.get("UTCDate",""), h.get("UTCTime",""), h.get("WhiteElo",""), h.get("BlackElo",""),
           h.get("WhiteRatingDiff",""), h.get("BlackRatingDiff",""), h.get("WhiteTitle",""), h.get("BlackTitle",""),
           h.get("TimeControl",""), term, str(plies(" ".join(mt)))]
    out.write("\t".join(r.replace("\t"," ") for r in row) + "\n"); n += 1
try:
    for line in reader:
        if line.startswith("[Event "):
            flush(); h = {}; mt = []
        if line.startswith("["):
            m = re.match(r'\[(\w+) "(.*)"\]', line)
            if m: h[m.group(1)] = m.group(2)
        elif line.strip():
            mt.append(line.strip())
except (zstandard.ZstdError, EOFError) as e:
    sys.stderr.write(f"stream ended: {e}\n")
# drop the last (possibly truncated) game
sys.stderr.write(f"games={n} secs={time.time()-t0:.0f}\n")
