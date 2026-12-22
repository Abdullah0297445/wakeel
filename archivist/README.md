# The archivist

The archivist keeps off this host what you cannot lose with it: every product's database, and the
files a product keeps beside it. It is its own compose project, in this folder, and it serves every
product on the host. The work is split, and nothing waits on anything else:

- **Each product's dumper**, `<product>-dumper`, archives its product's Postgres into the **backup
  folder** on a schedule of its own. It is part of its product's compose project, so it is on
  whenever the product is. [`dumper/dumper`](../dumper/dumper) is the script, the same for every
  product.
- **The archivist** takes every run it finds in the backup folder off the host, into a bucket of its
  own, encrypted under a **master key** that lives in a secret store and never on the host. It
  deletes the local copy once it is up. It knows no product: it joins no product's network and reads
  no product's password.

The backup folder is one docker volume, `host_backups`, shared by every dumper and the archivist
across their compose projects. An archive still in it sits on the same disk as the database it came
from, so it is not yet a backup.

## What a run is

- A dumper runs every `<PRODUCT>_DUMPER_HOURS` hours, counted from 00:00 UTC. The default, 24, is
  every day at midnight UTC; 6 is 00:00, 06:00, 12:00 and 18:00. It looks at the clock at least once
  a minute, so a slot missed while the host was suspended runs within a minute of it waking, and
  only once. A slot that finds Postgres down tries again every minute.
- **It archives nothing until it has its intent**: your word that this host is the one that writes
  to the bucket. You give it once to each dumper, by hand, with its first `dumper now`, below. Until
  then it says so in `docker logs`, and it is unhealthy. No helper ever gives it, because a drill runs
  the same helpers on a throwaway, and a throwaway must never write to the bucket.
- It writes the time of its last finished run into `last-run`, in its folder. That file is its
  intent. After a restart, a run that fell due while it was down runs at once, and only once.
- A run writes into a folder named by the product and the time it started, such as
  `kaneo/20260925T000000Z/`. The folder ends in `.writing` until the whole run is done. Nothing is
  ever replaced. While the archivist is away, runs pile up there, and the disk has to hold them.
- A run holds:
  - `globals.sql`, from `pg_dumpall --globals-only`: every role and its password. A role lives
    outside every database, so `pg_dump` does not carry it. It is as sensitive as the data.
  - `databases/NAME.dump` for every database but `postgres`, each a `pg_dump` in custom format. The
    dumper finds them itself, so no database is ever named. The product's own is
    `databases/<product>.dump`. Each is left uncompressed, because restic compresses what it stores
    and finds far more to deduplicate in a dump that is not already compressed.
  - `files.tar`, if the product mounts volumes into its dumper under `/files/<name>`: every such
    volume, one folder each, taken in the same run as the databases so files and rows agree.
- `docker exec <product>-dumper dumper now` runs one now, whatever the schedule. The archivist takes
  it off the host within a minute. The first one gives the dumper its intent.

## Uploading

- Every minute the archivist looks in the backup folder. It uploads each finished run, oldest first,
  and skips a run still `.writing`, each `last-run`, and `restore/`. With nothing there, it does
  nothing: it reads no key and sends no request.
- Each archive becomes one snapshot, tagged with its product id, at a path such as
  `/kaneo/databases/kaneo.dump`. It is dated when the dumper made it, not when it left the host.
- Each archive is deleted from the folder once it is up. An upload that fails keeps it, stops that
  pass, and is tried again the next minute.
- `docker exec archivist archivist upload` uploads now.
- `docker exec archivist archivist runs <product>` lists a product's archives, one a line: the run,
  the snapshot ID, and the path.

## What it needs

The archivist needs two things you make yourself, outside the host: a bucket, and a secret store that
holds its master key. Each is reached by an access key of its own. An access key reaches one bucket,
or one master key, and nothing else, so there are two, never shared.

### The bucket

Any S3-compatible object store. The endpoint is a scheme and a host, with no path and no trailing
`/`, because the bucket's name is its own variable. On AWS it is `https://s3.<region>.amazonaws.com`.

