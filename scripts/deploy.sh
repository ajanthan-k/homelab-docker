#!/usr/bin/env bash
# Pulls /docker from GitHub and redeploys stacks that changed since the last deploy.
#
#   deploy.sh              pull + deploy changed stacks (cron)
#   deploy.sh <name>...    deploy the named stacks now (no pull)
#
# stacks/<name>/: any change redeploys; secrets are decrypted first; a change
# under config/ also restarts the stack; a deleted stack is brought down.
# Legacy top-level folders: redeployed when their docker-compose.yml changes.

# Wrapped in { } so bash reads the whole script before running it,
# since the git merge below may update this file.
{
    set -uo pipefail
    ROOT=/docker
    LOG_FILE=/tmp/deploy.log
    STATE_FILE=$ROOT/.git/dccd-deployed   # last commit that was deployed

    log() { echo "$(date '+%F %T') - $*" | tee -a "$LOG_FILE"; }

    # Decrypt secrets.env → .env and *.sops.yaml → *.yaml inside a stack.
    decrypt() {
        local dir=$1 f
        (
            umask 077
            if [[ -f $dir/secrets.env ]]; then
                sops -d --output-type dotenv "$dir/secrets.env" > "$dir/.env.tmp" \
                    && mv "$dir/.env.tmp" "$dir/.env" || { rm -f "$dir/.env.tmp"; exit 1; }
            fi
            while IFS= read -r -d '' f; do
                sops -d "$f" > "${f%.sops.*}.yaml.tmp" \
                    && mv "${f%.sops.*}.yaml.tmp" "${f%.sops.*}.yaml" || { rm -f "${f%.sops.*}.yaml.tmp"; exit 1; }
            done < <(find "$dir" -path "$dir/data" -prune -o -name '*.sops.y*ml' -print0)
        )
    }

    deploy_stack() {   # deploy_stack <name> [restart]
        local name=$1 restart=${2:-} dir=$ROOT/stacks/$1
        log "Deploying $name"
        decrypt "$dir" || { log "ERROR: decrypt failed for $name"; return 1; }
        # Every service behind a profile (e.g. `stopped`): nothing to start.
        if [[ -z $(docker compose -f "$dir/compose.yml" -p "$name" config --services 2>/dev/null) ]]; then
            log "$name has no active services, skipping"
            return 0
        fi
        docker compose -f "$dir/compose.yml" -p "$name" up -d --quiet-pull --remove-orphans \
            || { log "ERROR: up failed for $name"; return 1; }
        if [[ $restart ]]; then
            docker compose -f "$dir/compose.yml" -p "$name" restart \
                || { log "ERROR: restart failed for $name"; return 1; }
        fi
    }

    cd "$ROOT" || exit 1
    exec 9>/tmp/deploy.lock
    flock -n 9 || { echo "another deploy is running"; exit 0; }

    # Manual mode: deploy the named stacks and stop.
    if (($#)); then
        ok=true
        for name in "$@"; do deploy_stack "$name" || ok=false; done
        $ok; exit
    fi

    # 1. Update the repo. Git refuses if a file edited locally also changed upstream.
    git fetch -q origin || { log "ERROR: fetch failed"; exit 1; }
    git merge -q --ff-only origin/main || { log "ERROR: fast-forward failed, see git status"; exit 1; }

    # 2. Work out what changed since the last deploy.
    current=$(git rev-parse HEAD)
    last=$(cat "$STATE_FILE" 2>/dev/null)
    git cat-file -e "$last^{commit}" 2>/dev/null || last=$current
    [[ $last == "$current" ]] && exit 0

    declare -A up=() restart=() down=()
    legacy=()
    while IFS=$'\t' read -r status path; do
        case $path in
            stacks/*/*)
                name=${path#stacks/}; name=${name%%/*}
                if [[ $path == "stacks/$name/compose.yml" && $status == D ]]; then
                    down[$name]=1
                else
                    up[$name]=1
                    [[ $path == stacks/$name/config/* ]] && restart[$name]=1
                fi
                ;;
            */docker-compose.y*ml)
                [[ $status != D ]] && legacy+=("$path")
                ;;
        esac
    done < <(git diff --name-status --no-renames "$last" "$current")

    # 3. Apply. Only record the deploy if everything succeeded, so failures retry next run.
    ok=true
    for name in "${!down[@]}"; do
        [[ -f stacks/$name/compose.yml ]] && continue   # recreated in the same range
        log "Stack $name removed from git, bringing it down (data left on disk)"
        docker compose -p "$name" down --remove-orphans || ok=false
    done
    for name in "${!up[@]}"; do
        [[ -f stacks/$name/compose.yml ]] || continue
        deploy_stack "$name" "${restart[$name]:-}" || ok=false
    done
    for file in "${legacy[@]}"; do
        log "Deploying legacy $file"
        docker compose -f "$file" up -d --quiet-pull || { log "ERROR: up failed for $file"; ok=false; }
    done

    if $ok; then
        echo "$current" > "$STATE_FILE"
        docker image prune -f >/dev/null
    fi
    $ok
    exit
}
