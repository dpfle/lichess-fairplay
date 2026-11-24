# paper/: the write-up

**Stage: REPORT.** One LaTeX paper for the project's thesis: *the fixed 1500 start is bad for
new players, and for Lichess*. It covers Study 1 (early adversity and detected cheating), Study 2
(retention), the self-reported-start simulation, and the round-number result as a supporting
appendix.

**No result is typed into the `.tex` files.** Numbers, tables and figures come from
[`R/export_results.R`](R/export_results.R), which reads the files the study code already writes
and formats them into `generated/`. Anything not exported yet shows as a red placeholder that
names its key or file, so the paper builds at every stage. Blue boxes are notes on prose that can
only be written once the results are in; `\finalversion` in `main.tex` hides them.

## Build

Needs R (base only; `jsonlite` for two round-number numbers) and a TeX Live with `latexmk`
(Debian: `sudo apt install texlive-latex-extra texlive-science latexmk`).

```bash
cd ~/git/lichess-fairplay
make -C paper            # export results, then build paper/main.pdf
make -C paper pdf        # rebuild the PDF only
make -C paper skeleton   # every result as a placeholder (paper/main-skeleton.pdf)
make -C paper demo       # layout test filled with the Study 1 sim-check outputs,
                         # watermarked SIMULATED INPUTS (paper/main-demo.pdf)
make -C paper clean
```

Where the study outputs live is set in the `Makefile` and can be overridden:

| Variable | Default | Written by |
|---|---|---|
| `STUDY1` | `results/study1` | `Rscript R/study1/run_infer.R --out results/study1` |
| `STUDY1_RUN` | `data/study1/cohort_2025-03_05` | `python -m fairplay cohort` (its `report.md` has the flow counts) |
| `RETENTION` | `data/retention/cohort_2025-03_05` | `studies/retention/R/02_describe.R`, `03_infer.R` |
| `SELFREPORT` | `studies/self_report_start/results` | committed (PR 25) |
| `ROUNDS` | `studies/round_numbers/results` | committed (PR 26) |
| `PRECISION` | `studies/precision/results` | committed (`studies/precision/R/precision.R`, `cells.R`) |

For example `make -C paper STUDY1=results/study1_T`. Today the self-report and round-number
parts fill in; Study 1 and Study 2 stay placeholders until their INFER runs exist.

## Layout

| File | What |
|---|---|
| `main.tex` | Title page with a status line per study, then the sections in order |
| `preamble.tex` | Packages, `\res{key}` / `\resulttable` / `\resultfigure` placeholders, the SIMULATED watermark, notation shortcuts |
| `sections/notation.tex` | Global notation table (repo convention), with notes on notation choices |
| `sections/abstract.tex`, `introduction.tex`, `setting.tex`, `data.tex` | Thesis framing, Lichess's rating and pairing rules, data and cohort |
| `sections/study1.tex`, `study2.tex` | Design (from the frozen plans) and results placeholders |
| `sections/selfreport.tex` | The simulation (results exist) |
| `sections/discussion.tex`, `limitations.tex`, `reproducibility.tex` | Policy case, limitations, reproducibility and AI-assistance disclosure |
| `sections/appendix_*.tex` | Round numbers; Study 1 and Study 2 extra tables (incl. the K x N grid); deviations from the pre-registrations |
| `references.bib` | From the repo's literature notes; entries marked `VERIFY` need a check against the publication |
| `R/export_results.R` | Results to `generated/` (see its header) |
| `generated/` | Export output; gitignored |

## The export, briefly

`export_results.R` writes `generated/macros.tex` (`\resdef{s1.or}{1.19}` and so on),
`generated/tables/*.tex` (booktabs tabulars; captions and labels stay in the sections),
`generated/figures/*` (copies of the study figures, plus one figure drawn from the simulation's
CSVs), and `generated/inputs_manifest.csv` with the SHA-256 of every result file it read, which the
paper prints in its reproducibility section. It computes nothing new: unit conversions (log-OR to
OR, proportion to percent) and, for the simulation, ratios of numbers in its CSVs. If the Study 1
manifest says the inputs were simulated, the PDF is watermarked.

Tested in the cloud on 2026-11-24 with R 4.3.3 and TeX Live 2023: the skeleton, the real export
(self-report and round numbers filled), the sim-check demo, and a hand-made retention fixture with
the column layout of `03_infer.R`'s output. The retention exporter has not seen real output yet.

## What to do when results land

1. Run `run_infer.R` and the retention `03_infer.R` as their READMEs say, then `make -C paper`.
2. Search the PDF for red boxes: each names the missing key or file.
3. Rewrite each blue note into prose, then add `\finalversion`.
4. When Study 1 reports, rerun Route 1 of `studies/self_report_start/R/link_valuation.R` with
   theta-hat (a small code change listed in that study's handoff) and replace the illustrative
   valuation table; `\res{s1.policy.rho}` in the discussion waits for that.
5. Check the `VERIFY` entries in `references.bib`.

**AI assistance.** David leads this research: setting the question and the overarching thesis, directing the study design and the code architecture, and reviewing the work closely, catching pitfalls and proposing fixes (for example, the selection-on-persistence caveat for the $N = 20$ rule, the engine specification, the definition of outcome timing, and the rule that every analysis is pre-registered before any outcome is seen). Claude (Anthropic), working as an agent in Claude Code under that direction, gave substantial help: it wrote the code, drafted the documents (including the analysis plans), proposed many specific design decisions for David to accept, revise or reject, and ran the small-sample tests. David signed off on every pre-registered decision, runs the full-scale processing locally, and is responsible for the content.