**Its access key** lists the bucket, gets and puts objects, and aborts a multipart upload, since a
killed upload leaves parts behind and abort can never remove a finished object. It may delete under
`locks/` and nowhere else, so restic can clear the lock it just wrote, and a host that has been broken
into cannot erase its own archives. Nothing reads whether versioning is on, so the key may not. The
policy, with `BUCKET` for the bucket's name:

```json
{
  "Version": "2012-10-17",
  "Statement": [
    {"Effect": "Allow", "Action": ["s3:ListBucket"], "Resource": "arn:aws:s3:::BUCKET"},
    {"Effect": "Allow", "Action": ["s3:GetObject", "s3:PutObject", "s3:AbortMultipartUpload"], "Resource": "arn:aws:s3:::BUCKET/*"},
    {"Effect": "Allow", "Action": ["s3:DeleteObject"], "Resource": "arn:aws:s3:::BUCKET/locks/*"}
  ]
}
```

**Turn versioning on, and set no lifecycle rule of any kind**, not even a noncurrent-version
expiration. What the bucket holds is one repository whose parts point at each other, so an object
removed by age takes with it every later part that pointed at it. S3 performs an expiration itself,
so no bucket policy can stop one you set by mistake. *Retention*, below, says why versioning matters.

**By hand, on AWS:** the bucket, then a user, then the inline policy above, then an access key for
the user. New buckets block public access, disable ACLs and encrypt at rest by default, so nothing
else is set. AWS also recommends a rule that aborts incomplete multipart uploads after a few days;
it never fires for the archivist, whose objects are far below one part, so leave it out here.

### The master key

The master key lives in AWS Systems Manager Parameter Store, the one secret store there is. The
archivist reads it each time restic runs, through `ssmget`, with its own access key, holds it in
memory, and writes it nowhere: not in `.env`, not on disk, and not in the bucket, which holds it only
as ciphertext that the key itself unlocks. Make these, in this order:

1. A `SecureString` parameter holding 64 random hex characters, such as `openssl rand -hex 32`
   prints. **Never overwrite it.** It is the repository's password, so replacing it re-keys nothing:
   it locks the archivist out of every archive it ever wrote.
2. A user for it.
3. This policy on the user. `NAME` is the parameter's name without its leading slash, and `KEY-ID` is
   the account's `aws/ssm` key, which `aws kms describe-key --key-id alias/aws/ssm` returns; a
   `SecureString` written without a key of your own is encrypted under it.
4. An access key for the user.

```json
{
  "Version": "2012-10-17",
  "Statement": [
    {"Effect": "Allow", "Action": ["ssm:GetParameter"], "Resource": "arn:aws:ssm:REGION:ACCOUNT:parameter/NAME"},
    {"Effect": "Allow", "Action": ["kms:Decrypt"], "Resource": "arn:aws:kms:REGION:ACCOUNT:key/KEY-ID"}
  ]
}
```

The key may read that one parameter and nothing else, and nothing it holds writes.

### Variables

They go in `.env`, in this folder. [`.env.example`](.env.example) has every one.

| Variable | Needed | Meaning |
|---|---|---|
| `ARCHIVIST_S3_BUCKET` | required | Name of the bucket. Versioned, with no lifecycle rule. |
| `ARCHIVIST_S3_REGION` | required | Region of the bucket, as the provider names it. |
| `ARCHIVIST_S3_ENDPOINT` | required | Scheme and host the bucket is reached at, with no path. |
| `ARCHIVIST_S3_ACCESS_KEY_ID` | required | Access key that reaches this bucket and nothing else, with the policy under *The bucket*. |
| `ARCHIVIST_S3_SECRET_ACCESS_KEY` | required | Its secret. |
| `ARCHIVIST_KEY_PROVIDER` | required | Secret store the master key lives in: `ssm`, AWS Parameter Store, the one there is. |
| `ARCHIVIST_KEY_NAME` | required | Name of the `SecureString` parameter that holds the master key. |
| `ARCHIVIST_KEY_REGION` | required | Region of the parameter. |
| `ARCHIVIST_KEY_ACCESS_KEY_ID` | required | Access key that may read this one parameter and nothing else, with the policy under *The master key*. |
| `ARCHIVIST_KEY_SECRET_ACCESS_KEY` | required | Its secret. |
| `ARCHIVIST_MEM_LIMIT` | default no limit | Memory limit of `archivist`. |

