# Women's VNL rally analysis pipeline.
# Run from the project root (inside the Docker container): `make`
#
#   raw rally records (FIVB VIS) -> rally table -> results + figures -> report.html
#
# `make clean` removes everything that can be rebuilt (clean data, results,
# figures, report) but keeps the downloaded raw data.
# `make distclean` also removes the VIS raw records (a new download takes
# 20-30 min; `git checkout data/raw` restores the committed copy instead).

export LC_ALL = en_US.UTF-8

HELPERS  := scripts/helpers.R
MANIFEST := data/raw/vis/manifest.csv
RALLIES  := data/clean/rally_features.csv

FIGURES := figures/fig1_serve.png figures/fig2_momentum.png \
           figures/fig3_timeouts.png figures/fig4_crunch.png

# Scripts that write several files: the first file is the make target; the
# others are touched after the script runs, so they are never older than the
# target. If one of them is deleted, its rule re-runs the script.
PARSE_EXTRA := data/clean/actions.csv data/clean/parse_log.csv
RALLY_EXTRA := data/clean/rally_log.csv
FIG1_EXTRA  := results/fig1_outcomes.csv results/fig1_slopes.csv results/fig1_servers.csv results/fig1_checks.csv
FIG2_EXTRA  := results/fig2_runs.csv results/fig2_streak_sideout.csv results/fig2_checks.csv
FIG3_EXTRA  := results/fig3_by_run.csv results/fig3_effect.csv results/fig3_checks.csv
FIG4_EXTRA  := results/fig4_serve_by_stage.csv results/fig4_sideout_by_stage.csv \
               results/fig4_clutch_teams.csv results/fig4_checks.csv
BOXSCORE := $(wildcard data/raw/boxscore/VNL_Women_Team_*.csv) data/raw/boxscore/checksums.txt
VALID_EXTRA := results/validation_mismatches.csv results/validation_checks.csv
RESULTS := results/validation_boxscore.csv $(VALID_EXTRA) $(FIG1_EXTRA) $(FIG2_EXTRA) $(FIG3_EXTRA) $(FIG4_EXTRA)

.PHONY: all data clean_data validate figures report clean distclean help

all: report.html

help:
	@echo "make            build report.html (downloads data if it is missing)"
	@echo "make data       download the raw rally records only"
	@echo "make clean_data build the cleaned rally table only"
	@echo "make validate   compare parsed touch counts with the box scores"
	@echo "make figures    build the four figures"
	@echo "make clean      remove rebuildable outputs (keeps raw data)"
	@echo "make distclean  also remove the raw data"

# ---- 1. Raw data: one live record per match from the FIVB VIS web service ---
# Only missing files are downloaded; the manifest is written last.
data: $(MANIFEST)

$(MANIFEST): scripts/00_download_vis.R
	Rscript scripts/00_download_vis.R

# ---- 2. Parse the XML records into rallies and touches -----------------------
data/clean/rallies.csv: $(MANIFEST) scripts/01_parse_rallies.R
	Rscript scripts/01_parse_rallies.R
	touch $(PARSE_EXTRA)

$(PARSE_EXTRA): data/clean/rallies.csv
	@test -f $@ || (rm -f $< && $(MAKE) $<)

# ---- 3. Clean rally table (challenge corrections, server, run length) -------
clean_data: $(RALLIES)

$(RALLIES): data/clean/rallies.csv data/clean/actions.csv scripts/02_rally_features.R
	Rscript scripts/02_rally_features.R
	touch $(RALLY_EXTRA)

$(RALLY_EXTRA): $(RALLIES)
	@test -f $@ || (rm -f $< && $(MAKE) $<)

# ---- 4. Validation against independent box scores (2021-2026) ----------------
validate: results/validation_boxscore.csv

results/validation_boxscore.csv: data/clean/actions.csv $(MANIFEST) $(BOXSCORE) scripts/03_validate_boxscore.R $(HELPERS)
	Rscript scripts/03_validate_boxscore.R
	touch $(VALID_EXTRA)

$(VALID_EXTRA): results/validation_boxscore.csv
	@test -f $@ || (rm -f $< && $(MAKE) $<)

# ---- 5. Figures ----------------------------------------------------------------
figures: $(FIGURES)

figures/fig1_serve.png: $(RALLIES) scripts/04_fig1_serve.R $(HELPERS)
	Rscript scripts/04_fig1_serve.R
	touch $(FIG1_EXTRA)

$(FIG1_EXTRA): figures/fig1_serve.png
	@test -f $@ || (rm -f $< && $(MAKE) $<)

figures/fig2_momentum.png: $(RALLIES) scripts/05_fig2_momentum.R $(HELPERS)
	Rscript scripts/05_fig2_momentum.R
	touch $(FIG2_EXTRA)

$(FIG2_EXTRA): figures/fig2_momentum.png
	@test -f $@ || (rm -f $< && $(MAKE) $<)

figures/fig3_timeouts.png: $(RALLIES) scripts/06_fig3_timeouts.R $(HELPERS)
	Rscript scripts/06_fig3_timeouts.R
	touch $(FIG3_EXTRA)

$(FIG3_EXTRA): figures/fig3_timeouts.png
	@test -f $@ || (rm -f $< && $(MAKE) $<)

figures/fig4_crunch.png: $(RALLIES) scripts/07_fig4_crunch.R $(HELPERS)
	Rscript scripts/07_fig4_crunch.R
	touch $(FIG4_EXTRA)

$(FIG4_EXTRA): figures/fig4_crunch.png
	@test -f $@ || (rm -f $< && $(MAKE) $<)

# ---- 6. Report -------------------------------------------------------------------
report: report.html

report.html: report.Rmd $(FIGURES) $(RESULTS) $(RALLIES) data/clean/rally_log.csv data/clean/parse_log.csv
	Rscript -e 'rmarkdown::render("report.Rmd", output_file = "report.html", quiet = TRUE)'

# ---- Cleanup -----------------------------------------------------------------------
clean:
	rm -rf data/clean results figures report.html report_files

distclean: clean
	rm -rf data/raw/vis
