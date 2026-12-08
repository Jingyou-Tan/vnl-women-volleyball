# Figure 3: do timeouts stop a run?
#
# Coaches call a timeout when the opponent is on a run, i.e. when the
# opponent has won the last k rallies and is serving. The question is whether
# the receiving team wins the next rally (sides out) more often after its own
# timeout than in the same situation without one.
#
# Two problems make the raw comparison unfair:
#   1. Timeouts are not random. They are called against good servers and in
#      tight sets, so a timeout rally is a harder rally to begin with.
#   2. "After a run" is itself a selected moment (Figure 2): long runs come
#      from strong servers.
# We handle both with an expected side-out rate for every rally: the rate at
# which this receiving team sided out against *this same server* in her other
# service turns of the same match (the current turn, i.e. the run itself, is
# left out so the baseline is not built from the run).
# The effect of a timeout is then
#     (observed - expected | timeout) - (observed - expected | no timeout)
# within the same run length k, pooled over k with the timeout counts as
# weights. Confidence intervals come from a bootstrap over matches.
#
# Input : data/clean/rally_features.csv
# Output: figures/fig3_timeouts.png, results/fig3_by_run.csv,
#         results/fig3_effect.csv, results/fig3_checks.csv

source("scripts/helpers.R")
set.seed(611)

# Expected side-out rate excluding the whole current service turn (the run
# itself), so the baseline does not already contain the rallies of the run.
loo_turn <- function(y, turn) {
  s_turn <- ave(y, turn, FUN = sum); n_turn <- ave(y, turn, FUN = length)
  n_rest <- length(y) - n_turn
  if_else(n_rest > 0, (sum(y) - s_turn) / n_rest, NA_real_)
}
r <- read_rallies() |>
  mutate(lineup_serve = if_else(serve_team == team_a, lineup_a, lineup_b),
         server = word(lineup_serve, 1)) |>
  group_by(match_id, set_no) |>
  mutate(turn = paste(set_no, cumsum(serve_team != lag(serve_team, default = "")))) |>
  group_by(match_id, receive_team, server) |>
  mutate(exp_server = loo_turn(side_out, turn)) |>
  group_by(match_id, receive_team) |>
  mutate(exp_team = loo_turn(side_out, turn)) |>
  ungroup() |>
  mutate(expected = coalesce(exp_server, exp_team))

KMAX <- 5
runs <- r |>
  filter(streak >= 1, !timeout_server, !is.na(expected)) |>
  mutate(k = pmin(streak, KMAX),
         k_label = factor(if_else(k == KMAX, paste0(KMAX, "+"), as.character(k)),
                          levels = c(1:(KMAX - 1), paste0(KMAX, "+"))),
         timeout = if_else(timeout_receiver, "After a timeout", "No timeout"))

# ---- A: when do coaches call a timeout? --------------------------------------
usage <- runs |>
  group_by(k_label) |>
  summarise(rallies = n(), timeouts = sum(timeout_receiver), rate = mean(timeout_receiver), .groups = "drop")

# ---- B / C: effect by run length ---------------------------------------------
by_run_stat <- function(d) {
  d |>
    group_by(k_label, timeout) |>
    summarise(observed = mean(side_out), expected = mean(expected), .groups = "drop") |>
    mutate(excess = observed - expected)
}
by_run <- match_bootstrap(runs, by_run_stat, B = 500) |>
  left_join(count(runs, k_label, timeout, name = "n"), by = c("k_label", "timeout"))
write_result(by_run, "results/fig3_by_run.csv")

effect_stat <- function(d) {
  cell <- d |>
    group_by(k_label, timeout_receiver) |>
    summarise(n = n(), excess = mean(side_out - expected), raw = mean(side_out), .groups = "drop")
  wide <- cell |>
    pivot_wider(names_from = timeout_receiver, values_from = c(n, excess, raw)) |>
    filter(!is.na(n_TRUE), !is.na(n_FALSE))
  per_k <- wide |>
    transmute(k_label = as.character(k_label), effect = excess_TRUE - excess_FALSE,
              raw_gap = raw_TRUE - raw_FALSE, w = n_TRUE)
  pooled <- per_k |>
    summarise(k_label = "All runs", effect = weighted.mean(effect, w),
              raw_gap = weighted.mean(raw_gap, w), w = sum(w))
  bind_rows(per_k, pooled) |> select(-w)
}
effect <- match_bootstrap(runs, effect_stat, B = 500) |>
  left_join(usage |> transmute(k_label = as.character(k_label), timeouts), by = "k_label") |>
  mutate(timeouts = if_else(k_label == "All runs", sum(usage$timeouts), timeouts),
         k_label = factor(k_label, levels = c(levels(runs$k_label), "All runs")))
