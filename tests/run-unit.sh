#!/usr/bin/env bash
# Unit tests of cron.cpp (tests/unit/*.cpp), compiled and run in a container.
#
# Usage: bash tests/run-unit.sh [SOURCE_DIR]
# SOURCE_DIR holds cron.cpp and tests/unit/; default is this project.
set -euo pipefail

cd "$(dirname "$0")/.."
SOURCE="${1:-.}"
IMAGE="mwaeckerlin/cron-unit"

trap 'docker rmi -f "${IMAGE}" > /dev/null 2>&1 || true' EXIT

echo "==> Unit tests"
docker build -f "${SOURCE}/tests/unit/Dockerfile" -t "${IMAGE}" "${SOURCE}" > /dev/null
docker run --rm "${IMAGE}"
