# Parse the VIS live records into tidy tables.
#
# Input : data/raw/vis/match_list.csv, data/raw/vis/<season>/<match>.xml.gz
# Output: data/clean/rallies.csv   one row per rally
#         data/clean/actions.csv   one row per touch (serve, reception, set,
#                                  attack, block, dig)
#         data/clean/parse_log.csv checks and counts
#
# Codes in the VIS records (checked against the official P2 match reports):
#   Skill 1 = block, 2 = dig, 3 = reception, 4 = serve, 5 = set, 6 = attack
#   Note  1 = excellent, 2 = fault (error), 3 = point (kill, ace, block point);
#         no note = the touch kept the ball in play without a special grade.
# The rally winner is read from the score after each rally, not from the
# touches, so rallies decided by a fault or a challenge are still correct.

suppressPackageStartupMessages({
  library(xml2)
  library(dplyr)
  library(readr)
  library(purrr)
  library(tidyr)
})

skills <- c("1" = "block", "2" = "dig", "3" = "reception", "4" = "serve", "5" = "set", "6" = "attack")
notes  <- c("1" = "excellent", "2" = "error", "3" = "point")

match_list <- read_csv("data/raw/vis/match_list.csv", show_col_types = FALSE,
                       col_types = cols(match_no = col_character()))

attr_num <- function(nodes, name) suppressWarnings(as.numeric(xml_attr(nodes, name)))

parse_match <- function(season, match_no) {
  path <- file.path("data/raw/vis", season, paste0(match_no, ".xml.gz"))
  if (!file.exists(path)) return(NULL)
  doc <- read_xml(path)
  live <- xml_find_first(doc, "//VolleyLive")
  teams <- xml_find_all(live, "./Team")
  team_no <- xml_attr(teams, "No"); team_code <- xml_attr(teams, "Code")
  if (length(team_no) != 2) return(NULL)
  match_node <- xml_find_first(live, "./Match")
  no_a <- xml_attr(match_node, "NoTeamA"); no_b <- xml_attr(match_node, "NoTeamB")
  code_of <- setNames(team_code, team_no)
  player_team <- unlist(map(teams, \(t) {
    p <- xml_find_all(t, "./Player")
    setNames(rep(xml_attr(t, "Code"), length(p)), xml_attr(p, "No"))
  }))

  sets <- xml_find_all(live, "./Set")
  rally_rows <- list(); action_rows <- list()
  for (s in sets) {
    set_no <- as.integer(xml_attr(s, "No"))
    events <- xml_children(xml_find_first(s, "./Events"))
    if (length(events) == 0) next
    tags <- xml_name(events)
    is_rally <- tags == "Rally"
    if (!any(is_rally)) next
    # Events between two rallies belong to the following rally.
    rally_idx <- cumsum(c(0, head(is_rally, -1))) + 1
    between <- tibble(tag = tags, team = code_of[xml_attr(events, "NoTeam")], r = rally_idx) |>
      filter(tag %in% c("Timeout", "Substitution"))
    rallies <- events[is_rally]
    pa <- attr_num(rallies, "PointsTeamA"); pb <- attr_num(rallies, "PointsTeamB")
    prev_a <- c(0, head(pa, -1)); prev_b <- c(0, head(pb, -1))
    acts_all <- map(rallies, \(r) xml_find_all(r, "./Action"))
    n_r <- length(rallies)
    first_serve_team <- map_chr(acts_all, \(a) {
      sv <- a[xml_attr(a, "Skill") == "4"]
      if (length(sv) == 0) NA_character_ else unname(player_team[xml_attr(sv[1], "NoPlayer")])
    })
    tos <- between |> filter(tag == "Timeout") |> group_by(r) |>
      summarise(timeout_team = paste(unique(team), collapse = "+"), .groups = "drop")
    subs <- between |> filter(tag == "Substitution") |> count(r, name = "n_subs_before")
    lineups <- map(rallies, \(r) xml_find_all(r, "./LineUp"))
    lineup_str <- function(lu, code) {
      node <- lu[code_of[xml_attr(lu, "NoTeam")] == code]
      if (length(node) == 0) return(NA_character_)
      paste(xml_attr(node[1], paste0("NoPlayer", 1:6)), collapse = " ")
    }
    rally_rows[[length(rally_rows) + 1]] <- tibble(
      set_no = set_no, rally = seq_len(n_r),
      score_a = prev_a, score_b = prev_b, end_a = pa, end_b = pb,
      winner = case_when(pa == prev_a + 1 & pb == prev_b ~ code_of[no_a],
                         pb == prev_b + 1 & pa == prev_a ~ code_of[no_b],
                         TRUE ~ NA_character_),
      serve_team_recorded = first_serve_team,
      time_offset = attr_num(rallies, "TimeOffset"),
      duration_ms = attr_num(rallies, "Duration"),
      n_touches = map_int(acts_all, length),
      challenge = map_lgl(rallies, \(r) length(xml_find_all(r, "./ChallengeRequest")) > 0),
      lineup_a = map_chr(lineups, \(lu) lineup_str(lu, code_of[no_a])),
      lineup_b = map_chr(lineups, \(lu) lineup_str(lu, code_of[no_b]))
    ) |>
      left_join(tos, by = c("rally" = "r")) |>
      left_join(subs, by = c("rally" = "r"))
    acts <- imap_dfr(acts_all, \(a, i) {
      if (length(a) == 0) return(NULL)
      tibble(set_no = set_no, rally = i, seq = seq_along(a),
             player = xml_attr(a, "NoPlayer"),
             skill = unname(skills[xml_attr(a, "Skill")]),
             grade = unname(notes[xml_attr(a, "Note")]),
             time_offset = attr_num(a, "TimeOffset"))
    })
    action_rows[[length(action_rows) + 1]] <- acts
  }
  if (length(rally_rows) == 0) return(NULL)
  rallies <- bind_rows(rally_rows) |>
    mutate(season = season, match_no = match_no,
           team_a = code_of[no_a], team_b = code_of[no_b], .before = 1)
  actions <- bind_rows(action_rows)
  actions <- if (nrow(actions) == 0) NULL else
    actions |> mutate(season = season, match_no = match_no,
                      team = unname(player_team[player]), .before = 1)
  list(rallies = rallies, actions = actions)
}

