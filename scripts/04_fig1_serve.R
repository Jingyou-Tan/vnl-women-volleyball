# Figure 1: the serve sets the price of the rally. Should players serve harder?
#
# A. Every rally starts with a serve. We split serves by the first contact
#    (ace, serve error, or the receiver's reception grade) and show how often
#    the receiving team then wins the rally. (The VIS feed grades a reception
#    only as excellent or error, and a reception error is scored as the
#    server's ace, so there are three reception-side groups at most.)
# B/C. A tougher serve gives more aces and worse receptions but also more
#    errors. We compare servers *within the same team and season* (so team
#    quality, blockers and defence are held fixed): does a server who misses
#    more win more or fewer rallies on her serve?
#
#    A trap: serve errors are part of the rallies we score, so a server who is
#    unlucky with errors automatically has fewer break points. To avoid this
#    mechanical link we split each server's serves into two random halves,
#    measure the error rate in one half and the outcomes in the other, and
#    then swap (cross-fitting). The slope is then corrected for the noise in
#    the measured error rate (divided by the split-half reliability).
#    CIs: bootstrap over team-seasons.
#
# Input : data/clean/rally_features.csv
# Output: figures/fig1_serve.png, results/fig1_outcomes.csv,
#         results/fig1_servers.csv, results/fig1_slopes.csv, results/fig1_checks.csv

source("scripts/helpers.R")
set.seed(611)

serves <- read_rallies() |>
  filter(!is.na(serve_result)) |>
  mutate(server = word(if_else(serve_team == team_a, lineup_a, lineup_b), 1),
         outcome = case_when(serve_result == "Ace" ~ "Ace",
                             serve_result == "Serve error" ~ "Serve error",
                             reception == "Excellent" ~ "Excellent reception",
                             TRUE ~ "Ordinary reception"),
         error = serve_result == "Serve error", ace = serve_result == "Ace",
         good_rec = outcome == "Excellent reception", brk = !side_out)

# ---- A: the price of each first contact ---------------------------------------
order_a <- c("Ace", "Ordinary reception", "Excellent reception", "Serve error")
outcomes <- serves |>
  group_by(outcome) |>
  summarise(n = n(), side_out = mean(side_out), .groups = "drop") |>
  mutate(share = n / sum(n), outcome = factor(outcome, levels = order_a)) |>
  arrange(outcome) |>
  mutate(xmax = cumsum(share), xmin = xmax - share)
write_result(outcomes, "results/fig1_outcomes.csv")

# ---- B/C: servers within the same team-season -----------------------------------
MIN_SERVES <- 60
srv <- serves |>
  group_by(season, serve_team, server) |>
  filter(n() >= MIN_SERVES) |>
  mutate(half = sample(rep(1:2, length.out = n()))) |>
  group_by(season, serve_team) |>
  filter(n_distinct(server) >= 3) |>
  ungroup() |>
  mutate(ts = paste(season, serve_team))

centre <- function(x, w, g) x - ave(x * w, g, FUN = sum) / ave(w, g, FUN = sum)

# One row per server and half: rates centred on the team-season.
by_half <- srv |>
  group_by(ts, server, half) |>
  # excellent receptions are counted among serves in play only, so that a
  # serve error does not count as "one fewer excellent reception" by itself
  summarise(good_rec = mean(good_rec[!error & !ace]), n = n(), error = mean(error), ace = mean(ace),
            brk = mean(brk), .groups = "drop") |>
  group_by(half) |>
  mutate(across(c(error, ace, good_rec, brk), \(x) centre(x, n, ts))) |>
  ungroup()

slopes_stat <- function(d) {
  h1 <- filter(d, half == 1); h2 <- filter(d, half == 2)
  both <- inner_join(h1, h2, by = c("ts", "server"), suffix = c("_1", "_2"))
  w <- both$n_1 + both$n_2
  rel <- cov.wt(cbind(both$error_1, both$error_2), wt = w, cor = TRUE)$cor[1, 2]
  slope <- function(y) {
    # x from one half, y from the other, both directions
    s1 <- coef(lm(both[[paste0(y, "_2")]] ~ both$error_1, weights = w))[2]
    s2 <- coef(lm(both[[paste0(y, "_1")]] ~ both$error_2, weights = w))[2]
    unname((s1 + s2) / 2 / rel)
  }
  tibble(what = c("Aces\n(per serve)", "Opponent's excellent\nreceptions (per serve\nin play)", "Rallies won\non serve (per serve)"),
         slope = c(slope("ace"), slope("good_rec"), slope("brk")),
         reliability = rel)
}
boot_ts <- function(d, B = 500) {
  point <- slopes_stat(d)
  ids <- split(seq_len(nrow(d)), d$ts)
  # a team-season drawn twice gets a new id each time, so its servers are not merged
  one_draw <- function() {
    pick <- sample(length(ids), replace = TRUE)
    d[unlist(ids[pick]), ] |> mutate(ts = paste(ts, rep(seq_along(pick), lengths(ids[pick]))))
  }
  b <- map_dfr(seq_len(B), \(i) slopes_stat(one_draw()) |> mutate(.b = i))
  point |> left_join(b |> group_by(what) |>
                       summarise(lo = quantile(slope, 0.025), hi = quantile(slope, 0.975)), by = "what")
}
slopes <- boot_ts(by_half)
write_result(slopes, "results/fig1_slopes.csv")

