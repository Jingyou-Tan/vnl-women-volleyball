# Figure 4: what changes at crunch time, and are some teams "clutch"?
#
# Stages follow the FIVB definition used in the VNL technical report:
#   Crunch        the leading team has 20+ points (10+ in set 5), gap <= 2
#   Super crunch  the set has reached 24-24 (14-14 in set 5), so it goes
#                 past 25 (15): "one or both teams are over 25"
# (super crunch rallies are not counted again in crunch).
#
# A. Servers: serve error and ace rates by stage. Crunch serves come from
#    whoever happens to serve at 20-all, so we compare each server with
#    herself: the rate at crunch time minus the same player's rate in the
#    rest of the set in the same season (within-server difference).
# B. Rallies: does the side-out rate change at crunch time? Observed rate vs
#    the rate expected from the same two teams in the rest of that match.
# C. Teams: a team's "clutch score" in a season is how many points per crunch
#    rally it won above what its own rates in the rest of the same matches
#    predict. If clutch were a real team skill, the score would carry over
#    from one season to the next. We correlate consecutive seasons and compare
#    the spread of scores with the spread expected from chance alone.
#
# Input : data/clean/rally_features.csv
# Output: figures/fig4_crunch.png, results/fig4_serve_by_stage.csv,
#         results/fig4_sideout_by_stage.csv, results/fig4_clutch_teams.csv,
#         results/fig4_checks.csv

source("scripts/helpers.R")
set.seed(611)

stages <- c("Rest of set", "Crunch", "Super crunch")
r <- read_rallies() |>
  mutate(stage = factor(stage, levels = stages),
         crunch = stage != "Rest of set",
         lineup_serve = if_else(serve_team == team_a, lineup_a, lineup_b),
         server = paste(season, word(lineup_serve, 1)))

# ---- A: serving under pressure -------------------------------------------------
serves <- r |>
  filter(!is.na(serve_result)) |>
  mutate(error = serve_result == "Serve error", ace = serve_result == "Ace") |>
  group_by(server) |>
  mutate(base_error = sum(error[!crunch]) / sum(!crunch),
         base_ace = sum(ace[!crunch]) / sum(!crunch),
         n_base = sum(!crunch)) |>
  ungroup() |>
  filter(n_base >= 20)

serve_stat <- function(d) {
  d |>
    group_by(stage) |>
    summarise(error_raw = mean(error), ace_raw = mean(ace),
              error_within = mean(error - base_error), ace_within = mean(ace - base_ace),
              .groups = "drop") |>
    mutate(stage = as.character(stage))
}
serve_tab <- match_bootstrap(serves, serve_stat, B = 500) |>
  left_join(count(serves, stage = as.character(stage), name = "n"), by = "stage")
write_result(serve_tab, "results/fig4_serve_by_stage.csv")

# ---- B: side-out rate by stage ------------------------------------------------------
r <- r |>
  group_by(match_id, receive_team) |>
  mutate(p_rest = sum(side_out[!crunch]) / sum(!crunch)) |>
  ungroup()
so_stat <- function(d) {
  d |>
    group_by(stage) |>
    summarise(observed = mean(side_out), expected = mean(p_rest, na.rm = TRUE), .groups = "drop") |>
    mutate(stage = as.character(stage), excess = observed - expected)
}
so_tab <- match_bootstrap(filter(r, !is.na(p_rest)), so_stat, B = 500) |>
  left_join(count(r, stage = as.character(stage), name = "n"), by = "stage")
write_result(so_tab, "results/fig4_sideout_by_stage.csv")

# ---- C: is clutch a repeatable team skill? ------------------------------------------
crunch_r <- r |> filter(crunch, !is.na(p_rest))
team_rows <- bind_rows(
  crunch_r |> transmute(season, team = receive_team, won = side_out, p = p_rest),
  crunch_r |> transmute(season, team = serve_team, won = !side_out, p = 1 - p_rest))
clutch <- team_rows |>
  group_by(season, team) |>
  summarise(n = n(), clutch = mean(won - p), noise_var = sum(p * (1 - p)) / n^2, .groups = "drop") |>
  filter(n >= 30)
pairs <- clutch |>
  inner_join(clutch |> mutate(season = season - 1L) |> rename_with(\(x) paste0(x, "_next"), c(n, clutch, noise_var)),
             by = c("season", "team")) |>
  filter(!(season == 2019))                     # 2020 was cancelled
pairs <- bind_rows(pairs,
  clutch |> filter(season == 2019) |>
    inner_join(clutch |> filter(season == 2021) |> transmute(team, n_next = n, clutch_next = clutch, noise_var_next = noise_var),
               by = "team"))

cor_ci <- function(x, y, B = 2000) {
  b <- replicate(B, { i <- sample(length(x), replace = TRUE); cor(x[i], y[i]) })
  c(est = cor(x, y), lo = quantile(b, 0.025, names = FALSE), hi = quantile(b, 0.975, names = FALSE))
}
rho <- cor_ci(pairs$clutch, pairs$clutch_next)
# Share of the spread in clutch scores that chance alone would produce.
noise_share <- mean(clutch$noise_var) / var(clutch$clutch)
write_result(clutch, "results/fig4_clutch_teams.csv")

