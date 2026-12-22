# Add a service

If the service belongs to an existing stack, add it to that stack’s Compose file and reuse its entry in [Doco CD](../.doco-cd.yml). For a new stack, use the same name throughout. This example uses `myapp`.

1. Create `stacks/myapp/compose.yml`. Pin the image version. Use `./config` for files you edit in Git and `/docker/stacks/myapp/data` for anything the app writes, including its own config. Doco CD checks out each revision in a different directory, so relative paths won't keep app data across deployments.
2. If the app needs secrets, create an item called `myapp` in the Docker vault in 1Password. Match each field label to the variable in Compose, for example `API_KEY: ${API_KEY:?required}`.
3. Append this to [.doco-cd.yml](../.doco-cd.yml). Omit the last two lines if the app has no secrets.

   ```yaml
   ---
   name: myapp
   working_dir: stacks/myapp
   external_secrets_paths:
     - path: op://Docker/myapp
   ```

4. For a web app, join the external `caddy_proxy` network and add a route to the [Caddyfile](../stacks/caddy/config/Caddyfile). Use the service name and internal port, for example `reverse_proxy myapp:8080`. You usually don't need to publish a host port.
5. Push to `main`. Doco CD checks every five minutes. To deploy straight away, run this on the server. It only sends a signal and doesn't stop the container.

   ```sh
   docker kill --signal=HUP delivery-doco-cd-1
   ```

   To check the deployment, run

   ```sh
   docker compose -f /docker/bootstrap/compose.yml logs --tail 50 doco-cd
   docker ps -a --filter label=com.docker.compose.project=myapp
   ```

The weekly backup covers the stack’s data directory. Check the [exclusions](../scripts/backup-excludes.txt) and arrange a separate backup for anything stored outside `/docker`.
