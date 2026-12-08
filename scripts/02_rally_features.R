# Build the analysis table: one row per rally with the situation before the
# rally and what happened in it.
#
# Input : data/clean/rallies.csv, data/clean/actions.csv
# Output: data/clean/rally_features.csv
#         data/clean/rally_log.csv   exclusions and checks
#
# Definitions
#   serving / receiving team  the receiving team wins the rally = "side-out";
#                             the serving team wins it = "break point".
#   serve_result   ace, serve error, or in play (from the serve's grade).
#   reception      excellent / error / ordinary (no grade) for the receiving
#                  team's first touch; "none" if no reception is recorded.
#   streak         how many rallies in a row the serving team has won before
#                  this rally (1 = it has just won the previous rally, which
#                  is why it is serving; 0 = first rally of the set).
#   stage          FIVB crunch time: the leading team has at least 20 points
#                  (10 in set 5) and the gap is 2 or less; "super crunch":
#                  the set has reached 24-24 (14-14 in set 5), i.e. it will
#                  go past 25 (15). Both follow the FIVB VNL Technical and
#                  Data Report 2024, p. 5.
#   timeout_*      a team called a timeout just before the rally.

suppressPackageStartupMessages(library(tidyverse))

rallies <- read_csv("data/clean/rallies.csv", show_col_types = FALSE,
                    col_types = cols(match_no = col_character()))
actions <- read_csv("data/clean/actions.csv", show_col_types = FALSE,
                    col_types = cols(match_no = col_character(), player = col_character()))

# ---- Touch summaries per rally -----------------------------------------------
touch <- actions |>
  group_by(season, match_no, set_no, rally) |>
  summarise(
    serve_grade = grade[skill == "serve"][1],
    has_serve = any(skill == "serve"),
    rec_grade = grade[skill == "reception"][1],
    has_reception = any(skill == "reception"),
    n_attacks = sum(skill == "attack"),
    .groups = "drop")

# Matches where touches are recorded for (almost) every rally.
coverage <- rallies |>
  left_join(touch |> select(season, match_no, set_no, rally, has_serve),
            by = c("season", "match_no", "set_no", "rally")) |>
  group_by(season, match_no) |>
  summarise(share_with_serve = mean(coalesce(has_serve, FALSE)), .groups = "drop") |>
  mutate(touches_complete = share_with_serve >= 0.9)

# ---- Score corrections ----------------------------------------------------------
# A record whose score moves by -1/+1 is a correction (usually after a video
# challenge): the point of the previous record goes to the other team, and the
# correction itself is not a played rally. A record with no score change, or
# with a point taken away, is not a point either; when a point is taken away,
# the previous record's point is cancelled as well.
rallies <- rallies |>
  arrange(season, match_no, set_no, rally) |>
  rename(rally_rec = rally) |>
  group_by(season, match_no, set_no) |>
  mutate(final_a = last(end_a), final_b = last(end_b),
         da = end_a - score_a, db = end_b - score_b,
         kind = case_when(da + db == 1 & pmin(da, db) == 0 ~ "point",
                          da == -1 & db == 1 ~ "to_b", da == 1 & db == -1 ~ "to_a",
                          TRUE ~ "no_point"),
         next_kind = lead(kind, default = "point"),
         winner = case_when(
           kind != "point" ~ NA_character_,
           next_kind == "to_b" ~ team_b,
           next_kind == "to_a" ~ team_a,
           next_kind == "no_point" & lead(da + db, default = 0) < 0 ~ NA_character_,
           da == 1 ~ team_a, TRUE ~ team_b),
         corrected = next_kind %in% c("to_a", "to_b")) |>
  ungroup()
n_records <- nrow(rallies)
n_corrections <- sum(rallies$kind %in% c("to_a", "to_b"))
n_not_points <- sum(is.na(rallies$winner))
rallies <- rallies |>
  filter(!is.na(winner)) |>
  group_by(season, match_no, set_no) |>
  mutate(rally = row_number(),
         score_a = lag(cumsum(winner == team_a), default = 0),
         score_b = lag(cumsum(winner == team_b), default = 0),
         serve_team = if_else(rally == 1, serve_team_recorded, lag(winner)),
         receive_team = if_else(serve_team == team_a, team_b, team_a)) |>
  ungroup()

