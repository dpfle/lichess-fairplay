# Stage: DESCRIBE (outcome-free; PGN headers only, no ban/ToS/closure data, Termination unused)
# studies/precision/tc_share.awk
#
# Which time control do NEW Lichess accounts play? Input: the TSV that
# pipeline/fairplay/pgn_headers.awk writes (columns: file_seq game_id ts perf
# event_kind event_rated tournament_id white black white_elo black_elo
# white_diff black_diff white_title black_title result termination tc_base
# tc_inc plies), SORTED by ts then game_id, from a byte slice at the start of an
# out-of-cohort month.
#
# A perf is FRESH for a player if the player's first game in that perf with a
# RatingDiff starts at exactly 1500 and moves the rating by >= 100 points (the
# RD-500 signature; an established rating that happens to sit at 1500 moves
# by about 5). A player is a LIKELY NEW ACCOUNT if every perf they play in the
# slice is fresh: any game at an established rating, in any perf, excludes them.
# Residual error: an established account whose only games in the slice are in
# perfs it never played before still passes (not checkable from headers).
#
# Counted: likely new accounts whose first game falls in the first `entry`
# hours of the slice and that carry no BOT title. Follow-up = `follow` hours
# from each account's first game (the slice must cover entry + follow hours).
# Output: per perf, the number of such accounts whose FIRST game is in that
# perf, and the number reaching 10 and 20 games in that same perf within the
# follow-up; plus all games in the slice by perf, for scale.
#
# Usage: LC_ALL=C mawk -v entry=24 -v follow=48 -f tc_share.awk sorted.tsv

BEGIN { FS = OFS = "\t"; if (entry == "") entry = 24; if (follow == "") follow = 48; t0 = "" }

function secs(ts,    d) {          # "YYYY-MM-DD HH:MM:SS" or ISO "T" -> seconds since month start
    gsub(/[-:T]/, " ", ts); split(ts, d, " ")
    return ((d[3] - 1) * 24 + d[4]) * 3600 + d[5] * 60 + d[6]
}

function side(p, elo, diff, title, perf, t,    k) {
    if (p == "" || p == "?") return
    if (title == "BOT") bot[p] = 1
    if (!(p in first_t)) { first_t[p] = t; first_perf[p] = perf }
    k = p SUBSEP perf
    if (!(k in fresh)) {
        if (diff != "") fresh[k] = (elo == 1500 && (diff >= 100 || diff <= -100)) ? 1 : 0
        else if (elo != 1500) fresh[k] = 0
    }
    if ((k in fresh) && fresh[k] == 0) estab[p] = 1
    if (t - first_t[p] < follow * 3600) n_in[k]++
}

{
    t = secs($3); if (t0 == "") t0 = t; tmax = t
    games[$4]++
    side($8, $10, $12, $14, $4, t)
    side($9, $11, $13, $15, $4, t)
}

END {
    span = (tmax - t0) / 3600
    if (span < entry + follow) printf "WARNING: slice spans %.1f h < entry + follow = %d h\n", span, entry + follow > "/dev/stderr"
    for (p in first_t) {
        if (p in estab || p in bot) continue
        if (first_t[p] - t0 >= entry * 3600) continue
        k = p SUBSEP first_perf[p]
        if (!(k in fresh) || fresh[k] != 1) continue
        f = first_perf[p]; nnew[f]++
        if (n_in[k] >= 10) r10[f]++
        if (n_in[k] >= 20) r20[f]++
    }
    print "perf", "games_in_slice", "new_accounts_first_game", "reach10_same_perf", "reach20_same_perf"
    for (f in games) print f, games[f], nnew[f] + 0, r10[f] + 0, r20[f] + 0
    printf "# slice span %.1f h; entry %d h; follow-up %d h\n", span, entry, follow
}