write_result(effect, "results/fig3_effect.csv")

# Robustness: linear probability model with a fixed effect for every
# (match, receiving team, server) and dummies for run length and set stage,
# i.e. timeout vs no timeout against the same server in the same match.
fe_stat <- function(d) {
  d <- d |> mutate(g = paste(match_id, receive_team, server), to = as.numeric(timeout_receiver))
  X <- model.matrix(~ to + k_label + stage, d)[, -1]
  dm <- function(v) v - ave(v, d$g)
  fit <- lm.fit(apply(X, 2, dm), dm(d$side_out))
  tibble(fe_effect = unname(fit$coefficients["to"]))
}
fe <- match_bootstrap(runs, fe_stat, B = 200)

server_match <- runs |>
  filter(!is.na(exp_server)) |>
  summarise(share = n() / nrow(runs)) |> pull(share)
write_result(tibble(
  check = c("rallies after a run (k >= 1)", "timeouts by the receiving team",
            "share of rallies with a same-server baseline",
            "raw side-out after timeout", "raw side-out without timeout",
            "expected side-out after timeout", "expected side-out without timeout",
            "fixed-effect estimate", "fixed-effect 2.5%", "fixed-effect 97.5%"),
  value = c(nrow(runs), sum(runs$timeout_receiver), server_match,
            mean(runs$side_out[runs$timeout_receiver]), mean(runs$side_out[!runs$timeout_receiver]),
            mean(runs$expected[runs$timeout_receiver]), mean(runs$expected[!runs$timeout_receiver]),
            fe$fe_effect, fe$fe_effect_lo, fe$fe_effect_hi)),
  "results/fig3_checks.csv")

# ---- Figure ----------------------------------------------------------------------
pa <- ggplot(usage, aes(x = k_label, y = rate)) +
  geom_col(fill = col_grey, width = 0.65) +
  geom_text(aes(label = scales::comma(timeouts)), vjust = -0.4, colour = ink_soft, size = 3.2) +
  scale_y_continuous(labels = scales::percent, expand = expansion(mult = c(0, 0.12))) +
  labs(title = "A. When coaches call timeouts",
       subtitle = "Share of rallies with a timeout just before\n(numbers: timeouts)",
       x = "Opponent has won the last ... rallies", y = "Timeout called") +
  theme_vnl()

pb <- ggplot(by_run, aes(x = k_label, colour = timeout, group = timeout)) +
  geom_pointrange(aes(y = observed, ymin = observed_lo, ymax = observed_hi),
                  position = position_dodge(width = 0.35), size = 0.35, linewidth = 0.7) +
  scale_colour_manual(values = c("After a timeout" = col_orange, "No timeout" = col_blue), name = NULL) +
  scale_y_continuous(labels = scales::percent) +
  labs(title = "B. Side-out rate on the next rally",
       subtitle = "Raw rates with 95% CI, before any adjustment",
       x = "Opponent has won the last ... rallies", y = "Receiving team wins the rally") +
  theme_vnl()

pc <- ggplot(effect, aes(x = k_label, y = effect)) +
  geom_hline(yintercept = 0, colour = ink_soft, linewidth = 0.4) +
  geom_pointrange(aes(ymin = effect_lo, ymax = effect_hi,
                      colour = k_label == "All runs"), size = 0.4, linewidth = 0.8) +
  scale_colour_manual(values = c(`TRUE` = ink, `FALSE` = col_grey), guide = "none") +
  scale_y_continuous(labels = \(x) sprintf("%+.0f pts", 100 * x)) +
  labs(title = "C. Timeout effect after adjustment",
       subtitle = "Adjusted for run length and server;\nblack: all runs pooled (95% CI)",
       x = "Opponent has won the last ... rallies", y = "Change in side-out rate") +
  theme_vnl()

p <- (pa | pb | pc) +
  plot_annotation(caption = paste0(
    "Women's VNL 2018-2026: ", scales::comma(nrow(runs)), " rallies served by a team that won the previous rally; ",
    scales::comma(sum(runs$timeout_receiver)), " came straight after a timeout by the receiving team. ",
    "CIs: bootstrap over matches (500 resamples)."),
    theme = theme(plot.caption = element_text(colour = ink_soft, hjust = 0)))
save_fig(p, "figures/fig3_timeouts.png", width = 14, height = 5.2)
