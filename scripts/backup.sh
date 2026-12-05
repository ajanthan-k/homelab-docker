#!/usr/bin/env bash
# Nightly backup: Postgres dumps, then one restic snapshot per stack (NAS repo),
# then copy to the offsite R2 repo. Runs as root.
#
#   backup.sh            back up every stack
#   backup.sh immich     back up only the named stacks
set -uo pipefail

ROOT=/docker
CONF=/root/.config/restic
export RESTIC_REPOSITORY=/mnt/storage/backups/restic
export RESTIC_PASSWORD_FILE=$CONF/password
R2_ENV=$CONF/r2.env            # RESTIC_R2_REPOSITORY, AWS_ACCESS_KEY_ID, AWS_SECRET_ACCESS_KEY
HOST=docker
KEEP=(--keep-daily 7 --keep-weekly 4 --keep-monthly 12)

failed=()
log() { printf '%s %s\n' "$(date '+%F %T')" "$*"; }

# Stack folders. Until Phase 4 is done, legacy top-level folders count as stacks too.
stack_dirs() {
    local d
    for d in "$ROOT"/stacks/*/ "$ROOT"/*/; do
        d=${d%/}
        case ${d##*/} in stacks|scripts) continue ;; esac
        [[ -d $d ]] && echo "$d"
    done
}

dump_dir() {
    [[ $1 == "$ROOT"/stacks/* ]] && echo "$1/data/db-dump" || echo "$1/db-dump"
}

# 1. Dump every running Postgres container into its stack's dump folder.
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
            log "dumped $c → $out/$c.sql.gz"
        else
            rm -f "$out/$c.sql.gz.tmp"
            failed+=("dump:$c")
            log "ERROR dump $c failed"
        fi
    done
}

# 2. One snapshot per stack, tagged stack:<name>.
backup_stack() {
    local dir=$1 name=${1##*/}
    if restic backup --quiet --host "$HOST" --tag stack --tag "stack:$name" \
        --exclude-file "$ROOT/scripts/backup-excludes.txt" --exclude-caches "$dir"; then
        log "backed up $name"
    else
        failed+=("backup:$name")
        log "ERROR backup $name failed"
    fi
}

backup_repo_files() {
    local files=()
    for f in "$ROOT"/scripts "$ROOT"/.sops.yaml "$ROOT"/.gitignore "$ROOT"/*.md "$ROOT"/*.sh "$ROOT"/renovate.json*; do
        [[ -e $f ]] && files+=("$f")
    done
    restic backup --quiet --host "$HOST" --tag repo "${files[@]}" || failed+=("backup:repo")
}

main() {
    [[ $EUID -eq 0 ]] || { echo "run as root" >&2; exit 1; }
    mountpoint -q /mnt/storage || { log "ERROR /mnt/storage not mounted"; exit 1; }

    local dirs
    if (($#)); then
        dirs=()
        for n in "$@"; do
            for d in "$ROOT/stacks/$n" "$ROOT/$n"; do [[ -d $d ]] && { dirs+=("$d"); break; }; done
        done
    else
        mapfile -t dirs < <(stack_dirs)
    fi

    dump_postgres
    for d in "${dirs[@]}"; do backup_stack "$d"; done
    (($#)) || backup_repo_files

    restic forget --quiet --prune --group-by host,tags "${KEEP[@]}" || failed+=("forget:nas")

    if [[ -f $R2_ENV ]]; then
        # shellcheck disable=SC1090
        set -a; . "$R2_ENV"; set +a
        if restic -r "$RESTIC_R2_REPOSITORY" copy --quiet \
            --from-repo "$RESTIC_REPOSITORY" --from-password-file "$RESTIC_PASSWORD_FILE"; then
            restic -r "$RESTIC_R2_REPOSITORY" forget --quiet --prune --group-by host,tags "${KEEP[@]}" \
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

main "$@"
