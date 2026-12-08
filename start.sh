#!/bin/bash
# Build the project image and start RStudio Server in it, with this folder
# mounted at /home/rstudio/work. Open http://localhost:8787 and log in as
# user "rstudio" with the password you set below.
#
# Usage:  PASSWORD=choose_a_password ./start.sh
#
# The image is built for linux/amd64 (rocker/verse has no arm64 build), so on
# Apple-silicon Macs Docker runs it under emulation.
set -euo pipefail

if [ -z "${PASSWORD:-}" ]; then
  echo "Set a password first, e.g.:  PASSWORD=choose_a_password ./start.sh" >&2
  exit 1
fi

docker build --platform linux/amd64 -t vnl-women .

docker run --rm -it --platform linux/amd64 \
  -e PASSWORD="$PASSWORD" \
  -p 8787:8787 \
  -v "$(pwd)":/home/rstudio/work \
  vnl-women