Every one but the last is a **recovery key**: a new host needs it before anything else runs, and
nothing on the host can give it back. Keep a copy off the host.

## First-time setup

1. Make the bucket, its access key, the master key's parameter and its access key, as above.
2. Copy `.env.example` to `.env` in this folder, and fill it in.
3. Make the backup folder, if nothing has yet: `docker volume create host_backups`. `bin/up` makes it
   too.
4. **Make the repository, once, by hand:**

   ```sh
   docker compose run --rm archivist init
   ```

   The archivist never makes one on its own, for two reasons. `restic init` makes a missing bucket
   whenever the key allows it, and restic cannot tell a missing bucket from a missing repository.
   And a repository that has vanished is an alarm, not a fresh start. So at every start the archivist
   reads the master key and opens the repository, waiting up to two minutes. If there is no
   repository, or the key does not open it, or the secret store or the bucket cannot be reached, it
   writes nothing. It says which in `docker logs archivist` and exits, and docker starts it again,
   waiting longer each time. On a new host the repository is already in the bucket, so **never run
   `init` there**.
5. Start it: `docker compose up -d` in this folder, or `bin/up archivist` from the root.
6. Start each product, and then **give each dumper its intent**, on this host and no other:

   ```sh
   docker exec kaneo-dumper dumper now
   ```

   It archives at once, and says when its next slot is. Within a minute
   `docker exec archivist restic snapshots` lists what it wrote.

## Health

Each container reports on itself through docker's healthcheck, so `docker compose ps` shows it. A
dumper is unhealthy while it waits for its intent, when its last run failed, or when none has finished
for two intervals. The archivist turns unhealthy when its last upload failed, and healthy again at the
next one that succeeds. **Nobody is told**: until something watches, `docker compose ps`,
`docker logs` and the snapshot list are the evidence.

## Restoring a database

A product's database comes back by hand, with [`bin/restore`](../bin/restore), from the root of the
repo. The archivist writes the archive into `restore/` in the backup folder, the product's dumper
restores it from there, and the copy is removed afterwards. It needs only docker.

```sh
bin/restore kaneo --as drill
bin/restore kaneo --as drill --files
bin/restore kaneo
bin/restore kaneo --files
bin/restore kaneo --snapshot 1a2b3c4d
```

- It takes the product's newest archive, `/<product>/databases/<product>.dump`. `--snapshot ID` takes
  an older one: `docker exec archivist archivist runs kaneo` lists each one's ID with its run.
- `--as OTHER` restores into a new database, OTHER, in the product's own Postgres, and touches
  nothing live. This is the drill. The new database belongs to the superuser, because the archive's
  owner and grants are left out. `docker exec kaneo-dumper dropdb OTHER` drops it when you are done.
- Without `--as`, the live database is dropped, made again and restored, once you type the product
  id. It comes back with its owner, its grants and its settings. Every change since the archive is
  lost. Every running container of the product but `postgres` and `dumper` is stopped first, found by
  its compose project, and started again after. If the restore fails part way, they stay stopped, and
  it says how to start them.
- `--files` brings back `files.tar` too, from the same run as the database, so the two agree. With
  `--as`, it goes into a new volume, `<product>_<OTHER>_files`, one folder per volume, and nothing live
  is touched. Without `--as`, each volume the dumper mounts under `/files/<name>` is emptied and filled
  from the archive, so a file added since is removed. A throwaway container of the dumper's own image
  does the writing, because the dumper mounts the volumes read-only.
- It refuses, and changes nothing, when the bucket holds no archive of the product, when the run holds
  no files and `--files` asks for them, or when OTHER or its volume already exists.

The globals go back only into a datastore being rebuilt, and `bin/restore` never puts them back.

## Bringing a product back on a new host

When a host is lost, a new one comes back from the bucket and your recovery keys alone.

**The recovery keys.** Every line of this folder's `.env` but the memory limit, and **every product's
`.env`, whole**. The archive holds the databases and files, never a `.env`. A product's Postgres
password must be the old one, because the globals give the superuser back the password it had, and a
product's encryption keys can never be made again without losing what they encrypted. Keep them off
the host. When you change one, change your copy too.

