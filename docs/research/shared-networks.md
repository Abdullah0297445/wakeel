# Can separate Compose projects share a network without a setup script?

Issue: [#6](https://github.com/Abdullah0297445/wakeel/issues/6).

## Answer

Yes. Compose alone can do it, in two ways:

- **Same name everywhere.** Every project declares the network with the same fixed `name:`. None marks it `external`. The first project to start creates it. The others join it. There is no start order.
- **One owner.** One project declares the network. The others mark it `external: true`. The owner must start first. If it does not, the others fail at once with a clear error.

In both ways, `down` and `down -v` in one project never remove a network that another project is using. Neither removes another project's volumes, as long as no volume `name:` is shared between projects.

Recommendation: **same name everywhere**, for both the proxy network and the data network. It needs no start order. See [Recommendation](#recommendation) for what it gives up.

## What the docs say

Network `name:`, from the [networks reference](https://docs.docker.com/reference/compose-file/networks/):

> The name is used as is and is not scoped with the project name.

Network `external`, from the same page:

> Compose doesn't attempt to create these networks, and returns an error if one doesn't exist.

The [networking how-to](https://docs.docker.com/compose/how-tos/networking/) says:

> External networks are particularly useful when services in separate Compose projects need to communicate.

It also says the external network "must exist before you run `docker compose up`". Its own example makes it with `docker network create`. That is the setup step this ticket wants gone.

What `down` removes, from the [down reference](https://docs.docker.com/reference/cli/docker/compose/down/):

> By default, the only things removed are: Containers for services defined in the Compose file. Networks defined in the networks section of the Compose file. The default network, if one is used.

> Networks and volumes defined as external are never removed.

`-v` adds: "Remove named volumes declared in the "volumes" section of the Compose file and anonymous volumes attached to containers".

Volume `name:`, from the [volumes reference](https://docs.docker.com/reference/compose-file/volumes/):

> The name is used as is and is not scoped with the stack name.

Both references say Compose labels what it creates with `com.docker.compose.project`. The docs do not say how `down` uses that label. The experiments below show it.

## How it was checked

- Docker Engine 29.9.1, Docker Compose v5.6.0.
- Throwaway projects, each in its own folder, run with plain `docker compose up -d` and `docker compose down` in that folder.
- Every service is `busybox` running `sleep 3600`. Reaching another project is checked with `ping` by service name.
- Every project, network and volume name starts with `r4-`. All were removed at the end.
- Below, lines about containers creating, starting, stopping and being removed are left out. Every other line is exactly what Compose printed. `[exit N]` is the exit code.

## Experiment A: the same fixed name in two projects

`a/one/compose.yaml`:

```yaml
name: r4-a-one
services:
  one:
    image: busybox:1.37
    command: sleep 3600
    init: true
    networks: [shared]
    volumes: [data:/data]
networks:
  shared:
    name: r4-a-shared
volumes:
  data:
```

`a/two/compose.yaml` is the same with `one` changed to `two`.

### A1. Start `one`, then `two`

```text
$ (a/one) docker compose up -d
 Volume r4-a-one_data Created
 Network r4-a-shared Created
[exit 0]

$ (a/two) docker compose up -d
time="2026-12-20T13:19:04+00:00" level=warning msg="a network with name r4-a-shared exists but was not created for project \"r4-a-two\".\nSet `external: true` to use an existing network"
 Volume r4-a-two_data Created
[exit 0]
```

`docker network ls` showed one network, `r4-a-shared`, labelled `project=r4-a-one`. `ping two` from `one` and `ping one` from `two` both answered.

The second project **joins with a warning**. It does not fail.

### A2. Start `two`, then `one`

```text
$ (a/two) docker compose up -d
 Network r4-a-shared Created
[exit 0]

$ (a/one) docker compose up -d
time="2026-12-20T13:19:12+00:00" level=warning msg="a network with name r4-a-shared exists but was not created for project \"r4-a-one\".\nSet `external: true` to use an existing network"
[exit 0]
```

The network was now labelled `project=r4-a-two`. `ping two` from `one` answered. **Either start order works.** The network belongs to whichever project started first.

### A3. `down` in the creator while the other runs

```text
$ (a/one) docker compose down
 Network r4-a-shared Removing
 Network r4-a-shared Resource is still in use
[exit 0]
```

The network stayed. `two` kept running on it. `up -d` in `one` again joined it with no warning, because the label still names `one`.

### A4. `down` in the other project while the creator runs

```text
$ (a/two) docker compose down
[exit 0]
```

Only the container went. Compose did not even try to remove the network.

### A5. Both down

Other project first, creator second: the creator's `down` removes the network.

```text
$ (a/one) docker compose down
 Network r4-a-shared Removing
 Network r4-a-shared Removed
[exit 0]
```

Creator first, other project second: the creator's `down` prints `Resource is still in use`. The other project's `down` does not touch the network. So **the network is left behind** with no containers. Running `down` in the creator again removes it:

```text
$ (a/one) docker compose down
 Network r4-a-shared Removing
 Network r4-a-shared Removed
[exit 0]
```

### A6. A different setting under the same name

A third project declared the same name with `internal: true` and started while the network existed:

```text
$ (a/three) docker compose up -d
time="2026-12-20T13:19:13+00:00" level=warning msg="a network with name r4-a-shared exists but was not created for project \"r4-a-three\".\nSet `external: true` to use an existing network"
[exit 0]
```

`docker network inspect` then showed `internal=false`. The setting was **silently ignored**. The network keeps the settings of the project that created it.

A fourth project used the same `name:` under another key (`edge:` in place of `shared:`). It joined with the same warning.

### A7. The network goes while another project is only stopped

`one` was stopped with `docker compose stop`. Then `down` in `two`, the creator, removed the network, because no running container was on it. Then:

```text
$ (a/one) docker compose start
Error response from daemon: failed to set up container networking: network ff43715294997c352f21c65c34bff704a0733063e3f27dcb306b3729c700e3de not found
[exit 1]

$ (a/one) docker compose up -d
 Network r4-a-shared Created
Error response from daemon: failed to set up container networking: network ff43715294997c352f21c65c34bff704a0733063e3f27dcb306b3729c700e3de not found
[exit 1]
```

A stopped container remembers the old network by its ID. `up -d` makes a new network but does not recreate the container. Experiment B shows the fix.

## Experiment B: one owner, the others external

`b/owner/compose.yaml`:

```yaml
name: r4-b-owner
services:
  owner:
    image: busybox:1.37
    command: sleep 3600
    init: true
    networks: [proxy]
    volumes: [data:/data]
networks:
  proxy:
    name: r4-b-proxy
volumes:
  data:
```

`b/user/compose.yaml`:

```yaml
name: r4-b-user
services:
  user:
    image: busybox:1.37
    command: sleep 3600
    init: true
    networks: [proxy]
    volumes: [data:/data]
networks:
  proxy:
    name: r4-b-proxy
    external: true
volumes:
  data:
```

### B1. The external user starts first

```text
$ (b/user) docker compose up -d
network r4-b-proxy declared as external, but could not be found
[exit 1]
```

Nothing was created. **It fails at once.**

### B2. Owner first, then user

```text
$ (b/owner) docker compose up -d
 Network r4-b-proxy Created
 Volume r4-b-owner_data Created
[exit 0]

$ (b/user) docker compose up -d
 Volume r4-b-user_data Created
[exit 0]
```

No warning. `ping owner` from `user` answered.

### B3. `down` and `down -v` in the owner while the user runs

```text
$ (b/owner) docker compose down
 Network r4-b-proxy Removing
 Network r4-b-proxy Resource is still in use
[exit 0]

$ (b/owner) docker compose up -d
[exit 0]

$ (b/owner) docker compose down -v
 Network r4-b-proxy Removing
 Volume r4-b-owner_data Removing
 Network r4-b-proxy Resource is still in use
 Volume r4-b-owner_data Removed
[exit 0]
```

The network stayed and the user kept running. `down -v` removed only the owner's own volume. `r4-b-user_data` was untouched.

### B4. `down -v` in the user, then `down` in the owner

```text
$ (b/user) docker compose down -v
 Volume r4-b-user_data Removing
 Volume r4-b-user_data Removed
[exit 0]

$ (b/owner) docker compose down
 Network r4-b-proxy Removing
 Network r4-b-proxy Removed
[exit 0]
```

The user never touches the external network. The owner removes it once nobody is on it.

### B5. The owner removes the network while the user is only stopped

The user was stopped. The owner ran `down` (network removed) and `up -d` (new network). Then in the user:

```text
$ (b/user) docker compose start
Error response from daemon: failed to set up container networking: network 79b22d443284ee67fc2a7c12fc1fb6cdbac3edd009d5caff97fb791d01042287 not found
[exit 1]

$ (b/user) docker compose up -d
Error response from daemon: failed to set up container networking: network 79b22d443284ee67fc2a7c12fc1fb6cdbac3edd009d5caff97fb791d01042287 not found
[exit 1]

$ (b/user) docker compose up -d --force-recreate
 Container r4-b-user-user-1 Recreate
 Container r4-b-user-user-1 Recreated
[exit 0]
```

This is the same failure as A7. `docker compose up -d --force-recreate` fixes it. `ping owner` answered after it.

## Experiment C: `down -v` never reaches into another project

### C1. Networks

With experiment A's files, `down -v` in the project that did not create `r4-a-shared` removed only its own container and its own volume `r4-a-two_data`. It did this both while the creator ran and while the creator was stopped. The network and `r4-a-one_data` stayed. Experiment B showed the same for an external network.

### C2. A volume with the same fixed name in two projects

This is the one unsafe case found. Two projects declared one volume, neither `external`:

```yaml
volumes:
  shared:
    name: r4-c-vol
```

`r4-c-one` started, wrote a file to the volume and ran `down` (no `-v`). Then:

```text
$ (c/two) docker compose up -d
time="2026-12-20T13:19:34+00:00" level=warning msg="volume \"r4-c-vol\" already exists but was created for project \"r4-c-one\" (expected \"r4-c-two\"). Use `external: true` to use an existing volume"
[exit 0]

$ (c/two) docker compose exec two cat /data/file
kept
[exit 0]

$ (c/two) docker compose down -v
 Volume r4-c-vol Removing
 Volume r4-c-vol Removed
[exit 0]
```

**`down -v` in `r4-c-two` deleted the volume `r4-c-one` created.** Networks are protected by the project label. Volumes with a fixed `name:` are not.

When `r4-c-one` was running, the same `down -v` printed `Volume r4-c-vol Resource is still in use` and the data survived. A running container is the only thing that saved it.

### C3. The same volume marked `external` in the second project

```text
$ (c/three) docker compose down -v
[exit 0]
```

No volume line at all. The volume and its file stayed.

### C4. Project-scoped volumes

A volume with no `name:` gets the project name in front, such as `r4-a-one_data`. In every run above, `down -v` in one project removed only volumes with its own prefix.

## One more finding: an unused network is not created

A project that declares a network no service joins does not create it. A test project declared `r4-d-proxy` (used) and `r4-d-data` (unused). `up -d` printed only `Network r4-d-proxy Created`. So in the one-owner way, the owner must have a service on the network it owns.

## Recommendation

Declare each shared network with the same fixed `name:` in every project that uses it, and mark it `external` in none:

```yaml
networks:
  proxy:
    name: wakeel_proxy
```

The names here are examples.

- Traefik and every app declare the proxy network this way.
- Metabase and every app's Postgres service declare the data network this way.
- **Start order: none.** Any folder can run `docker compose up -d` first. The first one creates the network. The rest join it.
- `down` and `down -v` in one project never remove a network another project is on.

What it gives up:

- **A warning on most starts.** `up` in every project that did not create the network prints `a network with name ... exists but was not created for project ...`. It is expected and changes nothing.
- **The first project sets the network's settings.** A different setting in a later project is silently ignored (A6). So every project declares the shared network the same way: `name:` and nothing else.
- **Who owns the network depends on who started first.** Only that project's `down` removes it, and only when no container is on it. The network can stay after all its projects are down (A5). It is empty and harmless. `docker network rm` removes it.
- **A stopped project can lose its network.** If the network is removed while a project is only stopped, that project's `start` and `up -d` fail with `network <id> not found`. Run `docker compose up -d --force-recreate` in it (B5). The one-owner way has the same gap.

Why not one owner:

- The proxy network has a natural owner: Traefik. That would add one rule: start Traefik before any app.
- The data network has no good owner. Compose only creates a network that one of the owner's services joins. Metabase is the only candidate. Then every app could start only after Metabase, and an app would fail to start for want of a tool that only reads it.
- Using one owner for the proxy network and the same name for the data network means two rules to learn, not one.

Keep for volumes:

- Never give two projects the same volume `name:` unless all but one mark it `external: true`. Otherwise `down -v` in one project can delete another project's data (C2).
- A volume with no `name:` is scoped to its project and is always safe.
