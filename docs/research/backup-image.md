# Which backup image replaces the dumper and the archivist?

Research for [#3](https://github.com/Abdullah0297445/wakeel/issues/3). Checked on 2026-12-20.

## Answer

Each app project runs one more service: `offen/docker-volume-backup`, pinned to `v2.51.0`.

- A label on the app's Postgres container tells it to run `pg_dump` there before each backup. The dump comes from the server's own image, so its version always matches.
- It then puts the dump and the app's file volumes into one tar file, encrypts it with age, and uploads it to S3 under the app's own path.
- It runs on a cron schedule. It can prune old copies itself, or the bucket's own expiry rule can do it.
- Its docs describe the restore of a volume. Postgres's own `pg_restore` brings back the dump.

The main cost is the Docker socket. The backup service needs it to run the dump inside Postgres. Through it, the backup service can control every container, not only its own app's.

## What each app must back up

Postgres comes back from the dump, so its volume is never archived. Redis holds queues and cache, and the current code leaves it out too.

| App | Named volumes | Goes in the archive with the dump |
|-|-|-|
| Kaneo | `postgres_data` | Nothing. Kaneo mounts no file volume. |
| Outline | `postgres_data`, `attachments`, `redis_data` | `attachments` |
| Twenty | `postgres_data`, `uploads`, `redis_data` | `uploads`. The server and the worker share it. |
| n8n | `data`, `postgres_data` | `data`. The current code leaves it out. n8n's docs say that with Postgres this folder still holds "encryption keys, instance logs, and source control feature assets". In filesystem mode it also holds the binary data of executions. |
| Metabase | `plugins`, `postgres_data` | Nothing. `plugins` stores database drivers, and no app data. |

Each project also gets one new named volume, `dumps`. Postgres writes the dump into it, and the backup service reads it.

## The candidates

| Candidate | Postgres 18 dump | Files with the dump | S3 and encryption | Pruning | Restore documented | Activity | Verdict |
|-|-|-|-|-|-|-|-|
| `offen/docker-volume-backup` v2.51.0 | Runs `pg_dump` inside the app's own Postgres container, through a label | Yes. It tars every volume under `/backup`, after the dump | S3. GPG or age, by passphrase or public key | `BACKUP_RETENTION_DAYS`, only under the app's own S3 path | Yes, for volumes | Release every few weeks. v2.51.0 on 2026-11-29 | **Recommended** |
| `mazzolino/restic` (resticker) 1.8.2 | `PRE_COMMANDS` with `docker exec`. The image ships the Docker CLI | Yes | A restic repository on S3. Always encrypted, with one password | `RESTIC_FORGET_ARGS` | Yes, `restic restore` | Last release 2025-12-01. It ships restic 0.18.1; restic itself is at 0.20.0 | Second choice |
| `nfrastack/db-backup` 5.2.0, formerly `tiredofit/docker-db-backup` | Yes, many engines | No. It backs up databases only | S3. age, GPG or OpenSSL | Tiered retention | Yes, a restore CLI | Active | Out: no file volumes. Some features need a paid license |
| `huacnlee/gobackup` v3.1.1 | Its own `pg_dump` 18.4, over the network. One database per entry, no roles | Yes | S3. OpenSSL with a password only | A count to keep | No. The docs show only the decrypt command | Active | Out: no documented restore |
| borgmatic 2.2.2 | Built-in Postgres hooks | Yes | Borg 1.4 writes only to a local path or over SSH. Borg 2 is still a beta | Yes | Yes | Active | Out: no S3 |
| `kopia/kopia` 0.23.1 | The image has no `pg_dump` and no Docker CLI | Yes | S3, encrypted | Yes | Yes | Active | Out: needs a custom image |
| `eeshugerman/postgres-backup-s3` | | | | | | Archived | Out: archived |

### Why offen over restic

- **Docker-native.** Its settings are environment variables and container labels. Its docs cover Compose, scoping by label, and stopping containers during a backup.
- **Plain files.** Each backup is one `.tar.gz.age` object. Restoring it needs `age`, `tar` and `pg_restore`. No repository format and no special tool are needed.
- **No decryption key in the app project.** With `AGE_PUBLIC_KEYS`, the backup service holds only a public key. The private key is needed only to restore. Restic needs its repository password at every backup.
- **Active.** offen ships a release every few weeks. resticker's last release is a year old and lags restic by two versions.
- **What restic would have kept.** Restic stores only changed chunks. Every offen backup is a full copy.

## How it fits one app

This is Outline. The other apps differ only in their database name and file volumes.

```yaml
services:
  postgres:
    image: postgres:18-trixie
    volumes:
      - postgres_data:/var/lib/postgresql
      - dumps:/dumps
    labels:
      - "docker-volume-backup.exec-label=outline"
      - "docker-volume-backup.archive-pre=/bin/sh -c 'pg_dumpall -U outline --globals-only > /dumps/globals.sql && pg_dump -U outline --format=custom --file=/dumps/outline.dump outline'"

  backup:
    image: offen/docker-volume-backup:v2.51.0
    container_name: outline-backup
    restart: unless-stopped
    environment:
      EXEC_LABEL: outline
      EXEC_FORWARD_OUTPUT: "true"
      BACKUP_FILENAME: outline-%Y-%m-%dT%H-%M-%S.{{ .Extension }}
      AWS_S3_BUCKET_NAME: ${BACKUP_S3_BUCKET:?}
      AWS_S3_PATH: outline
      AWS_ACCESS_KEY_ID: ${OUTLINE_BACKUP_S3_ACCESS_KEY_ID:?}
      AWS_SECRET_ACCESS_KEY: ${OUTLINE_BACKUP_S3_SECRET_ACCESS_KEY:?}
      AGE_PUBLIC_KEYS: ${BACKUP_AGE_PUBLIC_KEY:?}
    volumes:
      - dumps:/backup/dumps:ro
      - attachments:/backup/attachments:ro
      - /var/run/docker.sock:/var/run/docker.sock:ro

volumes:
  dumps: {}
```

- **`EXEC_LABEL` is required.** Without it, a backup runs the dump label of every container on the Docker daemon. The local check below showed one app's backup running the other app's dump.
- **The schedule.** `BACKUP_CRON_EXPRESSION` is left at upstream's default, `@daily`, which runs at midnight. That matches the current default of once a day.
- **The order.** offen runs the `archive-pre` command, then tars `/backup`. So the files are taken right after the dump, and every file a row names is there. The current dumper uses the same order.
- **Roles.** `pg_dumpall --globals-only` keeps every role and its password, such as Metabase's read-only login.
- **One database.** The label names the app's database. A spare database, such as a restore drill, is not taken.
- **A failed dump stops the run.** A command that exits non-zero fails the backup, and nothing is uploaded.
- **Stopping the app is optional.** The `docker-volume-backup.stop-during-backup` label stops a container while the tar is made. The dump is taken before that stop, so it adds little here.
- **Alerts.** The image has no Docker healthcheck. It reports a failed run through `NOTIFICATION_URLS`. Where those go is for a later ticket.

## How it takes its secrets

| Secret | Setting | Notes |
|-|-|-|
| S3 access key | `AWS_ACCESS_KEY_ID` and `AWS_SECRET_ACCESS_KEY` | Every offen setting also has a `_FILE` form that reads the value from a file. The local check used `AWS_ACCESS_KEY_ID_FILE` and `AWS_SECRET_ACCESS_KEY_FILE`. |
| Encryption | `AGE_PUBLIC_KEYS` | A public key, so not a secret. The private key stays in Infisical and is needed only to restore. `AGE_PASSPHRASE` and `GPG_PASSPHRASE` also exist, but then the backup service would hold the decryption secret. |

Infisical can hand these over in two ways. It can set them as environment variables when Compose runs. Or it can write them as files that the container reads through the `_FILE` settings. offen takes both, so the secrets ticket can pick either.

For comparison:

- restic reads `RESTIC_PASSWORD`, `RESTIC_PASSWORD_FILE` or `RESTIC_PASSWORD_COMMAND`, and `AWS_ACCESS_KEY_ID` and `AWS_SECRET_ACCESS_KEY`. It has no `_FILE` form for the S3 keys, only `AWS_SHARED_CREDENTIALS_FILE`.
- gobackup reads `${VAR}` inside its YAML config.

Each app gets its own S3 key, limited to its own path. Then one app's backup service cannot read or overwrite another app's backups:

```json
{
  "Version": "2012-10-17",
  "Statement": [
    {"Effect": "Allow", "Action": ["s3:PutObject"], "Resource": "arn:aws:s3:::BUCKET/outline/*"}
  ]
}
```

## Pruning: two routes

| | offen prunes (`BACKUP_RETENTION_DAYS`) | The bucket expires objects (an S3 lifecycle rule on the app's prefix) |
|-|-|-|
| What the app's S3 key needs | List and delete under its path | Only `s3:PutObject` |
| If the backup service is taken over | It can delete every backup of its app | It can add objects, and with versioning on it cannot destroy one |
| When old copies go | Only after a run uploads successfully | By age, even if backups have stopped |
| Local check | Upload worked, then pruning failed with `Access Denied` on a key that can only write | Upload worked on a key that can only write |

**Recommendation: the lifecycle rule.** It keeps the current rule that the backup key cannot delete. Its cost: if backups stop for longer than the retention, the last copies expire too. The failure alerts are the guard. Upstream's own default is to prune nothing, so the owner picks the number of days.

## Restore

The pieces are each documented by their own vendor. The full steps belong to the open question "how an app is brought back from a backup".

1. Download the object from S3 with any S3 client.
2. Decrypt it with `age -d -i KEYFILE`.
3. Untar it. It holds `backup/dumps/globals.sql`, `backup/dumps/<app>.dump` and one folder per file volume.
4. Restore the database with `pg_restore`, either into a new database for a drill or over the live one.
5. Copy the files back into the volume with a throwaway container, as offen's restore guide shows.

## What it gives up next to the dumper and the archivist

| The current code | With offen | |
|-|-|-|
| Dumps with the same Postgres 18 image as the server | The dump runs inside the server's own container | Kept |
| Keeps roles and passwords (`pg_dumpall --globals-only`) | Same command, in the label | Kept |
| Finds and dumps every database on the server | The label names the app's database | Changed |
| Takes the file volumes in the same run, after the dump | Same order | Kept |
| Encrypts with a key that never sits in the app project | Only the age public key sits there | Kept |
| The bucket key cannot delete; nothing is pruned | The lifecycle route keeps a write-only key and adds expiry | Kept, with pruning added |
| Stores only what changed since the last run (restic) | Every run is a full compressed copy | **Given up** |
| Runs every N hours from 00:00 UTC, and runs a missed slot once after a stop | A cron expression. No catch-up of missed runs is documented | **Given up**: catch-up |
| Waits for a manual first run before it writes to the bucket | Writes from its first scheduled run | **Given up** |
| A Docker healthcheck that turns unhealthy on a failed or late run | No healthcheck. An alert on each failed run | Changed |
| Keeps a run on disk until its upload succeeds, and retries every minute | A failed upload fails the run. The next scheduled run starts again | **Given up**: retry |
| Lists an app's runs with their snapshot IDs | An S3 listing under the app's path. Object names carry the time | Changed |
| `bin/restore`: a drill database, an older run, files, and stopping the app | The documented steps above, by hand | **Given up**: the script |
| `bin/rebuild`: refills empty Postgres and volumes, with checks | The same steps, by hand | **Given up**: the script |
| A second engine, ClickHouse | Any engine whose image has a dump command | Not needed: no app runs ClickHouse |
| No Docker socket. The dumper only logs in to Postgres | The backup service mounts the Docker socket | **New cost** |

## The Docker socket

- offen runs the dump with Docker's exec API. Without the socket it can only tar volumes, and a tar of a live Postgres data folder is not a safe backup.
- With the socket, the backup service can list, stop, start and exec into every container on the daemon, not only its app's. In the local check it saw all seven running containers.
- A socket proxy narrows the API to what offen calls, but exec is one of those calls. So it still reaches every container, and it adds no real isolation.
- Avoiding the socket would mean a dump service of our own on a schedule. That is the custom code being removed.
- resticker needs the socket for the same reason. Of the S3 candidates that also take files, only gobackup works without it, and it has no documented restore.

So the recommendation accepts the socket, mounted `:ro`, and scopes every exec with `EXEC_LABEL`.

## Local check

This ran with stock images: `offen/docker-volume-backup:v2.51.0`, `postgres:18-trixie`, and `motoserver/moto` standing in for S3 with its access policies enforced. There were two Compose projects, each with a Postgres, an app container with a file volume, and a backup service. The backup service read its S3 keys through the `_FILE` settings. Every container, volume and network was removed afterwards.

- **Version.** The server ran 18.7. The archive's dump says "Dumped by pg_dump version: 18.7".
- **Scoping.** With `EXEC_LABEL` set, one project's backup ran only its own dump. When `EXEC_LABEL` was cleared, the same backup also ran the other project's dump.
- **Write-only key.** The upload worked with a key that could only `PutObject`. With `BACKUP_RETENTION_DAYS` set, the same run uploaded, then failed at pruning with `Access Denied`.
- **Round trip.** The object was downloaded and decrypted with the age private key, then untarred. It held `globals.sql` with the extra role, the custom-format dump and the attachment. `pg_restore` into a new database brought the row back.
- **Other images.** `huacnlee/gobackup` ships `pg_dump` 18.4. `kopia/kopia:0.23.1` has neither `pg_dump` nor `docker`. `mazzolino/restic:1.8.2` ships restic 0.18.1 and the Docker CLI.

## Sources

- offen configuration reference, including the `_FILE` note: https://offen.github.io/docker-volume-backup/reference/
- offen, running commands during a backup: https://offen.github.io/docker-volume-backup/how-tos/run-custom-commands.html
- offen, the order of stop, archive and the `-pre` commands: https://github.com/offen/docker-volume-backup/blob/v2.51.0/cmd/backup/run_script.go
- offen, the label filter that runs exec commands on every matching container unless `EXEC_LABEL` is set: https://github.com/offen/docker-volume-backup/blob/v2.51.0/cmd/backup/exec.go
- offen, pruning limited to `AWS_S3_PATH`: https://github.com/offen/docker-volume-backup/blob/v2.51.0/internal/storage/s3/s3.go
- offen, pruning: https://offen.github.io/docker-volume-backup/how-tos/automatically-prune-old-backups.html
- offen, encryption: https://offen.github.io/docker-volume-backup/how-tos/encrypt-backups.html
- offen, restoring volumes: https://offen.github.io/docker-volume-backup/how-tos/restore-volumes-from-backup.html
- offen, stopping containers during a backup: https://offen.github.io/docker-volume-backup/how-tos/stop-containers-during-backup.html
- offen, the Docker APIs it calls and socket proxy permissions: https://offen.github.io/docker-volume-backup/how-tos/use-custom-docker-host.html
- offen, triggering a backup by hand: https://offen.github.io/docker-volume-backup/how-tos/manual-trigger.html
- offen releases: https://github.com/offen/docker-volume-backup/releases
- resticker README and Dockerfile: https://github.com/djmaze/resticker
- restic environment variables: https://restic.readthedocs.io/en/stable/075_scripting.html#environment-variables
- nfrastack db-backup README and license: https://github.com/nfrastack/db-backup
- gobackup configuration, Postgres and OpenSSL pages: https://gobackup.github.io/configuration, https://gobackup.github.io/configuration/databases/postgresql, https://gobackup.github.io/configuration/encryptor/openssl
- gobackup Dockerfile: https://github.com/gobackup/gobackup/blob/main/Dockerfile
- Borg repository URLs: https://borgbackup.readthedocs.io/en/stable/usage/general.html
- Borg releases: https://github.com/borgbackup/borg/releases
- docker-borgmatic: https://github.com/borgmatic-collective/docker-borgmatic
- eeshugerman/postgres-backup-s3, archived: https://github.com/eeshugerman/postgres-backup-s3
- S3 lifecycle expiration: https://docs.aws.amazon.com/AmazonS3/latest/userguide/lifecycle-expire-general-considerations.html
- n8n in Docker, the `.n8n` folder: https://docs.n8n.io/hosting/installation/docker/
- n8n binary data: https://docs.n8n.io/hosting/scaling/binary-data/
- Metabase `MB_PLUGINS_DIR`: https://www.metabase.com/docs/latest/configuring-metabase/environment-variables