# Same idea for the overall (non-crunch) point rate, as a contrast: a skill
# that is real should repeat.
overall <- bind_rows(
  r |> filter(!crunch) |> transmute(season, team = receive_team, won = side_out),
  r |> filter(!crunch) |> transmute(season, team = serve_team, won = !side_out)) |>
  group_by(season, team) |> summarise(rate = mean(won), .groups = "drop")
seasons <- sort(unique(overall$season))
nxt_season <- setNames(c(seasons[-1], NA), seasons)
overall_pairs <- overall |>
  mutate(nxt = nxt_season[as.character(season)]) |>
  inner_join(overall |> rename(nxt = season, rate_next = rate), by = c("nxt", "team"))
rho_overall <- cor_ci(overall_pairs$rate, overall_pairs$rate_next)

write_result(tibble(
  check = c("serves with a known result (server with 20+ base serves)", "crunch rallies", "super crunch rallies",
            "team-seasons with 30+ crunch rallies", "consecutive-season pairs",
            "clutch correlation", "clutch corr 2.5%", "clutch corr 97.5%",
            "share of clutch variance expected from chance",
            "overall point-rate correlation", "overall corr 2.5%", "overall corr 97.5%"),
  value = c(nrow(serves), sum(r$stage == "Crunch"), sum(r$stage == "Super crunch"),
            nrow(clutch), nrow(pairs), rho, noise_share, rho_overall)),
  "results/fig4_checks.csv")

# ---- Figure ----------------------------------------------------------------------
serve_long <- bind_rows(
  serve_tab |> transmute(stage, what = "Serve errors", est = error_within, lo = error_within_lo, hi = error_within_hi),
  serve_tab |> transmute(stage, what = "Aces", est = ace_within, lo = ace_within_lo, hi = ace_within_hi)) |>
  filter(stage != "Rest of set") |>
  mutate(stage = factor(stage, levels = stages[-1]))

pa <- ggplot(serve_long, aes(x = stage, y = est, colour = what)) +
  geom_hline(yintercept = 0, colour = ink_soft, linewidth = 0.4) +
  geom_pointrange(aes(ymin = lo, ymax = hi), position = position_dodge(width = 0.4), size = 0.4, linewidth = 0.8) +
  scale_colour_manual(values = c("Serve errors" = col_orange, "Aces" = col_blue), name = NULL) +
  scale_y_continuous(labels = \(x) sprintf("%+.0f pts", 100 * x)) +
  labs(title = "A. Serve outcomes at crunch time",
       subtitle = "Rate at crunch time minus the same server's\nrate in the rest of the set (95% CI)",
       x = NULL, y = "Change in rate per serve") +
  theme_vnl()

pb <- so_tab |>
  mutate(stage = factor(stage, levels = stages)) |>
  ggplot(aes(x = stage)) +
  geom_col(aes(y = expected), fill = band_fill, width = 0.6) +
  geom_pointrange(aes(y = observed, ymin = observed_lo, ymax = observed_hi), colour = col_blue, size = 0.4, linewidth = 0.8) +
  coord_cartesian(ylim = c(0.5, 0.7)) +
  scale_y_continuous(labels = scales::percent) +
  labs(title = "B. Side-out rate by stage",
       subtitle = "Blue: real side-out rate (95% CI). Grey: expected\nfrom the same teams in the rest of the match",
       x = NULL, y = "Receiving team wins the rally") +
  theme_vnl()

pc <- ggplot(pairs, aes(x = clutch, y = clutch_next)) +
  geom_hline(yintercept = 0, colour = band_fill) + geom_vline(xintercept = 0, colour = band_fill) +
  geom_point(colour = col_blue, alpha = 0.7, size = 1.8) +
  geom_smooth(method = "lm", formula = y ~ x, se = FALSE, colour = col_orange, linewidth = 0.8) +
  scale_x_continuous(labels = \(x) sprintf("%+.0f", 100 * x)) +
  scale_y_continuous(labels = \(x) sprintf("%+.0f", 100 * x)) +
  labs(title = "C. Clutch score in consecutive seasons",
       subtitle = sprintf("Team clutch score, one season vs the next\nr = %.2f (95%% CI %.2f to %.2f), %d pairs",
                          rho["est"], rho["lo"], rho["hi"], nrow(pairs)),
       x = "Clutch score this season (pts per 100 crunch rallies)",
       y = "Clutch score next season") +
  theme_vnl()

p <- (pa | pb | pc) +
  plot_annotation(caption = paste0(
    "Women's VNL 2018-2026. Crunch: leader has 20+ points (10+ in set 5) and gap <= 2; super crunch: from 24-24 (14-14) on. ",
    scales::comma(sum(r$crunch)), " crunch rallies. CIs in A and B: bootstrap over matches."),
    theme = theme(plot.caption = element_text(colour = ink_soft, hjust = 0)))
save_fig(p, "figures/fig4_crunch.png", width = 14, height = 5.2)
