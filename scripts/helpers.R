# Shared helpers for the analysis scripts. Sourced from the project root.

suppressPackageStartupMessages({
  library(tidyverse)
  library(patchwork)
})

# Colours (validated categorical palette, light mode) and text inks.
col_blue   <- "#2a78d6"
col_orange <- "#eb6834"
col_aqua   <- "#1baf7a"
col_grey   <- "#8a8984"
ink        <- "#0b0b0b"
ink_soft   <- "#52514e"
band_fill  <- "#ecebe6"

theme_vnl <- function(base_size = 11) {
  theme_minimal(base_size = base_size) +
    theme(
      plot.background = element_rect(fill = "white", colour = NA),
      panel.grid.minor = element_blank(),
      panel.grid.major = element_line(colour = "#e6e5e0", linewidth = 0.3),
      axis.text = element_text(colour = ink_soft),
      axis.title = element_text(colour = ink),
      strip.text = element_text(face = "bold", colour = ink, hjust = 0),
      plot.title = element_text(face = "bold", colour = ink),
      plot.subtitle = element_text(colour = ink_soft),
      plot.caption = element_text(colour = ink_soft, hjust = 0),
      legend.position = "top",
      legend.justification = "left"
    )
}

save_fig <- function(plot, path, width = 8, height = 5) {
  dir.create(dirname(path), recursive = TRUE, showWarnings = FALSE)
  ggsave(path, plot, width = width, height = height, dpi = 150, bg = "white")
  message("Wrote ", path)
}

write_result <- function(df, path) {
  dir.create(dirname(path), recursive = TRUE, showWarnings = FALSE)
  write_csv(df, path)
  message("Wrote ", path)
}

# Rally table used by every figure (sets whose score could not be rebuilt
# are already removed by scripts/02_rally_features.R).
read_rallies <- function() {
  read_csv("data/clean/rally_features.csv", show_col_types = FALSE,
           col_types = cols(match_no = col_character())) |>
    mutate(match_id = paste(season, match_no))
}

# Bootstrap over matches. `stat_fn` takes a data frame and returns a data
# frame of named statistics (one row per group, numeric columns). Returns the
# point estimate with 2.5% / 97.5% quantiles for every numeric column.
match_bootstrap <- function(df, stat_fn, B = 500, id = "match_id") {
  point <- stat_fn(df)
  rows_by_id <- split(seq_len(nrow(df)), df[[id]])
  boots <- map_dfr(seq_len(B), \(b) {
    pick <- sample(length(rows_by_id), replace = TRUE)
    stat_fn(df[unlist(rows_by_id[pick], use.names = FALSE), ]) |> mutate(.b = b)
  })
  keys <- names(point)[!map_lgl(point, is.numeric)]
  vals <- names(point)[map_lgl(point, is.numeric)]
  ci <- boots |>
    group_by(across(all_of(keys))) |>
    summarise(across(all_of(vals), list(lo = \(x) quantile(x, 0.025, na.rm = TRUE),
                                        hi = \(x) quantile(x, 0.975, na.rm = TRUE))),
              .groups = "drop")
  if (length(keys) == 0) bind_cols(point, ci) else left_join(point, ci, by = keys)
}

# Leave-one-out mean within groups: for each row, the mean of `x` over the
# other rows of the same group. Used as a row's expected value when the row
# itself must not count (e.g. a team's side-out rate in the rest of a match).
loo_mean <- function(x, n_min = 2) {
  n <- length(x)
  if (n < n_min) return(rep(NA_real_, n))
  (sum(x) - x) / (n - 1)
}
