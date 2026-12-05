#!/usr/bin/env bash
# Nightly backup, run as root:
#   1. dump every running Postgres container into its stack folder
#   2. one restic snapshot of /docker (tag: docker) into the NAS repo
#   3. copy new snapshots to the offsite R2 repo, prune both
#
# Restore one stack:  restic restore latest --tag docker --include /docker/stacks/<name> --target /
# Other sources later get their own tag (e.g. nas:photos) in the same repos.
set -uo pipefail

ROOT=/docker
CONF=/root/.config/restic
export RESTIC_REPOSITORY=/mnt/storage/backups/restic
export RESTIC_PASSWORD_FILE=$CONF/password
R2_ENV=$CONF/r2.env            # RESTIC_R2_REPOSITORY, AWS_ACCESS_KEY_ID, AWS_SECRET_ACCESS_KEY
TAG=docker
KEEP=(--keep-daily 7 --keep-weekly 4 --keep-monthly 12)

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
    mountpoint -q /mnt/storage || { log "ERROR /mnt/storage not mounted"; exit 1; }

    dump_postgres

    if restic backup --quiet --host docker --tag "$TAG" \
        --exclude-file "$ROOT/scripts/backup-excludes.txt" --exclude-caches "$ROOT"; then
        log "backed up $ROOT"
    else
        failed+=("backup")
    fi
    restic forget --quiet --prune --tag "$TAG" --group-by host,tags "${KEEP[@]}" || failed+=("forget:nas")

    if [[ -f $R2_ENV ]]; then
        set -a; . "$R2_ENV"; set +a
        if restic -r "$RESTIC_R2_REPOSITORY" copy --quiet --tag "$TAG" \
            --from-repo "$RESTIC_REPOSITORY" --from-password-file "$RESTIC_PASSWORD_FILE"; then
            restic -r "$RESTIC_R2_REPOSITORY" forget --quiet --prune --tag "$TAG" --group-by host,tags "${KEEP[@]}" \
                || failed+=("forget:r2")
            log "copied to R2"
        else
            failed+=("copy:r2")
        fi
    else
        log "no $R2_ENV, skipping offsite copy"
    fi

    if ((${#failed[@]})); then
        log "FAILED: ${failed[*]}"
        exit 1
    fi
    log "done"
}

main
