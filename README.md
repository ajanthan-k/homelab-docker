# Homelab Docker

[Doco CD](https://doco.cd/) polls main every five minutes. Renovate proposes image updates. Only projects listed in [.doco-cd.yml](.doco-cd.yml) deploy automatically. Keep each project name stable. Actual Budget and Vaultwarden are parked, and Portainer is managed separately.

## Deployment

Add a Compose project under `stacks/<name>` and a matching deployment in the manifest. Use absolute paths under `/docker/stacks/<name>/data` for writable state, including application-managed config. Relative mounts point into revision-specific artifacts. Caddy watches a live copy of its config. OliveTin uses the host config directory to preserve local edits.

Use one 1Password item per secret-bearing stack in the Docker vault. Field labels match Compose variables. Connect reads the items over a private network. A field change can recreate containers on the next poll. Coordinate password changes with the service that owns the credential.

To poll immediately or inspect deployments, run

```sh
docker compose -f /docker/bootstrap/compose.yml kill -s HUP doco-cd
docker compose -f /docker/bootstrap/compose.yml logs --tail 100 doco-cd
```

Revert a bad config with a new Git commit. Reverting Git does not undo secret changes or database migrations. The host checkout is separate from Doco CD. Update it manually for bootstrap and backup script changes.

## Restore

1. Clone into `/docker`. Restore persistent state and host-managed config from Restic, mount the NAS, and ensure the external `caddy_proxy` network and host networking are ready.
2. Restore the Connect credentials JSON and read-only token from the recovery vault to `/etc/doco-cd/1password-credentials.json` and `/etc/doco-cd/connect-token`. Use a root-only parent directory, file mode 0400, UID 999 for the JSON and root for the token. Create `/var/lib/doco-cd/connect` with UID and GID 999 and mode 0700.
3. Start Connect with `docker compose -f bootstrap/compose.yml up -d op-connect-api op-connect-sync`. A fresh cache requires internet access. Check sync before starting Doco CD.
4. Restore the PostgreSQL dumps under each stack's `data/db-dump` before starting dependent applications. The dumps include roles and historical passwords. Reconcile those passwords with the current vault entries.
5. Run `docker compose -f bootstrap/compose.yml up -d` and check deployment logs and application health. Apply future bootstrap changes with the same command.

The weekly [backup](scripts/backup.sh) covers the host checkout and stack data with [exclusions](scripts/backup-excludes.txt). NAS contents and Connect credentials require separate recovery copies.
