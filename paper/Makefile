# paper/Makefile. Run from the repo root as `make -C paper`, or from paper/ as `make`.
# Paths to the study outputs: override on the command line, e.g.
#   make -C paper STUDY1=results/study1 RETENTION=data/retention/cohort_2025-03_05
ROOT       := ..
STUDY1     ?= results/study1
STUDY1_RUN ?= data/study1/cohort_2025-03_05
RETENTION  ?= data/retention/cohort_2025-03_05
SELFREPORT ?= studies/self_report_start/results
ROUNDS     ?= studies/round_numbers/results
PRECISION  ?= studies/precision/results

EXPORT = cd $(ROOT) && Rscript paper/R/export_results.R \
  --study1 $(STUDY1) --study1-run $(STUDY1_RUN) --retention $(RETENTION) \
  --selfreport $(SELFREPORT) --rounds $(ROUNDS) --precision $(PRECISION)

.PHONY: all export pdf demo skeleton clean

all: export pdf

export:
	$(EXPORT) --out paper/generated

pdf:
	latexmk -pdf -interaction=nonstopmode -halt-on-error main.tex

# Layout test with the Study 1 sim-check outputs (watermarked SIMULATED INPUTS).
demo:
	cd $(ROOT) && Rscript paper/R/export_results.R --study1 R/study1/sim_results \
	  --study1-run $(STUDY1_RUN) --retention $(RETENTION) --selfreport $(SELFREPORT) \
	  --rounds $(ROUNDS) --precision $(PRECISION) --out paper/build/demo-generated
	latexmk -pdf -interaction=nonstopmode -halt-on-error -jobname=main-demo \
	  -pdflatex='pdflatex %O "\def\gendir{build/demo-generated}\input{%S}"' main.tex

# The paper with every result as a placeholder (no export).
skeleton:
	latexmk -pdf -interaction=nonstopmode -halt-on-error -jobname=main-skeleton \
	  -pdflatex='pdflatex %O "\def\gendir{build/none}\input{%S}"' main.tex

clean:
	latexmk -C main.tex; latexmk -C -jobname=main-demo main.tex; latexmk -C -jobname=main-skeleton main.tex
	rm -rf build
