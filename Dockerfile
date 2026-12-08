# Analysis environment for the women's VNL project.
# rocker/verse 4.4.2 ships R 4.4.2, RStudio Server, the tidyverse, rmarkdown
# and pandoc. Its CRAN repository is pinned to a dated snapshot, so the extra
# packages below install the same versions on every build.
FROM rocker/verse:4.4.2

RUN apt-get update \
 && apt-get install -y --no-install-recommends make \
 && rm -rf /var/lib/apt/lists/*

RUN install2.r --error --skipinstalled tidyverse rmarkdown knitr patchwork scales xml2 curl

WORKDIR /home/rstudio/work
