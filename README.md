# Runs, Timeouts and Crunch Time: Testing Volleyball Folk Wisdom on 150,000 Rallies of the Women's Nations League

BIOS 611 final project.

**Question.** The FIVB's annual *VNL Technical and Data Report* (2024 and 2025 editions) makes four claims about what wins matches: efficient serving drives success, medal teams build long scoring runs (momentum), timeouts work best after 1–3 lost rallies, and performance under pressure ("crunch time") is decisive. Its evidence is a correlation across the 16–18 teams of one season, which cannot separate these claims from "better teams win more rallies". We built a rally-by-rally dataset of every women's VNL match from 2018 to 2026 and tested each claim with a comparison that holds the teams and players fixed.

**Data.** The official FIVB Volleyball Information System (VIS) live records of 928 women's VNL matches, 2018–2026 (the 2020 edition was cancelled). After cleaning this gives 151,800 rallies in 3,473 sets. Each rally has the server, winner, score, both line-ups, every touch (skill and grade) and any timeout called before it. The records come from the public VIS web service `https://www.fivb.org/Vis2009/XmlRequest.asmx` (requests `GetVolleyMatchList` and `GetVolleyLive`).

**What the report shows.** `report.html` has four figures, each with an interpretation:

1. **Serve risk.** What each first contact (ace, reception grade, serve error) is worth. Within the same team, do servers who miss more win more or fewer rallies on their serve? The answer uses cross-fitting to remove the mechanical link between errors and lost rallies.
2. **Momentum.** Are runs longer, and harder to stop, than if rallies were independent? The real data are compared with 500 simulated copies of every set that keep the real match-ups and scoring rules.
3. **Timeouts.** Does the receiving team win the next rally more often after its own timeout, compared with the same run length and the same server without a timeout?
4. **Crunch time.** Do servers change their behaviour at the end of tight sets, does the rally outcome change, and is team "clutch" performance repeatable from season to season?

Before the figures, a "Data" section explains the source, how the touch codes were decoded, a validation of our touch counts against an independent box score for all 668 matches of 2021–2026, and the cleaning steps (video-challenge corrections, server assignment, set-by-set score checks) with their counts.

## Using this repository

