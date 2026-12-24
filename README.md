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
| [Infisical](https://infisical.com) | Every other product's secrets and settings | `secrets.` | v0.167.29 | MIT | [infisical/](infisical/) |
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

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="diagrams/stack-dark.svg">
  <img src="diagrams/stack.svg" alt="Traefik is the only way in to Kaneo, Outline, Twenty, n8n, Metabase and Infisical, each with its own Postgres. Metabase reads the first four over wakeel_data. Backup sends every project's dumps and files to an S3 bucket and reports to Healthchecks.">
</picture>

Three rules hold it together:

- **Every product is its own compose project, with its own Postgres** (and Redis, if it needs
  one). `cd kaneo && docker compose up -d` works with nothing else running.
- **Products meet only at three points**: `wakeel_proxy`, where traefik reaches them;
  `wakeel_data`, where Metabase reads them through a
  [read-only login](#reading-every-product-in-metabase); and the volumes `backup/` lists, which it
  sends to the bucket. Each project declares the networks and volumes by name, so whichever starts
  first makes them.
- **Only traefik publishes ports**, 80 and 443. Every hostname comes through it, with TLS.

This is how a visit, a secret and each night's backup travel through it:

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="diagrams/journeys-dark.svg">
  <img src="diagrams/journeys.svg" alt="A visit goes through Traefik to an app, and Metabase reads the app's database. bin/up turns the secrets in Parameter Store and Infisical into each project's .env, then starts it. Each night every Postgres is dumped, backup sends the dumps to an S3 bucket, and both report to Healthchecks.">
</picture>

## Before you start

- Docker Engine with the compose plugin.
- Ports 80 and 443 open to the internet, for traefik.
- A DNS record for each hostname you use.
- **Each domain as a Route53 hosted zone**, and an AWS access key that can change its records.
  Traefik proves each hostname there to Let's Encrypt.
- For backups: an S3 bucket and an access key for it, as [Backups](#backups) sets out.
- To be told when a backup fails: a Healthchecks project, as
  [Hearing about a failed backup](#hearing-about-a-failed-backup) sets out. It is optional.

There are two ways to run wakeel. Both read the same `.env` files; what differs is who writes them.

| | You run | Who writes each `.env` |
|---|---|---|
| [One product on its own](#one-product-on-its-own) | `docker compose up -d` in its folder | You |
| [Everything, with bin/up](#everything-with-binup) | `bin/up` | `bin/up`, from Infisical and AWS Parameter Store |

Either way, **sign in to each product the moment it is healthy.** Until the first account exists,
whoever reaches the hostname first becomes its admin.

## One product on its own

This is Kaneo. Every folder with a `compose.yml` works the same way, and none needs another running,
except that a hostname answers only while traefik is up.

```sh
cd kaneo
cp .env.example .env
docker compose up -d
docker compose ps
```

Fill in `.env` before the third line:

- Make each secret with `openssl rand -hex 32`, except `INFISICAL_ENCRYPTION_KEY`, which needs
  `openssl rand -base64 32`.
- Each product's `_CERTIFICATE` names the certificate its hostname is served with: `*.example.com`
  shares one with every hostname under that domain, and the hostname itself gets one of its own.
- Traefik's dashboard login is the line `docker run --rm httpd:2.4-alpine htpasswd -nbB admin
  <password>` prints, in `TRAEFIK_DASHBOARD_USERS` between single quotes.
- Set `KANEO_PROXY_SUBNET` to the subnet `docker network inspect wakeel_proxy` shows, or Kaneo
  records traefik's address as every visitor's.

## Everything, with bin/up

`bin/up` writes every product's `.env`, then starts the product. Run it again after any change: only
the containers whose values changed are replaced.

| Products | Where `bin/up` reads their values |
|---|---|
| Traefik, Infisical, backup | AWS Parameter Store, one parameter per value, at `/wakeel/<folder>/<NAME>` |
| Every other product | Its own Infisical project |

It replaces each `.env` whole. If you filled one in by hand, copy its values to where `bin/up` reads
them first.

### The first run

1. **Make an AWS user** with this policy, and put its key in `~/.aws/credentials`. It is the only
   secret you put on the machine by hand.

   ```json
   {
     "Version": "2012-10-17",
     "Statement": [
       {"Effect": "Allow", "Action": ["ssm:GetParameter", "ssm:GetParametersByPath"], "Resource": "arn:aws:ssm:*:*:parameter/wakeel/*"}
     ]
   }
   ```

   ```ini
   [wakeel]
   aws_access_key_id = change-me
   aws_secret_access_key = change-me
   region = us-east-1
   ```

2. **Fill Parameter Store**, as `SecureString`, with every value in the `.env.example` of
   `traefik/`, `infisical/` and `backup/`: `/wakeel/traefik/TRAEFIK_HOST`, and so on. Write each
   value bare, with no quotes round it, and leave out the ones that stay empty. Store
   `HEALTHCHECKS_PING_URL` once, under `/wakeel/backup/`: `bin/up` gives it to every other product.
3. **Run `bin/up`.** It starts those three, then stops because it has no Infisical login yet.
4. **Sign up in Infisical**, and make one project for each other product:
   - In the project's settings, set its slug to the folder's name, such as `kaneo`. Infisical adds
     random letters to the slug it picks.
   - In the `prod` environment, add every value in the folder's `.env.example`, under the same name.
     You can paste them all at once. Leave out `KANEO_PROXY_SUBNET` and `HEALTHCHECKS_PING_URL`,
     which `bin/up` fills in.
5. **Make `bin/up`'s login**: a machine identity with Universal Auth and no organization access,
   added to each project as a Viewer. Store its client ID and a client secret in Parameter Store as
   `/wakeel/bin/INFISICAL_CLIENT_ID` and `/wakeel/bin/INFISICAL_CLIENT_SECRET`.
6. **Run `bin/up` again.** A product with no Infisical project is skipped, and `bin/up` ends by
   naming it.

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

## Reading every product in Metabase

Metabase reads Kaneo, Outline, Twenty and n8n through a login that can read every table and change
nothing. Each product has its own Postgres, so do the first two steps once for each of the four.
This is Kaneo; for the others, put the folder's name wherever `kaneo` appears.

1. **Make the login.** Open the product's database:

   ```sh
   docker exec -it kaneo-postgres psql -U kaneo
   ```

   Then run this, with a password from `openssl rand -hex 32`:

   ```sql
   CREATE ROLE metabase_reader LOGIN PASSWORD 'change-me';
   GRANT pg_read_all_data TO metabase_reader;
   ```

   It covers tables the product adds later too.

2. **Connect Metabase** to it, at **Admin > Databases > Add a database**:

   | Field | Value |
   |---|---|
   | Database type | PostgreSQL |
   | Display name | Kaneo |
   | Host | `kaneo-postgres` |
   | Port | `5432` |
   | Database name | `kaneo` |
   | Username | `metabase_reader` |
   | Password | the one you made |

   Leave the rest as it is.

3. **Let only people you trust write queries.** The login also reads the tables that hold sign-ins,
   and a session token copied from Kaneo's database signs in as that person. Metabase lets every
   account query a new database, so at **Admin > Permissions > Data > All Users**, set **Create
   queries** to **No** for all four. Everyone can still open the reports made for them, and
   Metabase's admins can still query everything.

## Before going live

The products run as they are, but a few choices are the owner's:

- **Keep the encryption keys.** `INFISICAL_ENCRYPTION_KEY`, `OUTLINE_SECRET_KEY`,
  `TWENTY_ENCRYPTION_KEY`, `N8N_ENCRYPTION_KEY`, `METABASE_ENCRYPTION_SECRET_KEY` and
  `KANEO_NOTIFICATION_KEY` are one-way doors: lose one and what it encrypted is gone. With `bin/up`,
  Parameter Store holds Infisical's, and Infisical, backed up like every product, holds the rest.
  Without it, keep a copy of every `.env` somewhere safe.
- **Email.** Every product signs in to SMTP with a username and password, so check that
  your provider allows it. Microsoft 365, for one, is switching it off by default for existing
  tenants from the end of 2026, and needs a relay connector instead. Outline and Kaneo sign people
  in without email.
- **Kaneo keeps attachments only in an S3 bucket**, never on a volume. Until `KANEO_S3_*` is set
  nobody can attach a file, and wakeel does not back that bucket up.
- **Twenty's workspace invite link is on by default.** Turn it off once the team is in.
- **Signing in to Outline.** It has no passwords, so set a provider or SMTP before the first account.
  It takes Microsoft, Google Workspace and one OpenID Connect provider, and shows a button for each
  one set in its `.env`. Register Outline with the provider under
  `https://docs.example.com/auth/azure.callback`, `/auth/google.callback` or `/auth/oidc.callback`.
  `OUTLINE_OIDC_DISCOVERY_URL` is the same address as Kaneo's.
- **Who can join Outline.** With a provider open to anyone, such as gitlab.com, so is Outline, until
  you set **Allowed domains** or **Require invites** in its settings.
- **Microsoft sign-in, if you use it.** Outline uses a single-tenant Entra app, Twenty needs a
  multitenant one, and Kaneo reaches Entra through its custom OpenID Connect slot. Outline's own
  slot is not for Entra: it refuses the people you invited. Each client secret expires: put its
  date in a calendar.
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
machine; with `bin/up`, Parameter Store is that copy. The first backup makes the repository in the bucket.

### Backing up now

```sh
docker exec n8n-dump /backup.sh
docker exec backup resticprofile backup
docker exec backup restic snapshots
```

### Hearing about a failed backup

[Healthchecks](https://healthchecks.io) alerts you by email, Slack, Microsoft Teams and more. It is
open source: use the hosted service, whose free plan covers 20 jobs, or a server of your own. Wakeel
has seven jobs: each product's dump, and the backup to the bucket.

Each job calls Healthchecks after every run, to say whether it worked. You are alerted when a job
fails, and when one has not called for 25 hours, so a stopped container is noticed too. A server of
your own must run on a different machine from wakeel, or both go quiet together.

1. Make a project in Healthchecks, choose where its alerts go, and create a ping key in the
   project's settings.
2. Set `HEALTHCHECKS_PING_URL` to `https://hc-ping.com/<ping key>`, or to
   `https://checks.example.com/ping/<ping key>` on a server of your own. With `bin/up`, store it once
   in Parameter Store, as `/wakeel/backup/HEALTHCHECKS_PING_URL`. Without it, set it in each
   product's `.env` and in `backup/.env`.
3. Start the products again, then [back up now](#backing-up-now), with each product's dump. A job
   appears in Healthchecks at its first call, and until then nobody is told if it fails.

An alert names the container, such as `n8n-dump` or `backup`. `docker logs n8n-dump` says why.

While `HEALTHCHECKS_PING_URL` is empty, backups run as usual and nothing is reported.

### Restoring

`bin/restore` puts whole products back to one night: the database and its files together. It works
however the `.env` files were written, and nothing is restored until you run it.

```sh
bin/restore
bin/restore 3371b70e n8n
```

The first line lists the snapshots, one per night. The second takes a snapshot's ID, or `latest`,
and one or more products. For each product it:

1. stops the product;
2. brings its volumes back from the bucket, and removes files added since;
3. runs the product's own `restore`.

**A restore replaces what is there now.** To keep that too, [back up](#backing-up-now) first.

Each product's `restore`, such as `n8n/restore`, loads the newest dump in its `dumps` volume. It stops
the product, deletes its database and Redis, loads the dump into an empty Postgres, then starts the
product again. Run it by itself to go back to the last dump without the bucket; the files stay as
they are.

Loading prints two errors, that the product's role and database already exist. Any other error is
real. If the snapshot can't be read or the dump is damaged, the restore stops before it deletes the
database. The product may be left stopped: start it with `docker compose up -d` in its folder.

The database password comes back too, so the product's `.env` must hold the one from the time of the
dump. So must each encryption key.

### Restoring everything on a new machine

You need this repo, `~/.aws/credentials` as in [the first run](#the-first-run), and each DNS record
pointing at the new machine.

```sh
bin/up
bin/restore
bin/restore 3371b70e infisical
bin/up
bin/restore 3371b70e kaneo metabase n8n outline twenty
```

1. The first `bin/up` starts traefik, backup and Infisical, then stops at the login, because
   Infisical is empty.
2. Pick the last snapshot from before the loss. Don't use `latest`: the new machine may already have
   sent an empty one, which the list shows as `0 B`.
3. With Infisical back, `bin/up` can fill and start every other product. They run empty until the
   last line finishes, and it replaces anything done in them until then.

Without `bin/up`, put your copies of the `.env` files back, run `docker compose up -d` in `backup/`,
then `bin/restore` with every product you run.

## Upgrading

Every application image carries an exact version, because each product migrates its schema as it
starts and most migrations have no way back. To upgrade one product: read its release notes,
[back up now](#backing-up-now), change the tag in its `compose.yml`, and
run `docker compose up -d` in its folder.

## Layout

```
wakeel/
  traefik/                                 the web proxy: compose.yml, traefik.yml, .env.example
  infisical/                               the secrets manager: compose.yml, .env.example, restore
  kaneo/ outline/ twenty/ n8n/ metabase/   one product each: compose.yml, .env.example, restore
  backup/                                  sends every product's dumps and files to S3: compose.yml, profiles.yaml, .env.example
  activitywatch/                           installers for laptops, not a compose project
  diagrams/                                the pictures in this README
  bin/up                                   fills every .env and starts every product
  bin/restore                              puts products back from the bucket
```

## Licence

MIT. Each product it runs keeps its own licence, listed above.