**The order.**

1. Clone Wakeel, and write each `.env` from your copy. **Never run `archivist init` here**: the
   repository is already in the bucket.
2. Make the backup folder, `docker volume create host_backups`. **Do not run `bin/up` yet**: it starts
   every product whole, and a product must not start on its empty database before its rebuild.
   Start the archivist: `docker compose up -d` in this folder.
3. For each product, in its folder: start only its Postgres and its dumper, so nothing writes to the
   empty database first, then rebuild it, then start the rest:

   ```sh
   docker compose up -d postgres dumper
   ../bin/rebuild kaneo --files
   docker compose up -d
   ```

4. **Replace the bucket's access key.** Make a new one with the same policy, put its two lines in
   `.env` and in your copy of the recovery keys, run `docker compose up -d` here, then delete the old
   key. If the lost host ever comes back, it can write nothing.
5. **Give each dumper its intent**: `docker exec <product>-dumper dumper now`. The key comes first, so
   two hosts are never both able to write.

**[`bin/rebuild`](../bin/rebuild)** puts one product's Postgres back whole from one **run**: one pass of
its dumper, named by the time it started.

```sh
bin/rebuild kaneo
bin/rebuild kaneo --files
bin/rebuild kaneo --run 20260925T000000Z
bin/rebuild kaneo --snapshot 1a2b3c4d
```

- It takes the newest run, and says which before it starts. The globals go back first, then every
  database in that run, then with `--files` the files. Every archive comes from the one run, so
  everything comes back from the same moment, even if a dumper runs meanwhile.
- `--run TIME` names an older run, and `--snapshot ID` names the run that snapshot belongs to.
  `docker exec archivist archivist runs kaneo` lists every archive with its run and its ID.
- **It fills only an empty datastore**, so it can never reset the roles of a live one. The image
  makes the superuser and the product's database as it first starts, so empty is: no other database,
  no other role, and no table in the product's database. With `--files`, every volume under `/files`
  must be empty too. Otherwise it refuses, says what it found, and changes nothing. `bin/restore`
  brings back one database on a live host.
- **Give the intent only after the rebuild.** A dumper given its intent first archives the empty
  datastore, and that run becomes the newest. So when the dumper on this host already has its intent,
  `bin/rebuild` refuses to take the newest run, lists the runs there are, and asks for one by name.
- It refuses a run that holds one archive twice: two hosts wrote into the bucket in the same second,
  and it cannot tell whose archive is whose. It refuses a run with no globals, or with no database,
  and with `--files` a run with no files. Name another with `--run`.
- The globals give the superuser its old password. If the product's `.env` holds another, the rebuild
  stops right after the globals, before any database, and says so: put the recovery key there.
- A rebuild that fails part way says how to start again on an empty datastore: `docker compose down`,
  `docker volume rm` of the product's Postgres volume (and its file volumes), and
  `docker compose up -d postgres dumper`.

**One bucket, one running host.** Only one host at a time may write into the bucket. Every snapshot
says it came from `archivist`, whatever the host, so nothing tells two hosts' archives apart.
`bin/rebuild` takes the newest run, and `bin/restore` the newest archive, whichever host wrote it. A
second host appears in two ways:

- **A drill on a throwaway.** It does steps 1 to 3, and its checks, and never 4 or 5. A new key would
  shut out the real host, and an intent would write the throwaway's runs beside the real host's. Its
  dumpers wait, unhealthy, and nothing leaves it. Throw the machine away when you are done.
- **A lost host that comes back**, such as a VM its provider restores after an outage. It already has
  its intent, and docker starts it again, so its dumpers run the slots they missed at once and its old
  data becomes the newest run. Step 4 is what stops it: with its key deleted, it can write nothing.

## Drills

A backup that no drill has restored is not a backup. Two drills, from the cheapest:

- **On the live host**, as often as you like: `bin/restore <product> --as drill --files`, look at the
  rows and files, then `docker exec <product>-dumper dropdb drill` and
  `docker volume rm <product>_drill_files`. It touches nothing live.
