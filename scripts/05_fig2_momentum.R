# Figure 2: is there momentum in a set?
#
# Volleyball has a built-in streak structure: the team that wins a rally
# serves next, and the serving team usually loses. A team on a run is a team
# that keeps winning while serving ("break points").
#
# Null model ("no momentum"): every rally is independent; the probability that
# the receiving team wins it (sides out) depends only on who is playing: the
# receiving team's side-out rate in that set, shrunk towards its rate in the
# whole match. Under this model the chance of ending a run does not depend on
# how long the run is.
#
# We compare the real data with 500 simulated copies of every set, played
# with the same teams, the same first server, those side-out rates and the
# real scoring rules (25 points, 15 in set 5, win by 2). Each simulated match
# is analysed exactly like the real one (its side-out rates are re-estimated
# from the simulated rallies), so any bias of the method (selection of long
# runs into lopsided matches, finite-sample streak bias) is the same in both.
#
# Statistics
#   A. how many runs reach length L (L = 1 ... 8+), real vs simulated;
#   B. side-out rate when the serving team has won the last k rallies,
#      real data, together with the rate expected from the two teams'
#      match-level side-out rates;
#   C. the momentum effect: (observed - expected) in the real data minus the
#      same quantity on average in the simulations, with the 95% range of
#      simulated values. Sign flipped so that positive = the team on the run
#      wins more than chance predicts.
#
# Input : data/clean/rally_features.csv
# Output: figures/fig2_momentum.png, results/fig2_runs.csv,
#         results/fig2_streak_sideout.csv, results/fig2_checks.csv

source("scripts/helpers.R")
set.seed(611)

r <- read_rallies()
K <- 6   # streak buckets 1..6+ (streak 0 = first rally of a set is dropped)
L_MAX <- 8 # run-length buckets 1..8+
R <- 500 # simulated copies
K1 <- K + 1

# ---- Real data -----------------------------------------------------------------
r <- r |>
  group_by(match_id, receive_team) |>
  mutate(p_match = mean(side_out)) |>
  ungroup()

real_streak <- r |>
  filter(streak >= 1) |>
  mutate(k = pmin(streak, K)) |>
  group_by(k) |>
  summarise(n = n(), observed = mean(side_out), expected = mean(p_match), .groups = "drop") |>
  mutate(diff = observed - expected)

runs_of <- function(df) {
  df |>
    group_by(match_id, set_no) |>
    mutate(run = cumsum(winner != lag(winner, default = ""))) |>
    count(match_id, set_no, run, name = "len") |>
    ungroup()
}
real_runs <- runs_of(r)
real_run_tab <- tibble(L = 1:L_MAX, real = map_dbl(1:L_MAX, \(l) sum(real_runs$len >= l)))

# ---- Simulation ----------------------------------------------------------------
# Two versions of "no momentum" (rallies independent given the teams):
#   match : one side-out rate per receiving team per match (the naive null);
#   set   : the rate may differ from set to set (lineup changes, a set where
#           one team simply plays better). Each set's rate is the team's rate
#           in that set shrunk towards its match rate (empirical Bayes), so
#           only the part of the set-to-set spread that is larger than chance
#           is kept.
# Both nulls are analysed with the same match-level "expected" rate as the
# real data, so the only remaining difference between real and simulated
# sets is whether consecutive rallies depend on each other.
# (We also checked servers: within a team and match, the side-out rate
# against different servers does not vary more than chance; see checks.)
between_var <- function(d) {
  # E[(so - n p)^2 / n] = n * tau2 + p (1 - p) (1 - n / N), with p estimated
  # from the N rallies of the whole team-match
  with(d, max(1e-6, (sum((so - n * p)^2 / n) - sum(p * (1 - p) * (1 - n / N))) / sum(n * (1 - n / N))))
}
set_rates <- r |>
  group_by(match_id, set_no, receive_team) |>
  summarise(so = sum(side_out), n = n(), p = first(p_match), .groups = "drop") |>
  group_by(match_id, receive_team) |> mutate(N = sum(n)) |> ungroup()
tau2_set <- between_var(set_rates)
m_set <- mean(r$side_out) * (1 - mean(r$side_out)) / tau2_set
set_rates <- set_rates |> mutate(p_set = (so + m_set * p) / (n + m_set))

srv_rates <- r |>
  mutate(server = word(if_else(serve_team == team_a, lineup_a, lineup_b), 1)) |>
  group_by(match_id, receive_team, server) |>
  summarise(so = sum(side_out), n = n(), p = first(p_match), .groups = "drop") |>
  group_by(match_id, receive_team) |> mutate(N = sum(n)) |> ungroup()
tau2_server <- between_var(srv_rates)

