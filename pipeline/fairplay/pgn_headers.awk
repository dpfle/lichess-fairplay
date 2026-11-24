# pgn_headers.awk: Lichess PGN (headers, optionally movetext) -> one TSV row per game.
# Stage: WRANGLE (data processing, outcome-free). Used by `fairplay extract`.
#
# Portable POSIX awk; tested with mawk 1.3.4 (Debian's default awk) and gawk 5,
# which give byte-identical output. Run with LC_ALL=C. Variables (-v):
#   plies = none | rapid | all   count plies from movetext for which games
#                                (needs movetext lines in the input stream)
#   final = 1 | 0                0 = input was cut by a byte cap: never emit the
#                                last game (its movetext may be truncated)
#
# Output columns (tab-separated, no header, empty = missing). Keep in sync with
# COLUMNS in extract.py:
#   file_seq game_id ts perf event_kind event_rated tournament_id
#   white black white_elo black_elo white_diff black_diff white_title black_title
#   result termination tc_base tc_inc plies
#
# A game starts at its [Event ...] tag. It is emitted when the next game starts,
# or at end of input if it is complete (has a Termination tag, or movetext).
# A game cut off mid-headers by a byte-capped slice is therefore dropped.
#
# Speed: header lines are split on '"', so a tag line costs one array store;
# all parsing happens once per game in emit(). About 1.5M header lines/s per
# core with mawk.

BEGIN {
    FS = "\""; OFS = "\t"
    if (plies == "") plies = "rapid"
    if (final == "") final = 1
    seq = 0; have = 0; np = ""; moves_seen = 0
}

function intval(s) {            # "+7" -> 7, "?" -> "", "1500" -> 1500
    if (substr(s, 1, 1) == "+") s = substr(s, 2)
    if (s ~ /^-?[0-9]+$/) return s
    return ""
}

function clean(s) { gsub(/\t/, " ", s); return s }

function emit(    ev, n, a, i, perf, kind, rated, tid, word, site, ts, dte, tc, tcb, tci, tcp) {
    if (!have) return
    seq++
    # Event: "Rated Rapid game" | "Rated Blitz tournament https://lichess.org/tournament/ID"
    #        "Rapid swiss https://lichess.org/swiss/ID" | "Casual ..." (not in rated dumps)
    ev = v["[Event "]
    n = split(ev, a, " ")
    i = 1; rated = ""
    if (a[1] == "Rated") { rated = 1; i = 2 } else if (a[1] == "Casual") { rated = 0; i = 2 }
    perf = (i <= n) ? a[i] : ""
    word = (i + 1 <= n) ? a[i + 1] : ""
    kind = (word == "game" || word == "tournament" || word == "swiss" || word == "simul") ? word : "other"
    tid = ""
    if (i + 2 <= n && a[i + 2] ~ /^https?:/) { tid = a[i + 2]; sub(/.*\//, "", tid) }
    site = v["[Site "]; sub(/.*\//, "", site)
    dte = v["[UTCDate "]
    if (dte != "") { gsub(/\./, "-", dte); ts = dte " " v["[UTCTime "] } else ts = ""
    tc = v["[TimeControl "]; tcb = ""; tci = ""
    if (tc ~ /^[0-9]+\+[0-9]+$/) { split(tc, tcp, "+"); tcb = tcp[1]; tci = tcp[2] }
    print seq, clean(site), ts, perf, kind, rated, clean(tid), \
          clean(tolower(v["[White "])), clean(tolower(v["[Black "])), \
          intval(v["[WhiteElo "]), intval(v["[BlackElo "]), \
          intval(v["[WhiteRatingDiff "]), intval(v["[BlackRatingDiff "]), \
          clean(v["[WhiteTitle "]), clean(v["[BlackTitle "]), \
          v["[Result "], clean(v["[Termination "]), tcb, tci, np
    have = 0
}

function count_plies(line,    n, k, t, toks) {
    # Lichess movetext is one line. With clocks every ply carries exactly one
    # { ... } comment, so plies = number of "{". Without comments, count SAN
    # tokens after removing move numbers and the result token.
    n = gsub(/\{/, "", line)
    if (n > 0) return n
    gsub(/[0-9]+\.(\.\.)?/, " ", line)
    k = split(line, toks, " ")
    n = 0
    for (t = 1; t <= k; t++)
        if (toks[t] != "1-0" && toks[t] != "0-1" && toks[t] != "1/2-1/2" && toks[t] != "*") n++
    return n
}

/^\[/ {
    if ($1 == "[Event ") {
        emit()
        split("", v)
        have = 1; np = ""; moves_seen = 0
    }
    if (have) v[$1] = $2
    next
}

# Movetext (any non-empty, non-tag line). Only present if the caller kept it.
have && $0 != "" {
    moves_seen = 1
    if (plies == "all" || (plies == "rapid" && v["[Event "] ~ /^(Rated |Casual )?Rapid /)) np = count_plies($0)
}

END {
    if (final && have && (("[Termination " in v) || moves_seen)) emit()
}