- **On a throwaway machine**, now and then: steps 1 to 3 of *Bringing a product back on a new host*,
  with your copy of the recovery keys and nothing else. It proves the keys, the bucket and the order
  all work. Never steps 4 or 5.

## Retention

**Never prune; nothing expires.** The archivist only ever adds. Every archive is a full backup of one
database, so each snapshot restores alone, but restic stores only the chunks it has not seen before,
so an archive adds roughly what changed since the last one. A large database that did not change adds
almost nothing. A small one is stored whole again whenever it changes at all, and the globals change
on every run. **The repository keeps everything, including what you delete**: a row dropped from a
database is still in every earlier snapshot. `forget` and `prune`, which are how restic reclaims space,
need delete rights the key does not have, and so do `unlock --remove-all`, `rewrite` and `tag`. If you
ever want them, restic's own guidance is a separate, well-secured machine with a delete-capable key,
never this host.

**Versioning guards against overwrite, not loss.** Outside `locks/`, the key can put an object but not
delete one, and a put overwrites. A host that has been broken into can therefore write garbage over any
object, and restic sends nothing that would stop it. With versioning on, the original is still there
as an older version, and you put it back by hand with an identity of your own. restic itself never
changes an object, because each is named after the hash of its own bytes. It does send one again when
the answer to an upload is lost on the way back, which leaves an older version with the same bytes,
and so the same ETag, as the one on top. So **outside `locks/`, an older version whose ETag differs
from the current one means something other than restic wrote there.** `restic check` tells you the
repository is damaged, but it cannot repair what it does not have.

**Under `locks/`, older versions are restic's own, and they mean nothing.** Every restic command
writes a lock there as it starts, and deletes it as it ends, so in a versioned bucket each command
leaves the lock behind as an older version under a delete marker. The archivist runs one command per
archive. A pair is about 220 bytes, so the space is nothing, but restic lists `locks/` in every
command, and AWS warns that thousands of delete markers can make a list time out. **If restic ever
gets slow to start, remove them by hand.** Stop the archivist first: then everything under `locks/`
is left over. With it running, it is not safe. Make an access key of your own for this, with only this
policy, and delete it afterwards:

```json
{
  "Version": "2012-10-17",
  "Statement": [
    {"Effect": "Allow", "Action": ["s3:ListBucketVersions"], "Resource": "arn:aws:s3:::BUCKET"},
    {"Effect": "Allow", "Action": ["s3:DeleteObjectVersion"], "Resource": "arn:aws:s3:::BUCKET/locks/*"}
  ]
}
```

Export its two variables and `AWS_DEFAULT_REGION` in your shell. This removes every version and every
delete marker under `locks/`, 500 at a time, and nothing else:

```sh
docker compose stop archivist
s3api() {
	docker run --rm -e AWS_ACCESS_KEY_ID -e AWS_SECRET_ACCESS_KEY -e AWS_DEFAULT_REGION \
		amazon/aws-cli:2.37.4 s3api "$@"
}
while :; do
	objects=$(s3api list-object-versions --bucket BUCKET --prefix locks/ --max-keys 500 \
		--no-paginate --query '[Versions, DeleteMarkers][].{Key: Key, VersionId: VersionId}')
	[ "$objects" != "[]" ] || break
	s3api delete-objects --bucket BUCKET --delete "{\"Objects\": $objects, \"Quiet\": true}"
done
docker compose start archivist
```

## The image

The image is this folder's own, the only one Wakeel builds. `pull_policy: build` makes every
`docker compose up` build it, which is quick when nothing changed. It is `restic/restic` plus `ssmget`,
a small Go program in [`ssmget/`](ssmget) that reads the one parameter through Amazon's own library,
built in a stage of its own, and two scripts: [`scripts/archivist`](scripts/archivist), its loop and
its commands, and [`scripts/archivist-key`](scripts/archivist-key), restic's password command.

**Upgrading.** Versions are written only in the [`Dockerfile`](Dockerfile), each an exact tag. Checked
on 2026-12-19: restic `0.20.0`, the newest stable release (2026-11-19), and Go `1.27.5` on Alpine 3.25
for the build stage. A new restic reads the same repository; read its changelog, change the tag, and
`docker compose up -d`.