sets <- r |>
  group_by(match_id, set_no) |>
  summarise(first_server_is_a = first(serve_team == team_a), team_a = first(team_a), team_b = first(team_b),
            target = if_else(first(set_no) == 5, 15L, 25L), .groups = "drop") |>
  left_join(r |> group_by(match_id) |>
              summarise(p_a = mean(side_out[receive_team == team_a]),   # A sides out
                        p_b = mean(side_out[receive_team == team_b]), .groups = "drop"),
            by = "match_id") |>
  left_join(set_rates |> select(match_id, set_no, receive_team, p_set), by = c("match_id", "set_no", "team_a" = "receive_team")) |>
  rename(p_set_a = p_set) |>
  left_join(set_rates |> select(match_id, set_no, receive_team, p_set), by = c("match_id", "set_no", "team_b" = "receive_team")) |>
  rename(p_set_b = p_set)

simulate <- function(use_set) {
  sim_n <- matrix(0, R, K); sim_so <- matrix(0, R, K); sim_exp <- matrix(0, R, K)
  sim_runs <- matrix(0, R, L_MAX)
  for (m in unique(sets$match_id)) {
    ms <- sets[sets$match_id == m, ]
    # per replicate, per receiving team (1 = A, 2 = B): rallies and side-outs by streak bucket
    n_k <- array(0, c(R, 2, K1)); so_k <- array(0, c(R, 2, K1))
    for (s in seq_len(nrow(ms))) {
      # p_recv[t]: probability that team t sides out when receiving
      p_recv <- if (use_set) c(ms$p_set_a[s], ms$p_set_b[s]) else c(ms$p_a[s], ms$p_b[s])
      target <- ms$target[s]
      score <- matrix(0L, R, 2)
      server <- rep(if (ms$first_server_is_a[s]) 1L else 2L, R)
      streak <- rep(0L, R); run_len <- rep(0L, R); last_winner <- rep(0L, R)
      active <- rep(TRUE, R)
      while (any(active)) {
        idx <- which(active)
        srv <- server[idx]; recv <- 3L - srv
        sideout <- runif(length(idx)) < p_recv[recv]
        winner <- ifelse(sideout, recv, srv)
        # streak bucket 0..K stored in slots 1..K+1 (0 = first rally of a set)
        kk <- pmin(streak[idx], K) + 1L
        flat <- idx + (recv - 1L) * R + (kk - 1L) * R * 2L
        n_k <- n_k + array(tabulate(flat, nbins = R * 2 * K1), c(R, 2, K1))
        so_k <- so_k + array(tabulate(flat[sideout], nbins = R * 2 * K1), c(R, 2, K1))
        # runs: a run ends when the winner changes
        same <- winner == last_winner[idx]
        ended <- idx[!same & run_len[idx] > 0]
        if (length(ended)) {
          lens <- pmin(run_len[ended], L_MAX)
          for (l in seq_len(L_MAX)) sim_runs[ended, l] <- sim_runs[ended, l] + (lens >= l)
        }
        run_len[idx] <- ifelse(same, run_len[idx] + 1L, 1L)
        last_winner[idx] <- winner
        streak[idx] <- ifelse(winner == srv, streak[idx] + 1L, 1L)
        server[idx] <- winner
        score[cbind(idx, winner)] <- score[cbind(idx, winner)] + 1L
        done <- pmax(score[idx, 1], score[idx, 2]) >= target & abs(score[idx, 1] - score[idx, 2]) >= 2
        active[idx[done]] <- FALSE
      }
      lens <- pmin(run_len, L_MAX)
      for (l in seq_len(L_MAX)) sim_runs[, l] <- sim_runs[, l] + (lens >= l)
    }
    # re-estimate the two team side-out rates in each replicate from all its
    # rallies, exactly as p_match is computed in the real data
    p_hat <- apply(so_k, c(1, 2), sum) / pmax(apply(n_k, c(1, 2), sum), 1)
    sim_n <- sim_n + apply(n_k, c(1, 3), sum)[, -1]
    sim_so <- sim_so + apply(so_k, c(1, 3), sum)[, -1]
    sim_exp <- sim_exp + (n_k[, 1, ] * p_hat[, 1] + n_k[, 2, ] * p_hat[, 2])[, -1]
  }
  list(diff = (sim_so - sim_exp) / sim_n, runs = sim_runs)
}

sim_team <- simulate(use_set = FALSE)
sim_set <- simulate(use_set = TRUE)
sim_diff <- sim_set$diff
sim_runs <- sim_set$runs

streak_tab <- real_streak |>
  mutate(null_lo = apply(sim_diff, 2, quantile, 0.025),
         null_hi = apply(sim_diff, 2, quantile, 0.975),
         null_mean = colMeans(sim_diff),
         naive_lo = apply(sim_team$diff, 2, quantile, 0.025),
         naive_hi = apply(sim_team$diff, 2, quantile, 0.975),
         p_two_sided = map_dbl(k, \(j) mean(abs(sim_diff[, j] - mean(sim_diff[, j])) >= abs(diff[j] - mean(sim_diff[, j])))),
         label = if_else(k == K, paste0(K, "+"), as.character(k)))
write_result(streak_tab, "results/fig2_streak_sideout.csv")