todo <- match_list |> filter(sets_a + sets_b >= 3)
parsed <- map2(todo$season, todo$match_no, parse_match, .progress = FALSE)
rallies <- bind_rows(map(parsed, "rallies"))
actions <- bind_rows(map(parsed, "actions"))

# ---- Serving team ------------------------------------------------------------
# The rally winner serves next. The first server of a set is taken from the
# recorded serve; when a serve is missing, the rule above fills it in.
rallies <- rallies |>
  arrange(season, match_no, set_no, rally) |>
  group_by(season, match_no, set_no) |>
  mutate(serve_team_rule = lag(winner),
         serve_team = coalesce(serve_team_rule, serve_team_recorded),
         serve_team = if_else(rally == 1, coalesce(serve_team_recorded, serve_team), serve_team),
         receive_team = if_else(serve_team == team_a, team_b, team_a)) |>
  ungroup()

dir.create("data/clean", showWarnings = FALSE, recursive = TRUE)
write_csv(rallies, "data/clean/rallies.csv")
write_csv(actions, "data/clean/actions.csv")

# ---- Checks --------------------------------------------------------------------
final_scores <- rallies |>
  group_by(season, match_no, set_no) |>
  summarise(end_a = last(end_a), end_b = last(end_b), .groups = "drop")
set_winners <- final_scores |>
  mutate(a_won = end_a > end_b) |>
  group_by(season, match_no) |>
  summarise(sets_a_parsed = sum(a_won), sets_b_parsed = sum(!a_won), .groups = "drop") |>
  inner_join(todo |> select(season, match_no, sets_a, sets_b), by = c("season", "match_no"))

log <- tribble(
  ~check, ~value,
  "matches in match lists (completed)", nrow(todo),
  "matches with a rally record", n_distinct(paste(rallies$season, rallies$match_no)),
  "rallies", nrow(rallies),
  "touches", nrow(actions),
  "rallies where the score did not change by exactly one point", sum(is.na(rallies$winner)),
  "share of rallies where recorded server = previous rally winner",
    mean(rallies$serve_team_recorded == rallies$serve_team_rule, na.rm = TRUE),
  "rallies without a recorded serve", sum(is.na(rallies$serve_team_recorded)),
  "matches whose parsed set result equals the official result",
    sum(set_winners$sets_a_parsed == set_winners$sets_a & set_winners$sets_b_parsed == set_winners$sets_b),
  "matches compared for set result", nrow(set_winners)
)
write_csv(log, "data/clean/parse_log.csv")
print(log, n = Inf)
