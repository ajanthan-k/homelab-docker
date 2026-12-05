#!/usr/bin/env bash
# Weekly backup, run as root:
#   1. dump every running Postgres container into its stack folder
#   2. one restic snapshot of /docker (tag: docker) straight to R2, then prune
#
# Restore one stack:  restic restore latest --tag docker --include /docker/stacks/<name> --target /
# Other sources later get their own tag (e.g. nas:photos) in the same repo.
set -uo pipefail

ROOT=/docker
CONF=/root/.config/restic
export RESTIC_PASSWORD_FILE=$CONF/password
# RESTIC_R2_REPOSITORY, AWS_ACCESS_KEY_ID, AWS_SECRET_ACCESS_KEY
set -a; . "$CONF/r2.env"; set +a
export RESTIC_REPOSITORY=$RESTIC_R2_REPOSITORY
TAG=docker
KEEP=(--keep-weekly 8 --keep-monthly 12)

failed=()
log() { printf '%s %s\n' "$(date '+%F %T')" "$*"; }

dump_dir() {
    [[ $1 == "$ROOT"/stacks/* ]] && echo "$1/data/db-dump" || echo "$1/db-dump"
}

dump_postgres() {
    local c dir user out
    for c in $(docker ps --filter status=running --format '{{.Names}} {{.Image}}' | awk '$2 ~ /postgres|postgis/ {print $1}'); do
        dir=$(docker inspect -f '{{index .Config.Labels "com.docker.compose.project.working_dir"}}' "$c")
        [[ -n $dir && -d $dir ]] || { log "skip dump $c: no compose dir"; continue; }
        user=$(docker exec "$c" sh -c 'echo "${POSTGRES_USER:-postgres}"')
        out=$(dump_dir "$dir")
        mkdir -p "$out"
        if docker exec "$c" pg_dumpall -U "$user" --clean --if-exists | gzip > "$out/$c.sql.gz.tmp"; then
            mv "$out/$c.sql.gz.tmp" "$out/$c.sql.gz"
            log "dumped $c"
        else
            rm -f "$out/$c.sql.gz.tmp"
            failed+=("dump:$c")
            log "ERROR dump $c failed"
        fi
    done
}

main() {
    [[ $EUID -eq 0 ]] || { echo "run as root" >&2; exit 1; }

    dump_postgres

    if restic backup --quiet --host docker --tag "$TAG" \
        --exclude-file "$ROOT/scripts/backup-excludes.txt" --exclude-caches "$ROOT"; then
        log "backed up $ROOT"
    else
        failed+=("backup")
    fi
    restic forget --quiet --prune --tag "$TAG" --group-by host,tags "${KEEP[@]}" || failed+=("forget")

    if ((${#failed[@]})); then
        log "FAILED: ${failed[*]}"
        exit 1
    fi
    log "done"
}

main