rf <- rallies |>
  left_join(touch |> rename(rally_rec = rally), by = c("season", "match_no", "set_no", "rally_rec")) |>
  left_join(coverage, by = c("season", "match_no")) |>
  arrange(season, match_no, set_no, rally) |>
  group_by(season, match_no, set_no) |>
  mutate(
    # a set is usable if the rebuilt score reaches the recorded final score
    # and the first server is known
    set_ok = sum(winner == team_a) == first(final_a) & sum(winner == team_b) == first(final_b) &
             !is.na(first(serve_team)),
    run_id = cumsum(winner != lag(winner, default = "")),
  ) |>
  group_by(season, match_no, set_no, run_id) |>
  mutate(pos_in_run = row_number()) |>
  group_by(season, match_no, set_no) |>
  mutate(streak = if_else(row_number() == 1, 0L,
                          if_else(lag(winner) == serve_team, lag(pos_in_run), 0L))) |>
  ungroup() |>
  mutate(
    side_out = winner == receive_team,
    serve_score = if_else(serve_team == team_a, score_a, score_b),
    receive_score = if_else(serve_team == team_a, score_b, score_a),
    target = if_else(set_no == 5, 15L, 25L),
    lead_score = pmax(score_a, score_b), gap = abs(score_a - score_b),
    stage = case_when(
      pmin(score_a, score_b) >= target - 1 ~ "Super crunch",
      lead_score >= target - 5 & gap <= 2 ~ "Crunch",
      TRUE ~ "Rest of set"),
    serve_result = case_when(
      !touches_complete | !has_serve ~ NA_character_,
      serve_grade == "point" ~ "Ace",
      serve_grade == "error" ~ "Serve error",
      TRUE ~ "In play"),
    reception = case_when(
      is.na(serve_result) ~ NA_character_,
      serve_result != "In play" ~ NA_character_,
      !has_reception ~ "None recorded",
      rec_grade == "excellent" ~ "Excellent",
      rec_grade == "error" ~ "Error",
      TRUE ~ "Ordinary"),
    timeout_receiver = coalesce(str_detect(timeout_team, fixed(receive_team)), FALSE),
    timeout_server = coalesce(str_detect(timeout_team, fixed(serve_team)), FALSE)
  ) |>
  select(season, match_no, set_no, rally, rally_rec, corrected, team_a, team_b, serve_team, receive_team, winner,
         side_out, score_a, score_b, serve_score, receive_score, stage, streak,
         serve_result, reception, n_attacks, timeout_receiver, timeout_server,
         n_subs_before, challenge, duration_ms, lineup_a, lineup_b, set_ok, touches_complete)

write_csv(filter(rf, set_ok), "data/clean/rally_features.csv")

log <- tribble(
  ~check, ~value,
  "rally records parsed", n_records,
  "records that correct the previous point (challenge)", n_corrections,
  "records that are not points (corrections, replays)", n_not_points,
  "rallies after corrections", nrow(rf),
  "sets parsed", n_distinct(paste(rf$season, rf$match_no, rf$set_no)),
  "sets dropped (rebuilt score does not reach the final score, or first server unknown)",
    n_distinct(paste(rf$season, rf$match_no, rf$set_no)[!rf$set_ok]),
  "rallies kept", sum(rf$set_ok),
  "matches with touches recorded for >= 90% of rallies", sum(coverage$touches_complete),
  "matches without complete touches", sum(!coverage$touches_complete),
  "timeouts by the receiving team", sum(rf$timeout_receiver[rf$set_ok]),
  "timeouts by the serving team", sum(rf$timeout_server[rf$set_ok])
)
write_csv(log, "data/clean/rally_log.csv")
print(log, n = Inf)
