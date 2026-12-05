#!/usr/bin/env bash
# Saves this host's master keys and local credentials into the 1Password
# "Homelab" vault. Run it yourself in an SSH terminal (it prompts for your
# 1Password sign-in). Safe to re-run: existing items are skipped.
#
#   scripts/save-to-1password.sh
set -euo pipefail

VAULT=${VAULT:-Homelab}
HOSTNAME_TAG=$(hostname)

# --- sign in ---------------------------------------------------------------
if [[ -z ${OP_SERVICE_ACCOUNT_TOKEN:-} ]] && ! op whoami >/dev/null 2>&1; then
    if [[ -z $(op account list 2>/dev/null) ]]; then
        echo "Adding your 1Password account to the CLI (one-time):"
        op account add --address my.1password.com
    fi
    eval "$(op signin)"
fi
op vault get "$VAULT" >/dev/null 2>&1 || op vault create "$VAULT" >/dev/null
echo "Using vault: $VAULT"

exists() { op item get "$1" --vault "$VAULT" >/dev/null 2>&1; }

# Create an item from JSON on stdin, so values never appear in `ps` output.
create() {   # create <title> <json>
    if exists "$1"; then echo "  skip  $1 (exists)"; return; fi
    op item create --vault "$VAULT" - <<<"$2" >/dev/null
    echo "  saved $1"
}


secret_note() {   # secret_note <title> <field label> <value> <notes>
    python3 - "$@" <<'PY'
import json, sys
title, label, value, notes = sys.argv[1:5]
print(json.dumps({
    "title": title, "category": "PASSWORD", "tags": ["homelab"],
    "fields": [
        {"id": "password", "type": "CONCEALED", "purpose": "PASSWORD", "label": label, "value": value},
        {"id": "notesPlain", "type": "STRING", "purpose": "NOTES", "label": "notesPlain", "value": notes},
    ],
}))
PY
}

login() {   # login <title> <username> <password> <url>
    python3 - "$@" <<'PY'
import json, sys
title, user, pw, url = sys.argv[1:5]
print(json.dumps({
    "title": title, "category": "LOGIN", "tags": ["homelab"],
    "urls": [{"href": url, "primary": True}],
    "fields": [
        {"id": "username", "type": "STRING", "purpose": "USERNAME", "label": "username", "value": user},
        {"id": "password", "type": "CONCEALED", "purpose": "PASSWORD", "label": "password", "value": pw},
    ],
}))
PY
}

# --- master keys -------------------------------------------------------------
echo "Master keys:"
create "SOPS age key ($HOSTNAME_TAG)" "$(secret_note "SOPS age key ($HOSTNAME_TAG)" "age key" \
    "$(cat ~/.config/sops/age/keys.txt)" \
    "Decrypts stacks/*/secrets.env. Restore to ~/.config/sops/age/keys.txt and /root/.config/sops/age/keys.txt (chmod 600).")"

create "restic repository password" "$(secret_note "restic repository password" "password" \
    "$(sudo cat /root/.config/restic/password)" \
    "NAS repo /mnt/storage/backups/restic and the R2 repo. Restore to /root/.config/restic/password (chmod 600).")"

if sudo test -f /docker/stacks/olivetin/data/ssh/id_rsa; then
    create "OliveTin SSH key" "$(secret_note "OliveTin SSH key" "private key" \
        "$(sudo cat /docker/stacks/olivetin/data/ssh/id_rsa)" \
        "Public key: $(sudo cat /docker/stacks/olivetin/data/ssh/id_rsa.pub). Lives in stacks/olivetin/data/ssh; authorised for ajanthan@host.")"
fi

# --- local credential files ---------------------------------------------------
echo "Service logins:"
for pair in "music-assistant|https://music-assistant.internal.ajanthank.com" \
            "navidrome|https://navidrome.internal.ajanthank.com"; do
    name=${pair%%|*}; url=${pair#*|}
    for f in /docker/stacks/$name/credentials.local.json /docker/$name/credentials.local.json; do
        [[ -f $f ]] || continue
        u=$(python3 -c 'import json,sys;print(json.load(open(sys.argv[1]))["username"])' "$f")
        p=$(python3 -c 'import json,sys;print(json.load(open(sys.argv[1]))["password"])' "$f")
        create "$name" "$(login "$name" "$u" "$p" "$url")"
        break
    done
done

echo "Done. Check the $VAULT vault, then tell Claude so it can delete the credentials.local.json files."
