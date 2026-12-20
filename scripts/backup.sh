#!/usr/bin/env bash
# Weekly, as root. Restore a stack: restic restore latest --tag docker --include /docker/stacks/<name> --target /
set -uo pipefail
umask 077

ROOT=/docker
CONF=/root/.config/restic
export RESTIC_PASSWORD_FILE=$CONF/password
set -a; . "$CONF/r2.env"; set +a
export RESTIC_REPOSITORY=$RESTIC_R2_REPOSITORY
TAG=docker
KEEP=(--keep-weekly 4 --keep-monthly 3)

failed=()
log() { printf '%s %s\n' "$(date '+%F %T')" "$*"; }

dump_postgres() {
    local c project dir user out
    for c in $(docker ps --filter status=running --format '{{.Names}} {{.Image}}' | awk '$2 ~ /postgres|postgis/ {print $1}'); do
        project=$(docker inspect -f '{{index .Config.Labels "com.docker.compose.project"}}' "$c")
        dir="$ROOT/stacks/$project"
        [[ -n $project && -d $dir/data ]] || { failed+=("dump:$c"); log "ERROR no data directory for $c"; continue; }
        user=$(docker exec "$c" sh -c 'echo "${POSTGRES_USER:-postgres}"')
        out=$dir/data/db-dump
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

    local archive=$ROOT/stacks/pocket-id/data/export.zip
    if docker exec pocket-id /app/pocket-id export --path - > "$archive.tmp" &&
        unzip -tq "$archive.tmp" >/dev/null &&
        mv "$archive.tmp" "$archive"; then
        log "exported pocket-id"
    else
        rm -f "$archive.tmp"
        failed+=("export:pocket-id")
        log "ERROR exporting pocket-id"
    fi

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
