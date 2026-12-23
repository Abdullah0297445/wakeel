# Wakeel

A business stack you own, rent free, with AI at the centre.

*Wakeel* (وکیل) is the Urdu and Arabic word for an agent: one who runs affairs on the owner's
behalf and never owns them. This repo runs the tools a small business operates on (tasks, docs,
clients, automation and reporting), with no seat fees and no feature held behind a paid plan.
Claude sits at the centre and works in every one of them through MCP and their APIs; the tools
hold the record, Claude does the thinking.

## What runs

| Product | Its job | Hostname | Version | Licence | Folder |
|---|---|---|---|---|---|
| [Traefik](https://traefik.io) | HTTPS for every hostname, and a dashboard of its routes | `proxy.` | v3.8.3 | MIT | [traefik/](traefik/) |
| [Kaneo](https://kaneo.app) | Tasks, boards, custom fields, Gantt, time logs | `tasks.` | 2.53.0 | MIT | [kaneo/](kaneo/) |
| [Outline](https://www.getoutline.com) | Docs, SOPs, handbooks | `docs.` | 1.13.0 | BSL 1.1 | [outline/](outline/) |
| [Twenty](https://twenty.com) | Clients, leads, deals | `crm.` | v2.74.0 | AGPL-3.0 | [twenty/](twenty/) |
| [n8n](https://n8n.io) | Automation, forms, the glue between the rest | `flows.` | 3.6.8 | Sustainable Use | [n8n/](n8n/) |
| [Metabase](https://www.metabase.com) | Reports, capacity and workload, read from every product | `data.` | v0.66.2 | AGPL-3.0 | [metabase/](metabase/) |
| [ActivityWatch](https://activitywatch.net) | Automatic time capture, on each person's own laptop | none | 0.14.4 | MPL-2.0 | [activitywatch/](activitywatch/) |
| [resticprofile](https://creativeprojects.github.io/resticprofile/) | Sends every product's backups to an S3 bucket, encrypted with restic | none | 0.35.0 | GPL-3.0 | [backup/](backup/) |

Versions are the newest stable releases as of 2026-12-19. Every product runs Postgres 18.

Hostnames are named by the job, not the tool, so a tool can be replaced without breaking a link.
Mail, calendar, calls and files stay with the provider you already use. They and Claude are not run
here.

## The shape

```mermaid
flowchart LR
  subgraph wakeel["Wakeel: one compose project per folder"]
    proxy["traefik"]
    kaneo["kaneo + postgres + dump"]
    outline["outline + postgres + redis + dump"]
    twenty["twenty + worker + postgres + redis + dump"]
    n8n["n8n + runners + postgres + dump"]
    metabase["metabase + postgres + dump"]
    backup["backup"]
  end
  bucket[("S3 bucket, restic repository")]
  proxy -- wakeel_proxy --> kaneo & outline & twenty & n8n & metabase
  kaneo & outline & twenty & n8n -. "wakeel_data, read only" .-> metabase
  kaneo & outline & twenty & n8n & metabase -- "dumps and files" --> backup
  backup --> bucket
```

Three rules hold it together:

- **Every product is its own compose project, with its own Postgres** (and Redis, if it needs
  one). `cd kaneo && docker compose up -d` works with nothing else running.
- **Products meet only at three points**: `wakeel_proxy`, where traefik reaches them;
  `wakeel_data`, where Metabase reads them as a read-only login; and the volumes `backup/` lists,
  which it sends to the bucket. Each project declares the networks and volumes by name, so
  whichever starts first makes them.
- **Only traefik publishes ports**, 80 and 443. Every hostname comes through it, with TLS.

## Before you start

- Docker Engine with the compose plugin.
- Ports 80 and 443 open to the internet, for traefik.
- A DNS record for each hostname you switch on.
- **Each domain as a Route53 hosted zone**, and an AWS access key that can change its records.
  Traefik proves each hostname there to Let's Encrypt.
- For backups: an S3 bucket and an access key for it, as [Backups](#backups) sets out.

## Running it

1. Clone the repo.
2. **Switch a product on by writing its `.env`**: `cp kaneo/.env.example kaneo/.env`, then fill it
   in. Make each secret with `openssl rand -hex 32`. A folder with no `.env` stays off.
   - Each product's `_CERTIFICATE` names the certificate its hostname is served with:
     `*.example.com` shares one with every hostname under that domain, and the hostname itself
     gets one of its own.
   - Traefik's dashboard login is the line `docker run --rm httpd:2.4-alpine htpasswd -nbB admin
     <password>` prints, in `TRAEFIK_DASHBOARD_USERS` between single quotes.
   - Leave `KANEO_PROXY_SUBNET` empty for `bin/up`, which looks it up. If you start Kaneo without
     `bin/up`, set it to the subnet `docker network inspect wakeel_proxy` shows, or Kaneo records
     traefik's address as every visitor's.
3. `bin/up` starts every product that has a `.env`, traefik first. `bin/up kaneo outline` starts
   only those; Kaneo needs traefik to have started once.
4. **Sign in to each product the moment it is healthy.** Until the first account exists, whoever
   reaches the hostname first becomes its admin.
5. `docker compose ps`, in a product's folder, shows its containers and their health.

## Claude at the centre

Every product the team works in speaks MCP, so Claude reads and writes it directly, as the person
using it:

| Product | MCP endpoint | Sign-in |
|---|---|---|
| Kaneo | `https://tasks.example.com/api/mcp` | OAuth, per person |
| Outline | `https://docs.example.com/mcp` | OAuth per person, or an API key |
| Twenty | `https://crm.example.com/mcp` | OAuth per person, or an API key |
| n8n | `https://flows.example.com/mcp-server/http` | OAuth per person, or an API key |
| Metabase | `https://data.example.com/api/metabase-mcp` | OAuth, per person |
| ActivityWatch | a local MCP server on each laptop | none: it never leaves the laptop |

n8n's is off until an owner or admin turns it on, at **Instance settings > Instance-level MCP**. Then
enable each workflow that Claude may run or edit.

Claude on the web connects from Anthropic's cloud, so these hostnames must be reachable from the
internet.

## Before going live

The products run as they are, but a few choices are the owner's:

- **Keep a copy of every `.env` somewhere safe.** Wakeel has no secrets manager. A rebuild needs
  each product's Postgres password, and every encryption key (`OUTLINE_SECRET_KEY`,
  `TWENTY_ENCRYPTION_KEY`, `N8N_ENCRYPTION_KEY`, `METABASE_ENCRYPTION_SECRET_KEY`,
  `KANEO_NOTIFICATION_KEY`) is a one-way door: lose it and what it encrypted is gone.
- **Email.** Every product signs in to SMTP with a username and password, so check that
  your provider allows it. Microsoft 365, for one, is switching it off by default for existing
  tenants from the end of 2026, and needs a relay connector instead. Outline and Kaneo sign people
  in without email.
- **Kaneo keeps attachments only in an S3 bucket**, never on a volume. Until `KANEO_S3_*` is set
  nobody can attach a file, and wakeel does not back that bucket up.
- **Twenty's workspace invite link is on by default.** Turn it off once the team is in.
- **Microsoft sign-in, if you use it.** Outline uses a single-tenant Entra app, Twenty needs a
  multitenant one, and Kaneo reaches Entra through its custom OpenID Connect slot. Each client
  secret expires: put its date in a calendar.
- **A `TZ` exported in your shell beats the one in `.env`**, as compose always does. Run `bin/up`
  from a shell without it, or set it to what you mean.

## Backups

- **At 00:00 UTC**, each product's `dump` container writes its whole Postgres server, logins
  included, into the product's `dumps` volume.
- **At 01:00 UTC**, `backup/` sends every volume listed in [its compose.yml](backup/compose.yml) to
  the bucket: each product's `dumps`, Outline's `attachments`, Twenty's `uploads` and n8n's `data`.
  A volume that is not on that list is not backed up.
- **Nothing is ever deleted from the bucket.** Files are stored once and then only as they change.
  Each day's dump is stored whole.

Compose warns that a volume "was created for project" another one. That is `backup/` and the product
sharing it, and is harmless.

### The bucket

Turn versioning on and set no lifecycle rule. Give its access key this policy, with your bucket's
name. It can add backups but delete nothing except restic's own locks:

```json
{
  "Version": "2012-10-17",
  "Statement": [
    {"Effect": "Allow", "Action": ["s3:ListBucket"], "Resource": "arn:aws:s3:::example-backups"},
    {"Effect": "Allow", "Action": ["s3:GetObject", "s3:PutObject", "s3:AbortMultipartUpload"], "Resource": "arn:aws:s3:::example-backups/*"},
    {"Effect": "Allow", "Action": ["s3:DeleteObject"], "Resource": "arn:aws:s3:::example-backups/locks/*"}
  ]
}
```

`BACKUP_PASSWORD` encrypts the backups. Without it nobody can read them, so keep a copy off the
machine. The first backup makes the repository in the bucket.

### Backing up now

```sh
docker exec n8n-dump /backup.sh
docker exec backup resticprofile backup
docker exec backup restic snapshots
```

### Restoring one product

This restores n8n. For another product, use its folder's name in place of `n8n`.

1. Stop it, in `n8n/`:

   ```sh
   docker compose down
   ```

2. Bring its volumes back from the bucket, in `backup/`. `--delete` removes files added since.

   ```sh
   docker compose up -d
   docker compose exec backup restic restore latest --target / --include /apps/n8n --delete
   ```

   For an older backup, use its ID from `restic snapshots` in place of `latest`. After losing a
   machine, pick one from before the loss.

3. Load the dump into an empty Postgres, in `n8n/`. This deletes the live database first.

   ```sh
   docker volume rm n8n_postgres_data
   docker compose up -d dump
   docker compose exec -T dump zcat /backups/last/postgres-latest.sql.gz |
     docker compose exec -T postgres psql -q -U n8n -d postgres
   ```

   It prints two errors, that the role and the database `n8n` already exist. Any other error is real.

4. Start it:

   ```sh
   docker compose up -d
   ```

The database password comes back too, so `n8n/.env` must hold the one from the time of the dump.

## Upgrading

Every application image carries an exact version, because each product migrates its schema as it
starts and most migrations have no way back. To upgrade one product: read its release notes,
[back up now](#backing-up-now), change the tag in its `compose.yml`, and `bin/up <product>`.

## Layout

```
wakeel/
  traefik/                                 the web proxy: compose.yml, traefik.yml, .env.example
  kaneo/ outline/ twenty/ n8n/ metabase/   one product each: compose.yml, .env.example
  backup/                                  sends every product's dumps and files to S3: compose.yml, profiles.yaml, .env.example
  activitywatch/                           installers for laptops, not a compose project
  bin/up                                   starts every product that has a .env
```

## Licence

MIT. Each product it runs keeps its own licence, listed above.
