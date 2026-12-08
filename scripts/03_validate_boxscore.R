# Validation: do the touch counts we parsed from the VIS live records agree
# with an independently compiled box score?
#
# The box scores are the team statistics per match published in the public
# repository volleyballdataroom/VNL (seasons 2021-2026, commit 347a62f), stored
# in data/raw/boxscore/ with their MD5 checksums. For every team in every
# match we compare six counts: attack points, attack errors, block points,
# aces, serve errors and all serves. Matches are paired by season, date and
# the two team names.
#
# Input : data/raw/boxscore/VNL_Women_Team_*.csv, data/raw/vis/match_list.csv,
#         data/clean/actions.csv, data/clean/rallies.csv
# Output: results/validation_boxscore.csv (agreement per statistic),
#         results/validation_mismatches.csv (team-matches that differ)

source("scripts/helpers.R")

# ---- Box scores ------------------------------------------------------------------
box_files <- list.files("data/raw/boxscore", pattern = "^VNL_Women_Team_.*csv$", full.names = TRUE)
sums <- read.table("data/raw/boxscore/checksums.txt", col.names = c("md5", "file"))
stopifnot(all(unname(tools::md5sum(box_files)) == sums$md5[match(basename(box_files), sums$file)]))

box <- map_dfr(box_files, \(f) read_csv(f, show_col_types = FALSE, col_types = cols(.default = "c"))) |>
  filter(SET == "ALL") |>
  # the 2025 file has "Women" in the Season column, so the season is taken
  # from the date; two team names are spelled differently from the VIS
  transmute(date = as.Date(`Y/M/D`, format = "%Y/%m/%d"),
            season = as.integer(format(date, "%Y")),
            team = Team, opponent = VS_Team,
            attack_point = as.integer(ATTACK_Point), attack_error = as.integer(ATTACK_Errors),
            block_point = as.integer(BLOCK_Point), ace = as.integer(SERVE_Point),
            serve_error = as.integer(SERVE_Errors), serves = as.integer(SERVE_Total))

same_name <- function(x) recode(x, "United States" = "USA", "Turkey" = "Türkiye")
box <- box |> mutate(team = same_name(team), opponent = same_name(opponent))

# ---- Same counts from the parsed VIS touches --------------------------------------
ml <- read_csv("data/raw/vis/match_list.csv", show_col_types = FALSE,
               col_types = cols(match_no = col_character())) |>
  mutate(date = as.Date(date))
names_long <- bind_rows(
  ml |> transmute(season, match_no, date, code = code_a, team = team_a, opponent = team_b),
  ml |> transmute(season, match_no, date, code = code_b, team = team_b, opponent = team_a))

# Rallies that the scoring later took back (challenge corrections) still have
# touches in the record, so we count touches over all records, as a scorer's
# box score would.
vis <- read_csv("data/clean/actions.csv", show_col_types = FALSE,
                col_types = cols(match_no = col_character())) |>
  group_by(season, match_no, code = team) |>
  summarise(attack_point = sum(skill == "attack" & grade %in% "point"),
            attack_error = sum(skill == "attack" & grade %in% "error"),
            block_point = sum(skill == "block" & grade %in% "point"),
            ace = sum(skill == "serve" & grade %in% "point"),
            serve_error = sum(skill == "serve" & grade %in% "error"),
            serves = sum(skill == "serve"), .groups = "drop") |>
  inner_join(names_long, by = c("season", "match_no", "code")) |>
  mutate(team = same_name(team), opponent = same_name(opponent))

stats <- c("attack_point", "attack_error", "block_point", "ace", "serve_error", "serves")

# Pair each VIS match with the box-score match of the same season and the same
# two teams, played within one day (dates can differ by time zone).
pair_key <- function(d) d |> mutate(t1 = pmin(team, opponent), t2 = pmax(team, opponent))
vis_m <- pair_key(vis) |> mutate(side = if_else(team == t1, 1L, 2L))
box_m <- pair_key(box) |> mutate(side = if_else(team == t1, 1L, 2L)) |>
  distinct(season, date, t1, t2, side, .keep_all = TRUE)
wide <- function(d, src) d |>
  select(any_of(c("season", "match_no", "date", "t1", "t2", "side")), all_of(stats)) |>
  pivot_wider(names_from = side, values_from = all_of(stats), names_glue = paste0(src, "_{.value}_{side}"))
pairs_m <- inner_join(wide(vis_m, "vis"),
                      wide(box_m, "box") |> rename(box_date = date),
                      by = c("season", "t1", "t2"), relationship = "many-to-many") |>
  filter(abs(as.numeric(date - box_date)) <= 1)

# Some box-score matches have the two teams' rows swapped. For each match we
# keep the orientation (as labelled, or swapped) that agrees on more counts.
agree_n <- function(sw) {
  rowSums(sapply(stats, \(s) {
    b1 <- pairs_m[[paste0("box_", s, if (sw) "_2" else "_1")]]
    b2 <- pairs_m[[paste0("box_", s, if (sw) "_1" else "_2")]]
    (pairs_m[[paste0("vis_", s, "_1")]] == b1) + (pairs_m[[paste0("vis_", s, "_2")]] == b2)
  }))
}
pairs_m$swapped <- agree_n(TRUE) > agree_n(FALSE)
paired <- map_dfr(stats, \(s) map_dfr(1:2, \(k) {
  o <- if (k == 1) 2 else 1
  tibble(season = pairs_m$season, match_no = pairs_m$match_no, date = pairs_m$date,
         team = if (k == 1) pairs_m$t1 else pairs_m$t2, stat = s, swapped = pairs_m$swapped,
         vis = pairs_m[[paste0("vis_", s, "_", k)]],
         box = if_else(pairs_m$swapped, pairs_m[[paste0("box_", s, "_", o)]], pairs_m[[paste0("box_", s, "_", k)]]))
}))

labels <- c(attack_point = "Attack points", attack_error = "Attack errors",
            block_point = "Block points", ace = "Aces", serve_error = "Serve errors",
            serves = "All serves")
agreement <- paired |>
  group_by(stat) |>
  summarise(team_matches = n(),
            exact = mean(vis == box),
            within_1 = mean(abs(vis - box) <= 1),
            total_vis = sum(vis), total_box = sum(box), .groups = "drop") |>
  mutate(statistic = labels[stat]) |>
  arrange(match(stat, stats)) |>
  select(statistic, team_matches, exact, within_1, total_vis, total_box)
write_result(agreement, "results/validation_boxscore.csv")

n_box_matches <- nrow(distinct(pair_key(box), season, date, t1, t2))
write_result(
  paired |> filter(vis != box) |> arrange(season, date, team, stat),
  "results/validation_mismatches.csv")
write_result(tibble(
  check = c("box-score matches (2021-2026)", "VIS matches 2021-2026", "matches paired",
            "box-score matches with the two teams' rows swapped"),
  value = c(n_box_matches, n_distinct(vis$match_no[vis$season >= 2021]), nrow(pairs_m), sum(pairs_m$swapped))),
  "results/validation_checks.csv")
