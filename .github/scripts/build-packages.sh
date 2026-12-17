#!/usr/bin/env bash

set -euo pipefail

rm -rf packages
mkdir -p packages

# Keep compiling independent files after a failure so one run reports every
# availability issue; a failed make still stops packaging and artifact upload.
make -k package-rootful FINALPACKAGE=1 _THEOS_MAKEFLAGS=--keep-going
make -k package-rootless FINALPACKAGE=1 _THEOS_MAKEFLAGS=--keep-going
make -k package-roothide FINALPACKAGE=1 _THEOS_MAKEFLAGS=--keep-going