You need [Docker](https://www.docker.com/). The raw data are included in the repository, so no internet connection is needed to build the report. All commands below are run from the repository root on the host.

### 1. Get the code

```bash
git clone <this repository's URL> vnl-women-volleyball
cd vnl-women-volleyball
```

### 2. Get the data

Nothing needs to be done: the raw data are tracked in `data/raw/` (about 16 MB).

- `data/raw/vis/` holds one compressed XML file per match (`<season>/<match number>.xml.gz`), the match list (`match_list.csv`) and an MD5 manifest (`manifest.csv`). These were downloaded from the FIVB VIS web service by `scripts/00_download_vis.R`.
- `data/raw/boxscore/` holds six season files of team box scores (2021–2026) from [volleyballdataroom/VNL](https://github.com/volleyballdataroom/VNL), commit `347a62f500d70c56c6110c634aa6350761858788`, with their MD5 checksums (`checksums.txt`). They are used only to validate our parse.

To download the VIS records again from scratch, delete `data/raw/vis/` (or run `make distclean`) and run `make data`. This takes 20–30 minutes, because the script pauses one second between requests to the FIVB server. Files that already exist, including the match list, are never downloaded again, so an interrupted download continues where it stopped. `git checkout data/raw` restores the committed copy.

### 3. Build the Docker image and run the analysis

**Option A: build the report from the command line.**

```bash
docker build --platform linux/amd64 -t vnl-women .
```

```bash
docker run --rm --platform linux/amd64 -v "$(pwd)":/home/rstudio/work -w /home/rstudio/work vnl-women bash -c "make clean && make"
```

**Option B: work in RStudio inside the container (course start script).**

```bash
PASSWORD=choose_a_password ./start.sh
```

`start.sh` builds the same image and starts RStudio Server with this folder mounted at `/home/rstudio/work`. Open <http://localhost:8787>, log in as user `rstudio` with the password you chose, open the **Terminal** tab in RStudio, and run:

```bash
cd /home/rstudio/work
make clean
make
```

Stop the container with `Ctrl+C` in the host terminal.

### 4. Open the report

The report is written to **`report.html`** in the repository root. Open it in any web browser. The figures are embedded in the file.

## Project structure and outputs

| Path | Contents |
|---|---|
| `data/raw/vis/` | VIS live records, match list and checksum manifest (tracked) |
| `data/raw/boxscore/` | independent team box scores 2021–2026 and their checksums (tracked; used for validation only) |
| `data/clean/rallies.csv`, `actions.csv` | one row per rally / per touch, as parsed from the XML |
| `data/clean/rally_features.csv` | analysis table: one row per rally after challenge corrections, with server, receiver, winner, run length, crunch stage, serve outcome, reception grade, timeouts |
| `data/clean/parse_log.csv`, `rally_log.csv` | every check and every exclusion, with counts |
| `scripts/00_download_vis.R` | downloads the raw records (skips files already on disk) |
| `scripts/01_parse_rallies.R` | parses the XML into rallies and touches; checks set results against the official results |
| `scripts/02_rally_features.R` | challenge corrections, server assignment, set score checks, derived variables |
| `scripts/03_validate_boxscore.R` | compares our touch counts with the box scores: `results/validation_boxscore.csv`, `validation_mismatches.csv`, `validation_checks.csv` |
| `scripts/04_fig1_serve.R` | Figure 1, `results/fig1_outcomes.csv`, `fig1_slopes.csv`, `fig1_servers.csv`, `fig1_checks.csv` |
| `scripts/05_fig2_momentum.R` | Figure 2 (simulation of 500 copies of every set), `results/fig2_runs.csv`, `fig2_streak_sideout.csv`, `fig2_checks.csv` |
| `scripts/06_fig3_timeouts.R` | Figure 3, `results/fig3_by_run.csv`, `fig3_effect.csv`, `fig3_checks.csv` |
| `scripts/07_fig4_crunch.R` | Figure 4, `results/fig4_serve_by_stage.csv`, `fig4_sideout_by_stage.csv`, `fig4_clutch_teams.csv`, `fig4_checks.csv` |
| `scripts/helpers.R` | shared plotting theme, match-level bootstrap and other helpers |
| `report.Rmd` | report source |
| `figures/` | the four figures (PNG) |
| `report.html` | final report |

The Makefile tracks every step as a file dependency: raw data → parsed rallies → rally table → validation, results and figures → report. Run these targets inside the container:

| Command | Builds |
|---|---|
| `make` | everything, ending with `report.html` |
| `make data` | raw data only |
| `make clean_data` | the cleaned rally table |
| `make validate` | the box-score validation tables |
| `make figures` | the four figures |
| `make figures/fig2_momentum.png` | one figure (works for any figure or result file listed above) |
| `make clean` | removes clean data, results, figures and the report; keeps the raw data |
| `make distclean` | `make clean` and also removes `data/raw/vis/` (the next `make` downloads it again) |

All scripts are run from the repository root and use relative paths. Random steps (random halves, bootstraps, simulations) use `set.seed(611)`, so repeated builds give the same numbers.

## Environment notes

- **Apple-silicon Macs.** `rocker/verse` is only published for `linux/amd64`, so the commands above pass `--platform linux/amd64` and Docker Desktop runs the image under emulation. Building the image takes a few minutes the first time. The full `make` takes about 5 minutes natively and about 10 minutes under emulation; parsing the XML and the momentum simulation in Figure 2 are the slowest steps.
- **Linux hosts.** The container runs as root, so files it creates in the mounted folder are owned by root. To keep them owned by you, add `--user "$(id -u):$(id -g)" -e HOME=/tmp` to the `docker run` command in Option A.
- **No other requirements.** No special hardware, no private data and no credentials are needed.

## Data notes

The VIS records are public FIVB data, made available through the FIVB's open web service. They are included here for reproducibility of a course project; the FIVB remains their owner. The touch codes are not documented. We decoded them (skills 1–6 = block, dig, reception, serve, set, attack; grades 1–3 = excellent, error, point) by matching one match's touch totals to its official FIVB match report. We then checked them against the independent box scores for all 668 matches of 2021–2026 (see the report). Seven matches from 2018–2019 contain no touches, so the first server of each set is unknown, and they are left out. The report's "Data" section gives every cleaning step and its counts.

The FIVB claims tested in the report are quoted, with page numbers, from the *VNL 2024* and *VNL 2025 Technical and Data Reports*.