run_tab <- real_run_tab |>
  mutate(sim_mean = colMeans(sim_runs), sim_lo = apply(sim_runs, 2, quantile, 0.025),
         sim_hi = apply(sim_runs, 2, quantile, 0.975),
         ratio = real / sim_mean,
         label = if_else(L == max(L), paste0(max(L), "+"), as.character(L)))
write_result(run_tab, "results/fig2_runs.csv")

# Pooled test over all streak lengths >= 2: weighted mean of observed - expected.
w <- real_streak$n[real_streak$k >= 2]
pooled_real <- sum(real_streak$diff[real_streak$k >= 2] * w) / sum(w)
pooled_sim <- as.numeric(sim_diff[, 2:K] %*% w / sum(w))
write_result(tibble(
  check = c("rallies", "sets", "matches", "simulated copies", "overall side-out rate",
            "between-set SD of side-out rate within a team-match", "shrinkage weight m (rallies)",
            "between-server SD of side-out rate within a team-match",
            "pooled diff, naive null 2.5%", "pooled diff, naive null 97.5%",
            "pooled observed - expected, streak >= 2", "null 2.5%", "null 97.5%",
            "share of runs of 4+ points (real)", "share of runs of 4+ points (simulated mean)"),
  value = c(nrow(r), nrow(sets), n_distinct(sets$match_id), R, mean(r$side_out),
            sqrt(tau2_set), m_set, sqrt(tau2_server),
            quantile(as.numeric(sim_team$diff[, 2:K] %*% w / sum(w)), c(0.025, 0.975)),
            pooled_real, quantile(pooled_sim, 0.025), quantile(pooled_sim, 0.975),
            run_tab$real[4] / run_tab$real[1], run_tab$sim_mean[4] / run_tab$sim_mean[1])),
  "results/fig2_checks.csv")

# ---- Figure ----------------------------------------------------------------------
pa <- run_tab |>
  ggplot(aes(x = factor(label, levels = label))) +
  geom_col(aes(y = real), fill = col_blue, width = 0.7) +
  geom_errorbar(aes(ymin = sim_lo, ymax = sim_hi), width = 0.35, colour = col_orange, linewidth = 0.8) +
  geom_point(aes(y = sim_mean), colour = col_orange, size = 2) +
  scale_y_log10(labels = scales::comma) +
  labs(title = "A. Runs are as long as chance predicts",
       subtitle = "Bars: real runs. Orange: simulation with\nindependent rallies (mean, 95% range)",
       x = "Run of at least ... points in a row", y = "Number of runs (log scale)") +
  theme_vnl()

pb_data <- streak_tab |>
  select(label, observed, expected) |>
  pivot_longer(-label, names_to = "what", values_to = "rate") |>
  mutate(what = recode(what, observed = "Real",
                       expected = "Expected from the match-up alone"))
pb <- ggplot(pb_data, aes(x = factor(label, levels = streak_tab$label), y = rate,
                          colour = what, group = what)) +
  geom_line(linewidth = 0.9) + geom_point(size = 2.2) +
  scale_colour_manual(values = c("Real" = col_blue,
                                 "Expected from the match-up alone" = col_orange), name = NULL) +
  scale_y_continuous(labels = scales::percent) +
  labs(title = "B. Long runs are harder to stop...",
       subtitle = "...because they happen in lopsided match-ups",
       x = "Opponent has won the last ... rallies", y = "Receiving team wins the rally") +
  theme_vnl()

pc_data <- streak_tab |>
  transmute(label, effect = -(diff - null_mean), lo = -(null_hi - null_mean), hi = -(null_lo - null_mean))
pc <- ggplot(pc_data, aes(x = factor(label, levels = label))) +
  geom_linerange(aes(ymin = lo, ymax = hi), colour = col_grey, linewidth = 6, alpha = 0.35) +
  geom_hline(yintercept = 0, colour = ink_soft, linewidth = 0.4) +
  geom_point(aes(y = effect), colour = col_blue, size = 2.6) +
  annotate("text", x = 0.55, y = max(pc_data$hi, pc_data$effect) * 0.95, hjust = 0, size = 3,
           colour = ink_soft, label = "above 0: the team on the run\nwins more than chance predicts") +
  scale_y_continuous(labels = \(x) sprintf("%+.0f", 100 * x)) +
  labs(title = "C. What is left is small",
       subtitle = "Momentum effect, real data vs simulation.\nGrey: 95% range if rallies are independent",
       x = "Team on the run has won the last ... rallies",
       y = "Extra rallies won per 100") +
  theme_vnl()

p <- (pa | pb | pc) +
  plot_annotation(caption = paste0(
    "Women's VNL 2018-2026 (no 2020 edition): ", scales::comma(nrow(r)), " rallies in ", scales::comma(nrow(sets)),
    " sets. Expected rates use each team's side-out rate in the same match. ",
    R, " simulated copies of every set use set-level rates and the real scoring rules."),
    theme = theme(plot.caption = element_text(colour = ink_soft, hjust = 0)))
save_fig(p, "figures/fig2_momentum.png", width = 14, height = 5.2)
