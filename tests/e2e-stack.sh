#!/usr/bin/env bash
# Ownership of the e2e stack, sourced by tests/run-e2e.sh. Needs E2E_OWNER (the
# hash of the checkout), E2E_RUN, COMPOSE_PROJECT_NAME and E2E_IMAGES.

# one run of this checkout at a time, before any stack changes
e2e_lock() {
    local lock_file="${E2E_LOCK_FILE:-${1}/build/e2e.lock}"
    mkdir -p "$(dirname "${lock_file}")"
    exec 9> "${lock_file}"
    if ! flock -n 9; then
        echo "FAIL  another run of the end-to-end suite of this checkout runs"
        return 1
    fi
}

# no container of the stack carries another owner label; a listing that fails keeps the stack
e2e_owned() {
    local listing
    if ! listing=$(docker ps -a --filter "label=com.docker.compose.project=${COMPOSE_PROJECT_NAME}" --format '{{.Label "cron.e2e-owner"}}'); then
        echo "the containers of the stack ${COMPOSE_PROJECT_NAME} could not be listed, so the stack stays" >&2
        return 1
    fi
    [[ -z "${listing}" ]] || ! grep -q -v -x "${E2E_OWNER}" <<< "${listing}"
}

# removes what this run created and nothing else
e2e_cleanup() {
    if ! e2e_owned; then
        echo "the stack ${COMPOSE_PROJECT_NAME} holds a container of another owner and stays"
        return 0
    fi
    docker compose --profile broken down -v --remove-orphans > /dev/null 2>&1 || true
    docker image rm ${E2E_IMAGES} > /dev/null 2>&1 || true
}
