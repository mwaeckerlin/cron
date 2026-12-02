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
if [[ ( "$1" == volume || "$1" == network ) && "$2" == ls ]]; then
    mode="${FAKE_VOLUMES:-absent}"
    [[ "$1" == network ]] && mode="${FAKE_NETWORKS:-absent}"
    # the query is `--filter label=...` or `--filter name=...`; FAKE_VIA names the one that answers,
    # the other one is listed successfully and empty
    query="${4%%=*}"
    [[ "${FAKE_VIA:-both}" != both && "${FAKE_VIA}" != "${query}" ]] && exit 0
    project="${COMPOSE_PROJECT_NAME:-}"
    owner="${FAKE_OWNER:-${E2E_OWNER:-}}"
    case "${mode}" in
        fail) exit 1 ;;
        substring) echo "other-${project}_x ffffffff" ;;
        own) echo "${project}_x ${owner}" ;;
        foreign) echo "${project}_x ffffffff" ;;
        unlabelled) echo "${project}_x " ;;
        mixed) echo "${project}_x ${owner}"; echo "${project}_y " ;;
    esac
    exit 0
fi
if [[ "$1" == ps ]]; then
    case "${FAKE_PS}" in
        fail) exit 1 ;;
        own) echo "c1 ${E2E_OWNER}" ;;
        foreign) echo "c1 ffffffff" ;;
        unlabelled) echo "c1 " ;;
        own_then_unlabelled) echo "c1 ${E2E_OWNER}"; echo "c2 " ;;
    esac
fi
if [[ "$*" == *" down "* && "${FAKE_DOWN:-}" == fail ]]; then
    exit 1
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
    OUTPUT=$(FAKE_PS="$1" FAKE_DOWN="${2:-}" e2e_cleanup 2>&1)
    STATUS=$?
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

_cleanup unlabelled
if [[ ${CHANGED} -eq 0 && "${OUTPUT}" == *"container of another owner"* ]]; then
    _pass "unlabelled_container_keeps_the_stack"
else
    _fail "unlabelled_container_keeps_the_stack" "changed ${CHANGED}: ${OUTPUT}"
fi

_cleanup own_then_unlabelled
if [[ ${CHANGED} -eq 0 && "${OUTPUT}" == *"container of another owner"* ]]; then
    _pass "own_containers_then_unlabelled_one_keep_the_stack"
else
    _fail "own_containers_then_unlabelled_one_keep_the_stack" "changed ${CHANGED}: ${OUTPUT}"
fi

_cleanup own
if [[ ${CHANGED} -eq 1 ]]; then
    _pass "own_containers_are_removed"
else
    _fail "own_containers_are_removed" "changed ${CHANGED}: ${OUTPUT}"
fi

_cleanup own fail
if [[ ${STATUS} -ne 0 && "${OUTPUT}" == *"could not be removed"* ]] && ! grep -q '^image rm' "${FAKE_DOCKER_LOG}"; then
    _pass "failed_down_fails_the_cleanup"
else
    _fail "failed_down_fails_the_cleanup" "exit ${STATUS}: ${OUTPUT}"
fi

_cleanup empty
if [[ ${STATUS} -eq 0 && ${CHANGED} -eq 1 ]]; then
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

# the volumes and networks of the project are owner-checked as the containers are: with no container
# listed, a missing, foreign or mixed owner or a failed listing, found by the label query or by the
# name query alone, keeps everything; a name that only contains the project name is no resource of it
for kind in volume network; do
    for via in name label; do
        for state in unlabelled foreign mixed fail; do
            volumes=absent
            networks=absent
            if [[ "${kind}" == volume ]]; then volumes="${state}"; else networks="${state}"; fi
            export FAKE_VOLUMES="${volumes}" FAKE_NETWORKS="${networks}" FAKE_VIA="${via}"
            _cleanup empty
            unset FAKE_VOLUMES FAKE_NETWORKS FAKE_VIA
            if [[ ${STATUS} -ne 0 && ${CHANGED} -eq 0 && ( "${OUTPUT}" == *"another owner"* || "${OUTPUT}" == *"could not be listed"* ) ]]; then
                _pass "via_${via}_${state}_${kind}s_keep_the_stack"
            else
                _fail "via_${via}_${state}_${kind}s_keep_the_stack" "exit ${STATUS}, changed ${CHANGED}: ${OUTPUT: -300}"
            fi
        done
    done
    volumes=absent
    networks=absent
    if [[ "${kind}" == volume ]]; then volumes=substring; else networks=substring; fi
    export FAKE_VOLUMES="${volumes}" FAKE_NETWORKS="${networks}" FAKE_VIA=name
    _cleanup empty
    unset FAKE_VOLUMES FAKE_NETWORKS FAKE_VIA
    if [[ ${CHANGED} -eq 1 ]]; then _pass "unrelated_substring_${kind}_name_does_not_block_the_removal"; else _fail "unrelated_substring_${kind}_name_does_not_block_the_removal" "exit ${STATUS}, changed ${CHANGED}: ${OUTPUT: -300}"; fi
done
export FAKE_VOLUMES=own FAKE_NETWORKS=own
_cleanup empty
unset FAKE_VOLUMES FAKE_NETWORKS
if [[ ${CHANGED} -eq 1 ]]; then _pass "owned_volumes_and_networks_do_not_block_the_removal"; else _fail "owned_volumes_and_networks_do_not_block_the_removal" "exit ${STATUS}, changed ${CHANGED}: ${OUTPUT: -300}"; fi

# negative in a copy: without the volume and network check, the same foreign volume is removed with the stack
LOOP='for kind in volume network; do'
NOLOOP='for kind in; do'
mkdir -p "$(dirname "${WORK}/mutant/e2e-stack.sh")"
MUTANT=$(<"${TESTS}/e2e-stack.sh")
MUTANT="${MUTANT/"${LOOP}"/"${NOLOOP}"}"
printf '%s\n' "${MUTANT}" > "${WORK}/mutant/e2e-stack.sh"
if [[ "${MUTANT}" != *"${LOOP}"* ]]; then
    : > "${FAKE_DOCKER_LOG}"
    OUTPUT=$(FAKE_PS=empty FAKE_VOLUMES=foreign FAKE_VIA=label bash -c 'source "$1"; e2e_cleanup' _ "${WORK}/mutant/e2e-stack.sh" 2>&1)
    STATUS=$?
    CHANGED=0
    grep -q -E '^(compose .* down|image rm)' "${FAKE_DOCKER_LOG}" && CHANGED=1
    if [[ ${CHANGED} -eq 1 ]]; then _pass "mutant_without_the_volume_and_network_check_removes_the_foreign_volume"; else _fail "mutant_without_the_volume_and_network_check_removes_the_foreign_volume" "exit ${STATUS}, changed ${CHANGED}: ${OUTPUT: -300}"; fi
else
    _fail "mutant_of_the_volume_check_was_built" "the loop of the owner check has another form"
fi

echo ""
echo "==> Ownership contract results: ${PASS} passed, ${FAIL} failed"
if [[ ${FAIL} -gt 0 ]]; then
    echo "==> Failed contracts: ${FAILED_NAMES[*]}"
    exit 1
fi
