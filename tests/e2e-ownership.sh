#!/usr/bin/env bash
# Ownership contract of tests/e2e-stack.sh with a fake `docker` first in PATH: a
# stack is removed only when its containers were listed and carry this
# checkout's owner label, and no run starts while the checkout's lock is held.
# The fake docker records its calls; no stack is started.
#
# Usage: tests/e2e-ownership.sh

set -uo pipefail
TESTS="$(cd "$(dirname "$0")" && pwd)"

PASS=0
FAIL=0
declare -a FAILED_NAMES

_pass() { PASS=$((PASS + 1)); echo "  PASS  $1"; }
_fail() { FAIL=$((FAIL + 1)); FAILED_NAMES+=("$1"); echo "  FAIL  $1: $2"; }

WORK=$(mktemp -d)
trap 'rm -rf "${WORK}"' EXIT
mkdir "${WORK}/bin"
cat > "${WORK}/bin/docker" << 'FAKE'
#!/usr/bin/env bash
echo "$*" >> "${FAKE_DOCKER_LOG}"
if [[ "$1" == ps ]]; then
    case "${FAKE_PS}" in
        fail) exit 1 ;;
        own) echo "${E2E_OWNER}" ;;
        foreign) echo "ffffffff" ;;
    esac
fi
exit 0
FAKE
chmod +x "${WORK}/bin/docker"
export PATH="${WORK}/bin:${PATH}"
export FAKE_DOCKER_LOG="${WORK}/docker.log"
export E2E_OWNER="0123abcd"
export E2E_RUN="${E2E_OWNER}-1"
export COMPOSE_PROJECT_NAME="cron-e2e-${E2E_RUN}"
export E2E_IMAGES="mwaeckerlin/cron-e2e:${E2E_RUN}"
export E2E_LOCK_FILE="${WORK}/e2e.lock"
source "${TESTS}/e2e-stack.sh"

# runs the cleanup with the fake listing $1; CHANGED=1 when the fake docker saw a command that removes
_cleanup() {
    : > "${FAKE_DOCKER_LOG}"
    OUTPUT=$(FAKE_PS="$1" e2e_cleanup 2>&1)
    CHANGED=0
    grep -q -E '^(compose .* down|image rm)' "${FAKE_DOCKER_LOG}" && CHANGED=1
}

echo "==> Ownership contract: tests/e2e-stack.sh"

_cleanup fail
if [[ ${CHANGED} -eq 0 && "${OUTPUT}" == *"could not be listed"* ]]; then
    _pass "failed_listing_keeps_the_stack"
else
    _fail "failed_listing_keeps_the_stack" "changed ${CHANGED}: ${OUTPUT}"
fi

_cleanup foreign
if [[ ${CHANGED} -eq 0 && "${OUTPUT}" == *"container of another owner"* ]]; then
    _pass "container_of_another_owner_keeps_the_stack"
else
    _fail "container_of_another_owner_keeps_the_stack" "changed ${CHANGED}: ${OUTPUT}"
fi

_cleanup own
if [[ ${CHANGED} -eq 1 ]]; then
    _pass "own_containers_are_removed"
else
    _fail "own_containers_are_removed" "changed ${CHANGED}: ${OUTPUT}"
fi

_cleanup empty
if [[ ${CHANGED} -eq 1 ]]; then
    _pass "stack_without_containers_is_removed"
else
    _fail "stack_without_containers_is_removed" "changed ${CHANGED}: ${OUTPUT}"
fi

# the lock of the checkout is held by another process: no run starts
exec 8> "${E2E_LOCK_FILE}"
flock -n 8
OUTPUT=$(e2e_lock "${WORK}" 2>&1)
STATUS=$?
if [[ ${STATUS} -ne 0 && "${OUTPUT}" == *"another run of the end-to-end suite"* ]]; then
    _pass "run_does_not_start_while_the_lock_is_held"
else
    _fail "run_does_not_start_while_the_lock_is_held" "exit ${STATUS}: ${OUTPUT}"
fi
exec 8>&-
OUTPUT=$(e2e_lock "${WORK}" 2>&1)
STATUS=$?
if [[ ${STATUS} -eq 0 ]]; then
    _pass "run_starts_when_the_lock_is_free"
else
    _fail "run_starts_when_the_lock_is_free" "exit ${STATUS}: ${OUTPUT}"
fi

echo ""
echo "==> Ownership contract results: ${PASS} passed, ${FAIL} failed"
if [[ ${FAIL} -gt 0 ]]; then
    echo "==> Failed contracts: ${FAILED_NAMES[*]}"
    exit 1
fi
