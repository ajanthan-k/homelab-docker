# Homelab Docker

This repository contains the [Docker Compose files](stacks/) for some of my self-hosted apps.

[Renovate](https://github.com/renovatebot/renovate) checks for new Docker images and opens pull requests to update them.

[Doco CD](https://doco.cd/) checks `main` every five minutes and redeploys any stacks that have changed. It gets secrets from 1Password Connect.

[Add a service](docs/adding-a-service.md) · [Restore from backup](docs/recovery.md)
