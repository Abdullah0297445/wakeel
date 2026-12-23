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
| The archivist | Uploads every product's backups to a bucket, encrypted with restic | none | restic 0.20.0 | MIT | [archivist/](archivist/) |

Versions are the newest stable releases as of 2026-12-19. Every product runs Postgres 18.

Hostnames are named by the job, not the tool, so a tool can be replaced without breaking a link.
Mail, calendar, calls and files stay with the provider you already use. They and Claude are not run
here.

## The shape

```mermaid
flowchart LR
  subgraph wakeel["Wakeel: one compose project per folder"]
    proxy["traefik"]
    kaneo["kaneo + kaneo-postgres + kaneo-dumper"]
    outline["outline + postgres + redis + dumper"]
    twenty["twenty + worker + postgres + redis + dumper"]
    n8n["n8n + runners + postgres + dumper"]
    metabase["metabase + postgres + dumper"]
    archivist["archivist"]
  end
  bucket[("S3 bucket, restic repository")]
  proxy -- wakeel_proxy --> kaneo & outline & twenty & n8n & metabase
  kaneo & outline & twenty & n8n -. "wakeel_data, read only" .-> metabase
  kaneo & outline & twenty & n8n & metabase -- "host_backups" --> archivist
  archivist --> bucket
```

Three rules hold it together:

- **Every product is its own compose project, with its own Postgres** (and Redis, if it needs
  one). `cd kaneo && docker compose up -d` works with nothing else running.
- **Products meet only at three points**: `wakeel_proxy`, where traefik reaches them;
  `wakeel_data`, where Metabase reads them as a read-only login; and `host_backups`, where their
  dumpers leave archives for the archivist. Each project declares the two networks by name, so
  whichever starts first makes them.
- **Only traefik publishes ports**, 80 and 443. Every hostname comes through it, with TLS.

## Before you start

- Docker Engine with the compose plugin.
- Ports 80 and 443 open to the internet, for traefik.
- A DNS record for each hostname you switch on.
- **Each domain as a Route53 hosted zone**, and an AWS access key that can change its records.
  Traefik proves each hostname there to Let's Encrypt.
- For backups: an S3 bucket, a master key in AWS SSM Parameter Store, and two access keys. The
  [archivist's README](archivist/README.md) walks through all three.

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
5. **Give each dumper its intent**, once: `docker exec kaneo-dumper dumper now`. Until then it
   archives nothing, and says so.
6. `docker compose ps`, in a product's folder, shows its containers and their health.

## Helpers

Small POSIX sh scripts, run from the root of the repo. They need only docker.

| Helper | What it does |
|---|---|
| `bin/up [PRODUCT...]` | Makes `host_backups` if missing, starts the products that have a `.env`, tells Kaneo the subnet traefik reaches it from, and names any dumper still waiting for its intent. |
| `bin/restore PRODUCT [--as OTHER] [--snapshot ID] [--files]` | Brings a product's database (and with `--files`, its files) back from the bucket, as a copy beside the live one or over it. |
| `bin/rebuild PRODUCT [--run TIME \| --snapshot ID] [--files]` | Puts a product back into empty datastores from one run: its users first, then its database and files. |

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
  nobody can attach a file, and a bucket is not in the dumper's runs.
- **Twenty's workspace invite link is on by default.** Turn it off once the team is in.
- **Microsoft sign-in, if you use it.** Outline uses a single-tenant Entra app, Twenty needs a
  multitenant one, and Kaneo reaches Entra through its custom OpenID Connect slot. Each client
  secret expires: put its date in a calendar.
- **A `TZ` exported in your shell beats the one in `.env`**, as compose always does. Run `bin/up`
  from a shell without it, or set it to what you mean.

## Backups

Each product's dumper archives its Postgres, and any volume it keeps files on, into the backup
folder on a schedule. The archivist uploads every run into a restic repository in an S3 bucket,
encrypted with a master key that is never stored beside the data. A run still in the backup folder
is not yet a backup, and a backup no drill has restored is not one either: the
[archivist's README](archivist/README.md) covers setup, restores and drills.

## Upgrading

Every application image carries an exact version, because each product migrates its schema as it
starts and most migrations have no way back. To upgrade one product: read its release notes, take a
fresh archive (`docker exec <product>-dumper dumper now`), change the tag in its `compose.yml`, and
`bin/up <product>`.

## Layout

```
wakeel/
  traefik/                                 the web proxy: compose.yml, traefik.yml, .env.example
  kaneo/ outline/ twenty/ n8n/ metabase/   one product each: compose.yml, .env.example
  archivist/                               the one container that uploads every backup
  dumper/dumper                            the backup script every product's dumper runs
  activitywatch/                           installers for laptops, not a compose project
  bin/                                     the helpers
```

## Licence

MIT. Each product it runs keeps its own licence, listed above.