# For the scatter: full-sample rates, centred on the team-season.
servers <- srv |>
  group_by(ts, season, serve_team, server) |>
  summarise(n = n(), error = mean(error), brk = mean(brk), .groups = "drop") |>
  mutate(error_c = centre(error, n, ts), brk_c = centre(brk, n, ts))
write_result(servers, "results/fig1_servers.csv")

write_result(tibble(
  check = c("serves with a known first contact", "servers (server-seasons) with 60+ serves",
            "team-seasons with 3+ such servers", "split-half reliability of error rate",
            "spread (SD) of server error rates within team-season"),
  value = c(nrow(serves), nrow(servers), n_distinct(servers$ts), slopes$reliability[1],
            sd(servers$error_c))),
  "results/fig1_checks.csv")

# ---- Figure ----------------------------------------------------------------------
fills <- c("Ace" = col_blue, "Ordinary reception" = col_grey,
           "Excellent reception" = "#f4b393", "Serve error" = col_orange)
pa <- ggplot(outcomes) +
  geom_rect(aes(xmin = xmin, xmax = xmax, ymin = 0, ymax = side_out, fill = outcome),
            colour = "white", linewidth = 0.6) +
  geom_text(aes(x = (xmin + xmax) / 2, y = pmax(side_out, 0) + 0.04,
                label = sprintf("%.0f%%", 100 * side_out)), size = 3.2, colour = ink) +
  geom_text(aes(x = (xmin + xmax) / 2, y = -0.06, label = sprintf("%.0f%%\nof serves", 100 * share)),
            size = 2.8, colour = ink_soft, lineheight = 0.9) +
  scale_fill_manual(values = fills, name = NULL) +
  scale_x_continuous(labels = NULL, breaks = NULL) +
  scale_y_continuous(labels = scales::percent, limits = c(-0.12, 1.08), breaks = seq(0, 1, 0.25)) +
  guides(fill = guide_legend(nrow = 2)) +
  labs(title = "A. Rally outcome by first contact",
       subtitle = "Width: share of serves. Height: receiving team\nwins the rally",
       x = NULL, y = "Receiving team wins the rally") +
  theme_vnl()

pb <- ggplot(servers, aes(x = error_c, y = brk_c)) +
  geom_hline(yintercept = 0, colour = band_fill) + geom_vline(xintercept = 0, colour = band_fill) +
  geom_point(aes(size = n), colour = col_blue, alpha = 0.35) +
  geom_smooth(aes(weight = n), method = "lm", formula = y ~ x, se = FALSE, colour = col_orange, linewidth = 0.9) +
  scale_size_area(max_size = 3, guide = "none") +
  scale_x_continuous(labels = \(x) sprintf("%+.0f", 100 * x)) +
  scale_y_continuous(labels = \(x) sprintf("%+.0f", 100 * x)) +
  labs(title = "B. Serve errors and rallies won on serve",
       subtitle = "Each dot: one server in one season, compared\nwith her teammates (points per 100 serves)",
       x = "Serve error rate vs teammates", y = "Rallies won on serve vs teammates") +
  theme_vnl()

pc <- slopes |>
  mutate(what = factor(what, levels = rev(what))) |>
  ggplot(aes(y = what, x = slope)) +
  geom_vline(xintercept = 0, colour = ink_soft, linewidth = 0.4) +
  geom_pointrange(aes(xmin = lo, xmax = hi), colour = col_blue, size = 0.45, linewidth = 0.9) +
  geom_text(aes(label = sprintf("%+.2f", slope)), nudge_y = 0.28, size = 3.2, colour = ink) +
  labs(title = "C. Effect of one additional serve error",
       subtitle = "Change per extra error, cross-fitted and\ncorrected for noise (95% CI)",
       x = "Change per extra serve error", y = NULL) +
  theme_vnl()

p <- (pa | pb | pc) + plot_layout(widths = c(1.2, 1, 1)) +
  plot_annotation(caption = paste0(
    "Women's VNL 2018-2026: ", scales::comma(nrow(serves)), " serves with a recorded first contact. B and C: ",
    nrow(servers), " server-seasons with ", MIN_SERVES, "+ serves, compared only with teammates in the same season. ",
    "CIs: bootstrap over team-seasons."),
    theme = theme(plot.caption = element_text(colour = ink_soft, hjust = 0)))
save_fig(p, "figures/fig1_serve.png", width = 14, height = 5.4)
