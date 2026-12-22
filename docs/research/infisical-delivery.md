# How a self-hosted Infisical hands secrets to separate Compose projects

Ticket: [#4](https://github.com/Abdullah0297445/wakeel/issues/4).

Infisical runs in its own Compose project. Each app runs in its own project. This note lists the ways Infisical's own tools can get an app's secrets into its containers, with no script of ours. Docker is the only thing installed, so the Infisical CLI runs as a container.

Sources were read on 2026-12-20. Infisical CLI source is at commit `02f46ba` (v0.46.3). Infisical server and docs source is at commit `45ae2a8`. The live docs pages match that source.

## Short answer

- `infisical run` cannot wrap `docker compose`. The CLI image has no Docker CLI. Infisical's own Docker page instead bakes the CLI into each app image, which means building our own images.
- `infisical export` run as a container can write a whole `.env` just before `docker compose up -d`. This works with upstream images and stock commands. A `--template` makes the file read back exactly in Compose, for any value.
- The Infisical Agent can write the same `.env` files on a timer. But Compose reads values only at `up`, and the Agent cannot run `up`. So the timer buys nothing.
- Compose `env_file:` and `secrets:` are not delivery paths by themselves. They are ways a container reads a file someone else wrote.
- Recommendation: `infisical export --template` as a one-off container, then `docker compose up -d`. Log in with a machine identity using Universal Auth.

## What Compose does with values

These facts shape every way below. Each one was checked with Docker Compose v5.6.0 unless a source is given.

- `${VAR}` in `compose.yml` reads the shell, then `--env-file`, then `.env` in the project folder ([interpolation](https://docs.docker.com/compose/how-tos/environment-variables/variable-interpolation/)).
- `env_file:` sets container variables only. Its values never fill `${VAR}` in `compose.yml` (checked).
- Every Compose command loads the whole file. With `${VAR:?}` and no value, `config`, `ps` and `down` all fail with "required variable … is missing a value" (checked). So deleting `.env` after `up` breaks every later command.
- `--env-file` cannot read from a pipe. Both `--env-file <(…)` and `--env-file /dev/stdin` left the value missing (checked).
- A changed value changes the service's config hash (`docker compose config --hash`, checked). So `docker compose up -d` recreates only the services whose values changed ([compose up](https://docs.docker.com/reference/cli/docker/compose/up/)).
- In `.env`, a single-quoted value is taken literally, and a raw newline inside it works. A `'` inside it makes Compose refuse the whole file: "unexpected character" (checked).
- In `.env`, a double-quoted value reads `\\`, `\"`, `\n` and `$$` back as `\`, `"`, a newline and `$` (checked with `docker compose config --environment`).
- `docker inspect` prints every environment value of a container. So any way that ends in environment variables leaves the values readable by anyone who can run `docker`.

## The ways

### 1. `infisical run` wrapping `docker compose`

Infisical's CLI can start a command with secrets in its environment: `infisical secrets-manager run -- <command>`. The short name is `infisical sm run`. The old `infisical run` still works but is hidden from help ([`packages/cmd/sm.go`](https://github.com/Infisical/cli/blob/main/packages/cmd/sm.go)).

- **Why it does not fit.** The `infisical/cli` image is Alpine with tini and the `infisical` binary. It has BusyBox `sh` and `wget`, and no Docker CLI or Compose plugin ([`docker/alpine`](https://github.com/Infisical/cli/blob/main/docker/alpine)). So `run -- docker compose up` has nothing to run.
- **What Infisical documents instead.** Its Docker page installs the CLI in each app image and sets `CMD ["infisical","sm","run",…,"--","npm","start"]` ([Docker](https://infisical.com/docs/integrations/platforms/docker)). Every app would need an image of our own. No page runs `infisical run -- docker compose up`.
- **What a person runs:** not workable with upstream images.
- **Plain text on disk:** none from Infisical. The values still sit in each container's config, as for every environment variable.
- **When a secret changes:** `--watch` polls every 10 seconds and restarts the child process. The docs call it "intended for local development" ([CLI reference](https://infisical.com/docs/cli/reference)). It does not renew an expired token.
- **Login:** `run` does not log in by itself. It needs an access token in `--token` or `INFISICAL_TOKEN`, made first by `infisical login` ([`packages/util/helper.go`](https://github.com/Infisical/cli/blob/main/packages/util/helper.go)).

### 2. `infisical export` to `.env`, then `docker compose up -d`

The CLI prints a project's secrets as a file: `infisical secrets-manager secrets export`. The old `infisical export` still works. It writes to stdout, or to `--output-file` ([`packages/cmd/export.go`](https://github.com/Infisical/cli/blob/main/packages/cmd/export.go)).

Two output shapes matter:

| Shape | What it writes | Reads back in Compose |
|---|---|---|
| `--format=dotenv` | `KEY='value'`, no escaping | Every value, except one holding `'`. Such a value makes Compose refuse the whole file. |
| `--template <file>` | Whatever the template writes | Every value, when the template writes double quotes and escapes `\`, `"`, `$` and newlines. |

A template is Go `text/template` with Sprig functions, minus `env` and `expandenv`. Infisical adds `listSecrets`, `listSecretsByProjectSlug`, `getSecretByName` and `dynamicSecret` ([agent templates](https://infisical.com/docs/integrations/platforms/infisical-agent#available-secret-template-functions), [`packages/templates/templates.go`](https://github.com/Infisical/cli/blob/main/packages/templates/templates.go)). With `--template`, every other `export` flag except `--token` is ignored, and the result goes to stdout only. So the template names its own project, environment and folder.

A template for one app could read:

```
{{ range listSecretsByProjectSlug "outline" "prod" "/" -}}
{{ .Key }}="{{ .Value | replace "\\" "\\\\" | replace "\"" "\\\"" | replace "$" "$$" | replace "\n" "\\n" }}"
{{ end -}}
```

The escaping was checked against Compose. The template itself was not run, because Docker was not running during this research.

- **What a person runs,** from the repo root, with Universal Auth:

  ```sh
  docker run --rm -e INFISICAL_DOMAIN -e INFISICAL_UNIVERSAL_AUTH_CLIENT_ID -e INFISICAL_UNIVERSAL_AUTH_CLIENT_SECRET \
    -v "$PWD/outline/env.tmpl:/env.tmpl:ro" --entrypoint sh infisical/cli:0.46.3 \
    -c 'set -e; INFISICAL_TOKEN="$(infisical login --method=universal-auth --plain --silent)"; export INFISICAL_TOKEN; exec infisical secrets-manager secrets export --template /env.tmpl' \
    > outline/.env
  docker compose -f outline/compose.yml up -d
  ```

  The `sh -c` line is Infisical's own pattern for logging in and then running one command ([Docker](https://infisical.com/docs/integrations/platforms/docker)). With Token Auth the first command shrinks to `docker run --rm -e INFISICAL_DOMAIN -e INFISICAL_TOKEN … infisical/cli:0.46.3 secrets-manager secrets export --template /env.tmpl`.
  The same command can live as a service in the Infisical project, with Infisical's own `.env` passing the login. Then it reaches Infisical over that project's network, and a person types `docker compose run` instead of `docker run`. Where it lives is ticket [#8](https://github.com/Abdullah0297445/wakeel/issues/8).
- **Plain text on disk:** `outline/.env`, gitignored, with the file mode the shell's umask gives (usually `0644`). `--output-file` writes `0644` in place.
- **When a secret changes:** nothing happens until a person runs both commands again. Then `up -d` recreates only the services whose values changed.
- **Login:** a machine identity. Universal Auth needs a client ID and secret. Token Auth needs one access token. Neither can be kept in Infisical, since it opens Infisical. See [Which login](#which-login).
- **Cost:** the redirect empties `outline/.env` before the export runs. If the export fails, Compose commands for that app fail on missing values until the next good export.

### 3. The Infisical Agent

`infisical agent --config <file>` logs in, renders templates to files, and re-renders them on a timer ([Infisical Agent](https://infisical.com/docs/integrations/platforms/infisical-agent), [`packages/cmd/agent.go`](https://github.com/Infisical/cli/blob/main/packages/cmd/agent.go)). It runs in the same `infisical/cli` image.

- **How it works.** Each template has a `destination-path` and a `polling-interval`, default `5m`. It writes the file only when the secrets changed. `execute.command` runs after a re-render, not after the first one.
- **What a person runs:** `docker compose up -d` in the Infisical project, with an `agent` service that mounts every app folder. Then `docker compose up -d` in each app.
- **Plain text on disk:** each app's `.env`, written in place with `os.Create`, mode `0644` under the default umask. It has no temp file and no rename, so a reader can see a half-written file. If a token sink is set, the access token is also written in plain text, `0644`.
- **When a secret changes:** the file changes within the polling interval. The running containers do not, because Compose reads values only at `up`. `execute.command` could run `docker compose up -d`, but the image has no Docker CLI.
- **Login:** Universal Auth only, among the methods that fit here. The client ID and secret are file paths in the config. `remove_client_secret_on_read: true` deletes the secret file after reading, so a restarted Agent cannot log in again. The Agent has no Token Auth.
- **One-shot use.** `exit-after-auth: true` renders every template once and exits. That turns the Agent into a renderer for all apps at once. It is the same idea as way 2, with Universal Auth built in and no shell redirect. But Infisical documents this only for an ECS sidecar ([ECS with Agent](https://infisical.com/docs/integrations/platforms/ecs-with-agent)), and one container then mounts every app folder.

### 4. Compose `env_file:`

`env_file:` loads `KEY=value` lines into a container ([container spec](https://docs.docker.com/reference/compose-file/container-spec/#env_file)). It takes `path`, `required` (default `true`) and `format: raw`.

- **Role here:** a reader for a file made by way 2 or 3. It is not a path from Infisical.
- **What it would change:** `compose.yml` would drop `${VAR:?}` for secrets, and the file would carry the app's own variable names. Values built from a password, such as `DATABASE_URL`, would be built in Infisical with a secret reference like `${POSTGRES_PASSWORD}`. Export expands references by default (`--expand`, [secret references](https://infisical.com/docs/documentation/platform/secret-reference)).
- **Cost:** the Redis services in this repo take their password in `command:`, which needs `${VAR}`. A file cannot reach `command:` without a shell wrapper. And a missing value no longer fails loudly at load.
- **What a person runs, plain text, changes, login:** as in way 2 or 3.

### 5. Compose `secrets:`

A secret comes from a `file:` or from an `environment:` variable. Compose mounts it read-only at `/run/secrets/<name>`, mode `0444` by default. For a `file:` source it is a bind mount, and `uid`, `gid` and `mode` are ignored ([container spec](https://docs.docker.com/reference/compose-file/container-spec/#secrets), [top-level secrets](https://docs.docker.com/reference/compose-file/secrets/)).

- **Role here:** a reader again. A `file:` source needs one file per secret, made by way 2 (one `getSecretByName` template per secret) or way 3. An `environment:` source needs the value in Compose's own environment, which means way 1 or a `.env` anyway.
- **Who can use it:** only images that read a secret from a file. The Postgres image reads `POSTGRES_PASSWORD_FILE`. n8n reads a `_FILE` suffix on most variables ([n8n](https://docs.n8n.io/hosting/configuration/configuration-methods/)). This repo's Redis cannot.
- **What it buys:** the value is not in the container's environment, so `docker inspect` does not show it.
- **Plain text on disk:** one file per secret, plus the copy under `/run/secrets` in the container.
- **When a secret changes:** the Agent writes in place, so a bind-mounted file shows the new value at once. Most apps read it only at start.
- **Login:** as in way 2 or 3.

### The four points side by side

| Way | A person runs | Plain text on disk | A secret changes | Login, and where it is kept |
|---|---|---|---|---|
| 1. `run` wraps Compose | Not workable with upstream images | None from Infisical | `--watch` restarts the child | Access token from `login`, kept with whoever runs it |
| 2. `export` then `up` | `docker run … export > app/.env`, then `docker compose up -d` | `app/.env`, gitignored | Nothing until both commands run again | Universal Auth or Token Auth, kept outside Infisical |
| 3. Agent on a timer | `up` for the Agent, then `up` for each app | `app/.env`, plus a token sink if set | File updates, containers do not | Universal Auth, as files the Agent container mounts |
| 4. `env_file:` | As in 2 or 3 | As in 2 or 3 | As in 2 or 3 | As in 2 or 3 |
| 5. `secrets:` | As in 2 or 3 | One file per secret | File updates, the app reads it at start | As in 2 or 3 |

Infisical ships nothing else that delivers to Docker. Its Secret Syncs push to cloud stores, Portainer and Coolify, not to a file or to Docker ([secret syncs](https://infisical.com/docs/integrations/secret-syncs/overview)). Agent Vault and Airlock put credentials into outgoing requests, not into containers. The Infisical Proxy only caches calls to Infisical's API.

## Which login

For plain Docker with no cloud and no identity provider, two machine-identity methods fit. A person's own login also works.

| | Universal Auth | Token Auth | A person's own login |
|---|---|---|---|
| What is kept | Client ID and client secret. The server keeps only a hash of the secret. | The access token itself | A session in `~/.infisical` and `~/infisical-keyring` in the CLI container, so two volumes |
| How long it lasts | Client secret never expires by default. Each run trades it for an access token. | Access token: 30 days by default, then a person makes a new one | Server's `JWT_AUTH_LIFETIME`, default 10 days. The CLI never renews it. |
| Commands | `login`, then `export`, in one `sh -c` | `export` alone | `login -i` once, then `export` |
| Agent support | Yes | No | No |
| Wrong guesses | Locked out for 5 minutes after 3 failures in 30 seconds | No lockout | The account's own sign-in rules |

Sources: [Universal Auth](https://infisical.com/docs/documentation/platform/identities/universal-auth), [Token Auth](https://infisical.com/docs/documentation/platform/identities/token-auth), [CLI login](https://infisical.com/docs/cli/reference), [`packages/util/credentials.go`](https://github.com/Infisical/cli/blob/main/packages/util/credentials.go). The docs pages also say the default token TTL is `7200` seconds. The server code says 30 days.

Universal Auth fits best. Its upstream defaults need no renewal by hand, and the Agent supports it too. Its client ID and secret cannot live in Infisical, so they sit with the keys Infisical itself needs.

Scope of one identity: on a free self-hosted Infisical, roles cover a whole project. Custom roles and folder-level access need a licence. So to let a login read only one app's secrets, each app needs its own Infisical project ([roles](https://infisical.com/docs/documentation/platform/access-controls/role-based-access-controls), [folder access](https://infisical.com/docs/documentation/platform/access-controls/folder-rbac)).

## What Infisical needs to run

Sources: [requirements](https://infisical.com/docs/self-hosting/configuration/requirements), [environment variables](https://infisical.com/docs/self-hosting/configuration/envars), [Docker Compose](https://infisical.com/docs/self-hosting/deployment-options/docker-compose), [`docker-compose.prod.yml`](https://github.com/Infisical/infisical/blob/main/docker-compose.prod.yml), [`Dockerfile.standalone-infisical`](https://github.com/Infisical/infisical/blob/main/Dockerfile.standalone-infisical).

- **Server image:** `infisical/infisical:v0.167.29`, the latest stable release, from 2026-12-17. Tags are `vX.Y.Z`. The old `-postgres` tags stopped in August 2025.
- **CLI image:** `infisical/cli:0.46.3`, from 2026-12-19. Tags have no `v`.
- **Start:** database migrations run by themselves when the server starts. No separate service is needed.
- **Port and health:** it listens on `8080`. `GET /api/status` is the health endpoint. The image has `wget` and `curl`.
- **Postgres:** "supports version 14 and later", tested most with 16. The user needs every right on its database, including making schemas.
- **Redis:** required. Version 6.2 or later, up to 8. The eviction policy must be `noeviction`. Persistence (AOF or RDB) must be on. This repo's Redis services already run that way.
- **Required settings:**

  | Setting | What it is | How to make it |
  |---|---|---|
  | `ENCRYPTION_KEY` | The key that unlocks every secret | `openssl rand -base64 32` (needs v0.167.18 or later) |
  | `AUTH_SECRET` | Signs every login token | `openssl rand -base64 32` |
  | `DB_CONNECTION_URI` | `postgres://user:password@name:5432/db` | Use a hex password (`openssl rand -hex 32`); a `/` breaks the URI |
  | `REDIS_URL` | `redis://:password@name:6379` | Any password |
  | `SITE_URL` | The address people open, with `https://` | Written by hand |

- **Useful optional settings:** `HTTPS_ENABLED=true` when people reach it over HTTPS, `SMTP_*` for email, `TELEMETRY_ENABLED=false` to stop telemetry, `INSTANCE_SETUP_TOKEN` to guard the first signup.
- **Losing `ENCRYPTION_KEY`:** "you can't decrypt secrets, even from a restored database." It can be rotated from the Server Console. Losing `AUTH_SECRET` signs everyone out and voids every access token, but loses no data (read from the code; the docs say nothing).
- **First admin:** the first person to sign up in the web UI becomes the admin. Or `infisical bootstrap` makes the admin, an organization and an admin machine identity once, and prints its token ([automated bootstrapping](https://infisical.com/docs/self-hosting/guides/automated-bootstrapping)). That token is "a root credential", so it should not be the one that reads app secrets.

These settings cannot come from Infisical, since Infisical needs them to start. They stay outside it, with the login that reads app secrets.

## Recommendation

Run `infisical export --template` as a one-off container just before `docker compose up -d`, for each app. Compose reads values only at `up`, so rendering at that moment keeps the file and the running containers in step. It works with upstream images, and the template reads back any value exactly.

Log in with a machine identity using Universal Auth. Its client secret does not expire by default, so no one renews it by hand.

The rendered `.env` is a file nobody edits. No secret is managed by hand except the few Infisical needs to start, and the login that reads from it.

## Open for ticket #8

- Where the export command lives: a `docker run` line in the README, or a service in the Infisical project.
- Where the Universal Auth client ID and secret are kept, next to Infisical's own settings.
- One Infisical project per app, or one project with a folder per app.
- Whether non-secret values, such as hostnames and time zone, also come from Infisical.
