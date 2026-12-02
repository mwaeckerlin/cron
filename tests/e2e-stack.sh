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

# every container of the stack carries this checkout's owner label, one line "<id> <owner>" each, so a
# container without label is a line too; a listing that fails keeps the stack, a successful empty one is owned
e2e_owned() {
    local listing
    if ! listing=$(docker ps -a --filter "label=com.docker.compose.project=${COMPOSE_PROJECT_NAME}" --format '{{.ID}} {{.Label "cron.e2e-owner"}}'); then
        echo "the containers of the stack ${COMPOSE_PROJECT_NAME} could not be listed, so the stack stays" >&2
        return 1
    fi
    if [[ -n "${listing}" ]] && grep -q -v -x -E "[^ ]+ ${E2E_OWNER}" <<< "${listing}"; then
        return 1
    fi
    local owner
    local kind filter name
    for kind in volume network; do
        for filter in "label=com.docker.compose.project=${COMPOSE_PROJECT_NAME}" "name=${COMPOSE_PROJECT_NAME}_"; do
            if ! listing=$(docker "${kind}" ls --filter "${filter}" --format '{{.Name}} {{.Label "cron.e2e-owner"}}'); then
                echo "the ${kind}s of the stack ${COMPOSE_PROJECT_NAME} could not be listed, so the stack stays" >&2
                return 1
            fi
            while read -r name owner; do
                [[ -z "${name}" ]] && continue
                # the name filter matches inside a name; only the prefix belongs to this project
                [[ "${filter}" == name=* && "${name}" != "${COMPOSE_PROJECT_NAME}_"* ]] && continue
                if [[ "${owner}" != "${E2E_OWNER}" ]]; then
                    echo "the stack ${COMPOSE_PROJECT_NAME} holds the ${kind} ${name} of another owner, or of none, and stays" >&2
                    return 1
                fi
            done <<< "${listing}"
        done
    done
    return 0
}

# removes what this run created and nothing else
e2e_cleanup() {
    if ! e2e_owned; then
        echo "the stack ${COMPOSE_PROJECT_NAME} holds a container of another owner and stays"
        return 1
    fi
    if ! docker compose --profile broken down -v --remove-orphans > /dev/null 2>&1; then
        echo "the stack ${COMPOSE_PROJECT_NAME} could not be removed" >&2
        return 1
    fi
    docker image rm ${E2E_IMAGES} > /dev/null 2>&1 || true
}
