# Download rally-by-rally data for every women's VNL match from the FIVB
# Volleyball Information System (VIS) public web service.
#
# Two requests are used:
#   GetVolleyMatchList  match numbers, teams and results for one tournament
#   GetVolleyLive       the full live record of one match. With
#                       Options = 9733 it contains every rally (score after
#                       the rally, both line-ups, every touch with its skill
#                       and grade, timeouts, substitutions, challenges, time
#                       offsets). 9733 = Events (1) + EventsTimeOffsets (4) +
#                       Information (8) + SetLineUp (16) + Score (128) +
#                       RallyLineUp (512) + RallyScore (1024) +
#                       EventsRallies (8192).
#
# Files already on disk are not downloaded again (this includes the match
# list, so a saved snapshot is never refreshed), and the script waits one
# second between requests to be polite to the FIVB server. A full download
# takes about 20-30 minutes.
#
# Output: data/raw/vis/match_list.csv
#         data/raw/vis/<season>/<match number>.xml.gz
#         data/raw/vis/manifest.csv   one row per match file with its MD5
#                                     checksum (written last; used by make)

suppressPackageStartupMessages({
  library(xml2)
  library(curl)
})

vis_url <- "https://www.fivb.org/Vis2009/XmlRequest.asmx"
# VIS tournament numbers of the women's VNL (the 2020 edition was cancelled).
tournaments <- c(`2018` = 1082, `2019` = 1122, `2021` = 1216, `2022` = 1257,
                 `2023` = 1345, `2024` = 1440, `2025` = 1543, `2026` = 1662)
out_dir <- "data/raw/vis"
dir.create(out_dir, recursive = TRUE, showWarnings = FALSE)

vis_get <- function(request, tries = 4) {
  url <- paste0(vis_url, "?Request=", curl_escape(request))
  for (i in seq_len(tries)) {
    res <- tryCatch(curl_fetch_memory(url, handle = new_handle(timeout = 120)),
                    error = function(e) NULL)
    if (!is.null(res) && res$status_code == 200) return(rawToChar(res$content))
    Sys.sleep(5 * i)
  }
  stop("VIS request failed: ", request)
}

# ---- 1. Match lists --------------------------------------------------------
fields <- "No NoInTournament DateLocal TeamNameA TeamNameB TeamCodeA TeamCodeB MatchPointsA MatchPointsB Status City PoolName"
list_path <- file.path(out_dir, "match_list.csv")
if (file.exists(list_path)) {
  match_list <- read.csv(list_path, colClasses = c(match_no = "character"))
} else {
match_list <- do.call(rbind, lapply(names(tournaments), function(season) {
  req <- sprintf('<Request Type="GetVolleyMatchList" Fields="%s"><Filter NoTournament="%d" /></Request>',
                 fields, tournaments[[season]])
  doc <- read_xml(vis_get(req))
  m <- xml_find_all(doc, "//VolleyballMatch")
  Sys.sleep(1)
  data.frame(season = as.integer(season), tournament = tournaments[[season]],
             match_no = xml_attr(m, "No"), no_in_tournament = as.integer(xml_attr(m, "NoInTournament")),
             date = xml_attr(m, "DateLocal"), city = xml_attr(m, "City"), pool = xml_attr(m, "PoolName"),
             team_a = xml_attr(m, "TeamNameA"), team_b = xml_attr(m, "TeamNameB"),
             code_a = xml_attr(m, "TeamCodeA"), code_b = xml_attr(m, "TeamCodeB"),
             sets_a = as.integer(xml_attr(m, "MatchPointsA")), sets_b = as.integer(xml_attr(m, "MatchPointsB")),
             status = xml_attr(m, "Status"))
}))
write.csv(match_list, list_path, row.names = FALSE)
}
message("Match list: ", nrow(match_list), " matches")

# ---- 2. Live (rally-by-rally) records -------------------------------------------
todo <- match_list[match_list$sets_a + match_list$sets_b >= 3, ]
for (i in seq_len(nrow(todo))) {
  path <- file.path(out_dir, todo$season[i], paste0(todo$match_no[i], ".xml.gz"))
  if (file.exists(path)) next
  dir.create(dirname(path), showWarnings = FALSE)
  req <- sprintf('<Requests><Request Type="GetVolleyLive" No="%s" Options="9733" /></Requests>',
                 todo$match_no[i])
  txt <- vis_get(req)
  con <- gzfile(path, "wb"); writeLines(txt, con, useBytes = TRUE); close(con)
  if (i %% 50 == 0) message(i, " / ", nrow(todo))
  Sys.sleep(1)
}
files <- list.files(out_dir, pattern = "xml.gz$", recursive = TRUE)
manifest <- data.frame(file = files, md5 = unname(tools::md5sum(file.path(out_dir, files))))
write.csv(manifest, file.path(out_dir, "manifest.csv"), row.names = FALSE)
message("Done: ", length(files), " match files")
