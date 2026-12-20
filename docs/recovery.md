# Restore from backup

The [backup script](../scripts/backup.sh) saves `/docker` to R2 every Sunday at 03:30. Check the [exclusions](../scripts/backup-excludes.txt) first. NAS files need their own backup.

## Restore one stack

Run as root. Replace `myapp` with the stack name and `latest` with a snapshot ID if you need an older backup.

```sh
export RESTIC_PASSWORD_FILE=/root/.config/restic/password
set -a
. /root/.config/restic/r2.env
set +a
export RESTIC_REPOSITORY="$RESTIC_R2_REPOSITORY"
restic snapshots --tag docker
restore_dir=$(mktemp -d)
restic restore latest --tag docker --include /docker/stacks/myapp --target "$restore_dir"
```

Check `$restore_dir/docker/stacks/myapp`. Stop Doco CD and the affected stack, move the old data aside and copy back what you need with `cp -a` to preserve permissions.

**PostgreSQL** backups are SQL dumps in `data/db-dump/`. Start the database alone with an empty data directory. Pipe the dump through `gzip -dc` into `psql` as the database admin. Check for errors and reconcile any restored passwords with 1Password.

**Pocket ID** needs the original `ENCRYPTION_KEY` from 1Password. The weekly backup includes `data/export.zip` for [Pocket ID’s import command](https://pocket-id.org/docs/setup/backups). Recreate `data/cache` and make sure both it and `data/pocket-id` are writable by UID 1000.

Restart the stack and Doco CD. Check the app can read its data before deleting the old copy.

## Rebuild the server

1. Install Docker, Compose and Restic. Clone this repo into `/docker`, mount the NAS and restore the host’s network settings. Recreate the proxy network with `docker network create --subnet 172.22.0.0/16 --gateway 172.22.0.1 caddy_proxy`.
2. Restore the Restic password and R2 credentials under `/root/.config/restic/`. Run the commands above without `--include /docker/stacks/myapp`. Copy back each stack’s data and any host-managed config. Restore databases before starting the apps.
3. Restore the Connect credentials from the Homelab vault. Keep `/etc/doco-cd` root-only. Save the JSON as `/etc/doco-cd/1password-credentials.json` owned by UID 999 and the read-only token as `/etc/doco-cd/connect-token` owned by root. Set both files to mode `0400`.
4. Start Connect first. A fresh cache needs internet access. Check the sync logs before starting Doco CD, which deploys everything listed in [the manifest](../.doco-cd.yml).

   ```sh
   cd /docker
   install -d -m 700 -o 999 -g 999 /var/lib/doco-cd/connect
   docker compose -f bootstrap/compose.yml up -d op-connect-api op-connect-sync
   docker compose -f bootstrap/compose.yml logs --tail 30 op-connect-sync
   docker compose -f bootstrap/compose.yml up -d
   docker compose -f bootstrap/compose.yml logs -f doco-cd
   ```

5. Check the apps and run `/docker/scripts/backup.sh` as root. Restore the weekly job in `/etc/cron.d/homelab-backup` with `30 3 * * 0 root /docker/scripts/backup.sh >> /var/log/homelab-backup.log 2>&1`.
