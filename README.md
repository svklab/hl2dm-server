# Half-Life 2 Deathmatch Server (2026-v1.1)

**HL2DM dedicated server** (Valve App ID `232370`) on **Debian 13**
(`debian:trixie`) with preloaded SteamCMD and in-game rankings.

Image: [`svk2907/hl2dm-server-2026-v1.1:latest`](https://hub.docker.com/r/svk2907/hl2dm-server-2026-v1.1).
The entrypoint, game volume, `SRCDS_*` interface and graceful shutdown carry over
from v1.0. The bundled `server.cfg`, `mapcycle.txt` and `motd.txt` are byte-identical.

## What's new in v1.1

- **Metamod:Source 1.12 build 1231** (`1.12.0-dev+1231` in the console), **SourceMod 1.12.0.7264** and **SoD Stats 1.0.11**
  for HL2DM. The archives and the ranking plugin are checked against SHA-256
  digests in [`addons-src/prepare.sh`](addons-src/prepare.sh).
- Add-ons ship in `/opt/hl2dm-addons` and are deployed into the game volume on
  first start and when the bundled version changes. Existing SourceMod settings,
  SQLite data and logs are preserved; missing defaults are installed. The image
  ships the 32-bit HL2DM modules and shared SourceMod libraries.
- **SoD Stats chat companion** (`sodstats_chat.smx`): HL2DM does not render the
  SourceMod panels used by SoD Stats for `top10` / `session` / `statsme`; the
  companion plugin prints the same numbers to chat. `sodstats.smx` is unchanged.
- RCON (TCP 27015) is published on `127.0.0.1` in the launch examples and Compose.
  Game UDP ports remain public. Use an SSH tunnel for off-host RCON.
- A volume lock prevents concurrent v1.1 instances from updating the same game
  directory. The build pulls Debian and reruns the APT update even if the base
  digest matches the last build.

## Highlights

- **Fully updated base with a hard gate** — `apt-get full-upgrade` runs at build
  time and the build **fails** if `apt-get -s full-upgrade` still lists anything
  upgradable. A published image cannot silently ship stale packages.
- **Fast container start** — the full SteamCMD self-update (~200 MB) is baked
  into the image at build time and verified. Phase 1 is a version check
  (seconds), not a per-container download.
- **No missing 32-bit libcurl** — `libcurl4t64:i386` and
  `libcurl3t64-gnutls:i386` are installed, so the crash reporter does not print
  `libcurl.so: cannot open shared object file` and `replay_srv.so` loads.
- **No ncurses loader warning** — `libtinfo6:i386` / `libncurses6:i386` plus
  `.so.5` compatibility symlinks satisfy the engine's older ncurses lookup.
- **Two-stage build** — SteamCMD is prepared in a builder stage. `curl` and the
  build-only tooling are not present in the runtime image.
- **Self-healing game content** — a half-finished download (stop, full disk,
  dropped CDN connection) is detected and repaired with one
  `app_update ... validate` instead of failing the start.
- **Precise health probe** — checks that `srcds_linux` is running (not a
  zombie) **and** that it owns the bound game UDP socket, on IPv4 and IPv6.
- **Clean `docker stop` during a content download** — the signal trap is
  installed before the SteamCMD phases and terminates the whole SteamCMD process
  tree, not just the shell wrapper.
- **Graceful shutdown when serving** — `docker stop` → SIGINT → console `quit` →
  exit 0 in a few seconds (no SIGKILL, no exit 137).
- **Fail-fast validation** — ports, tickrate, player count, the `SRCDS_*`
  switches, the volume, its free space and the quoted values are validated
  before SteamCMD is contacted.
- **Fully self-contained** — `server.cfg`, `mapcycle.txt` and `motd.txt` ship in
  the image and are deployed on every start. No config files to mount.
- **Non-root, numeric UID** — runs as `1000:1000` (user `steam`).
- **8-map rotation configured** — 7 official DM maps plus custom `halls3`.
  The `halls3` `.bsp` is a custom map and is **not** shipped by SteamCMD; put it
  in `hl2mp/maps/` on the volume (the entrypoint warns if it is missing).
- **Reliable `SRCDS_MAPCYCLE`** — the generated mapcycle is written atomically,
  so a second start does not fail on the read-only deployed `mapcycle.txt`.

## Quick start

```bash
docker volume create hl2dm_data

docker run -d \
  --name hl2dm-server \
  --restart unless-stopped \
  --env-file /path/to/hl2dm-rcon.env \
  -p 27015:27015/udp \
  -p 127.0.0.1:27015:27015/tcp \
  -p 27005:27005/udp \
  -v hl2dm_data:/home/steam/hl2dm_server \
  svk2907/hl2dm-server-2026-v1.1:latest
```

Or with Compose:

```bash
HL2DM_ENV_FILE=/path/to/hl2dm-rcon.env docker compose up -d
```

Connect your HL2DM client to the server IP on port **27015**.
Set `SRCDS_RCON_PASSWORD` in the private env file to enable RCON. If RCON is
not needed, omit the env-file and TCP port options.

> **The volume is not optional.** Without a mount at
> `/home/steam/hl2dm_server` the ~895 MB of game content lands in the
> container's writable layer and is re-downloaded from scratch every time the
> container is recreated.

## First start

Startup has two labelled phases:

| Phase | What happens | Size | Frequency |
|---|---|---|---|
| `SteamCMD 1/2: self-update` | version check (preloaded at build) | usually nothing | every container start |
| `SteamCMD 2/2: game content` | the HL2DM game content | ~895 MB | first install only |

```
[entrypoint] free space   : 43008 MB on the game volume (need ~1200 MB)
[entrypoint] no game content found - phase 2 downloads ~895 MB, be patient
[entrypoint] SteamCMD 1/2: self-update check (baked into image at build time)
[entrypoint] SteamCMD 2/2: game content - update check (SRCDS_VALIDATE=0, manifest only)
[entrypoint] game content: 15s elapsed, game content 193 MB on disk
[entrypoint] game content: 45s elapsed, game content 768 MB on disk
[entrypoint] content ready: 895 MB at /home/steam/hl2dm_server
[entrypoint] game build   : 10889068
```

A warm start (content already on the volume) reaches `content ready` in well
under a minute and `healthy` shortly after. With `SRCDS_APP_UPDATE=0` and
content already on the volume the server is up in a few seconds and does not
touch the network at all.

If the volume has less free space than the download needs, the entrypoint stops
with

```
[entrypoint] FATAL: /home/steam/hl2dm_server has 812 MB free, 1200 MB required; free space on the volume and start again
```

instead of failing halfway through the transfer.

## Ports

| Port | Protocol | Purpose |
|---|---|---|
| 27015 | UDP | Game traffic |
| 27015 | TCP | RCON (host loopback only) |
| 27005 | UDP | Client (voice) |

Only `27015/udp` is required for clients.

## In-game rankings

Enter `rank`, `top10`, `statsme` or `session` in game chat. `rank` is printed by
SoD Stats itself; `top10` / `statsme` / `session` are printed by the bundled
`sodstats_chat` companion plugin, because HL2DM does not render SourceMod panels.
The SoD Stats build is the
[2023-07-07 GameBanana mirror](https://gamebanana.com/dl/1014583); the BartK
forum attachment snapshot returns HTTP 404. The mirror's archive matches the
documented MD5, and the build checks SHA-256 of the archive and the `.smx`.

Use `meta version`, `sm version`, `sm exts list` and `sm plugins list` in
RCON to verify the installation. SoD Stats uses
`hl2mp/addons/sourcemod/data/sqlite/sourcemod-local.sq3` in the game volume.

## Default settings

| Setting | Value |
|---|---|
| Hostname | `HL2DM Server -- Happy gaming` |
| Gamemode | Deathmatch, free-for-all (`mp_teamplay 0`) |
| Map / rotation | `dm_lockdown`, `dm_overwatch`, `dm_powerhouse`, `dm_resistance`, `dm_runoff`, `dm_steamlab`, `dm_underpass`, `halls3` |
| Starting map | `dm_overwatch` |
| Max players | 12 |
| Frag limit / time limit | 50 / 20 min |
| Region | Europe (`sv_region 3`) |
| RCON | Disabled (no password set) |

## Customising

| Variable | Default | Notes |
|---|---|---|
| `SRCDS_HOSTNAME` | `HL2DM Server -- Happy gaming` | non-ASCII and quotes are supported |
| `SRCDS_MAXPLAYERS` | `12` | validated 1–64 |
| `SRCDS_MAP` | `dm_overwatch` | starting map |
| `SRCDS_MAPCYCLE` | 8 maps above | `\|` separated; regenerates `cfg/mapcycle.txt` |
| `SRCDS_TICKRATE` | `66` | validated 10–1000 |
| `SRCDS_REGION` | `3` | `255` = world |
| `SRCDS_PASSWORD` | — | server password (quoted and escaped) |
| `SRCDS_RCON_PASSWORD` | — | needed for remote admin (quoted and escaped) |
| `SRCDS_PORT` | `27015` | game port |
| `SRCDS_CLIENT_PORT` | `27005` | client port |
| `SRCDS_IP` | `0.0.0.0` | bind address |
| `SRCDS_EXTRA_CVARS` | — | any convars, newline separated |
| `SRCDS_EXTRA_ARGS` | — | extra `srcds_run` arguments (word-split) |
| `SRCDS_VALIDATE` | `0` | `1` = full re-hash of all content on start |
| `SRCDS_APP_UPDATE` | `1` | `0` = skip Steam entirely, start in seconds |
| `SRCDS_STOP_TIMEOUT` | `8` | seconds to wait for the console `quit` |

## Health check and shutdown

The image includes a `HEALTHCHECK`. It is healthy only when `srcds_linux` is
running (and is not a zombie) **and** that exact process owns the bound game UDP
socket on IPv4 or IPv6:

```bash
docker inspect --format '{{.State.Health.Status}}' hl2dm-server
# healthy
docker exec hl2dm-server /home/steam/healthcheck.sh
# healthy: srcds_linux (pid 44) is serving on udp/27015
```

The probe does not just look for "something listening on 27015": the socket
inode is matched against `/proc/<srcds_linux>/fd`, so a stuck engine cannot be
masked by an unrelated socket. While the entrypoint is downloading or validating
content the container is `unhealthy` on purpose (state `installing`).

The start period is **1800 s** because a first install downloads ~895 MB. During
the start period the probe runs every **10 s** (`start_interval`), so a warm
start reports healthy quickly. If your Steam CDN is slower than 30 minutes,
override the period:

```bash
docker run --health-start-period=3600s ...
```

or in Compose:

```yaml
healthcheck:
  start_period: 3600s
```

`STOPSIGNAL` is `SIGINT`. The entrypoint translates the stop signal into the
console command `quit` on a pseudo-terminal; after `SRCDS_STOP_TIMEOUT` seconds
the process tree is terminated. Compose uses `stop_grace_period: 15s`.

## Volumes and permissions

The named volume is created with the ownership of the image directory, so the
default user (UID/GID 1000) can write to it. If you use a bind mount instead,
make the host directory writable by UID/GID 1000:

```bash
mkdir -p /srv/hl2dm
sudo chown -R 1000:1000 /srv/hl2dm

docker run -d \
  --name hl2dm-server \
  --restart unless-stopped \
  --env-file /path/to/hl2dm-rcon.env \
  -p 27015:27015/udp -p 127.0.0.1:27015:27015/tcp -p 27005:27005/udp \
  -v /srv/hl2dm:/home/steam/hl2dm_server \
  svk2907/hl2dm-server-2026-v1.1:latest
```

The entrypoint checks this up front and prints the exact `chown` UID/GID if the
directory is not writable.

## Security

- Runs as the non-root user `steam`, numeric `1000:1000`.
- The default configs are root-owned and read-only (`0444`) in
  `/opt/hl2dm-defaults`; the game process cannot modify its own defaults.
- `curl` and `unzip` are used in the builder stage. The runtime has no APT
  package lists and includes SourceMod's plugin compiler for administrators.
- `docker-compose.yml` sets `no-new-privileges:true`, drops all capabilities
  (`cap_drop: ALL`; binding 27015 as a non-root user needs none), enables `init`
  for orphan reaping and caps the json-file log at 3 × 10 MB.
- The health probe reads `/proc` only; it needs no extra privileges.
- No secrets are baked into the image.

## Privacy

The image itself contains no telemetry. On start it contacts Steam to check
SteamCMD and the game content, and the server heartbeats to Steam while it runs
— both are required for a public HL2DM server. With `SRCDS_APP_UPDATE=0` the
container does not contact Steam for content.

## Troubleshooting

| Symptom | Cause / fix |
|---|---|
| `permission denied` on the volume | Bind mount not writable by UID/GID 1000; `chown -R 1000:1000` the host directory. |
| `... MB free, 1200 MB required` | The content volume is too small for a first install; free space or use a bigger volume. |
| `game content is incomplete after the update - running a full validation to repair it` | Informational: an interrupted download was detected and is being repaired. |
| `no game content found` and a long download | First install; ~895 MB. Watch `docker logs -f hl2dm-server`. |
| Container `unhealthy` for a long time | First install still running, or the CDN is very slow; raise `--health-start-period`. |
| `udp port 27015 is bound, but not by srcds_linux` | The engine is hung or still initialising; check the log above and restart the container. |
| `srcds_linux is not running` | A bad `SRCDS_MAP` or a crash can stop the server; check the log above. |
| `unknown command "sv_maxunlag"` etc. | Four legacy convars inherited from Valve's stock `server.cfg`; harmless. |
| `Couldn't exec banned_user.cfg` | `run.sh` creates empty ban files on every start; if you see this, the volume is read-only. |
| `libcurl.so: cannot open shared object file` | You are running the 2026-10-v1 image; fixed since 2026-v1.0. |
| `WARNING: Failed to load 32-bit libtinfo.so.5 or libncurses.so.5` | You are running the 2026-10-v1 image; fixed since 2026-v1.0. |
| `Error loading cfg/vscript_convar_allowlist.txt` | The game content does not ship that file; VScript still starts and maps load normally. |
| `map <name>.bsp not found` | The map is not in the volume or a VPK. Add the `.bsp` to `hl2mp/maps` or remove it from `SRCDS_MAPCYCLE`. |
| `cannot create .../mapcycle.txt: Permission denied` | You are running the 2026-10-v1 image (fixed by the atomic mapcycle replace). |
| `setlocale('en_US.UTF-8') failed` | Not expected: `en_US.UTF-8` is generated in the image. |
| `assert_*.dmp` / `Trying to close low level socket support` at shutdown | Source engine shutdown noise; the server still exits 0 and the dumps are written to `/tmp/dumps`. |
| Server exits 130 during install | Expected after `docker stop` while SteamCMD is downloading. Restart resumes. |

## Build from source

```bash
git clone https://github.com/svklab/hl2dm-server.git
cd hl2dm-server

make build    # fresh Debian image and package indexes, add-on checksums verified
make lint ENV_FILE=/dev/null  # hadolint + shellcheck
make test ENV_FILE=/dev/null  # image smoke test; no game content or RCON credentials needed
```

`make build` pulls the current `debian:trixie`, records its digest and builds
against that exact base. APT runs without a cached build layer. The build aborts
if any installed package is still upgradable. To select a specific base snapshot:

```bash
make build-image BASE_DIGEST=sha256:...
```

`make release` pushes the image with full provenance and an SBOM attached
(`--provenance=mode=max --sbom=true`).

`steamcmd.sh` is 32-bit on x86-64, hence the i386 multiarch libraries in both
build stages. At runtime the game modules need the i386 C++ runtime, libgcc,
zlib and libcurl.

## Image details

| | |
|---|---|
| Image | `svk2907/hl2dm-server-2026-v1.1:latest` |
| Base | `debian:trixie` (Debian 13) |
| Base packages | fully upgraded at build, build fails if anything is left upgradable |
| Architecture | `linux/amd64` |
| Build | two-stage: SteamCMD builder + runtime |
| SteamCMD | preloaded and self-updated at build (verified) |
| Game content | ~895 MB, downloaded at runtime into the volume |
| Steam App ID | `232370` |
| Runs as | `1000:1000` (`steam`, non-root) |
| Data directory | `/home/steam/hl2dm_server` |
| Defaults | `/opt/hl2dm-defaults` (read-only) |
| Add-on staging | `/opt/hl2dm-addons` (read-only to the server user) |
| Entrypoint | `/home/steam/run.sh` |
| Stop signal | `SIGINT` → console `quit` → exit 0 |
| Health check | `srcds_linux` + its bound UDP socket, IPv4/IPv6, 30 s interval, 10 s start interval, 1800 s start period |
| Extra 32-bit libs | `libcurl4t64:i386`, `libcurl3t64-gnutls:i386`, `libtinfo6:i386`, `libncurses6:i386` |
| Build info | `docker run --rm --entrypoint cat <image> /etc/hl2dm-release` |

## Release history

### 2026-12-04 — `2026-v1.1`

- In-game rankings, versioned add-on deployment, `debian:trixie` package refresh,
  corrected base digest recording, and loopback-only RCON examples.

### 2026-11-28 — `2026-v1.0` refresh

- Rebuilt on Debian 13.8 with `apt-get full-upgrade` and a hard
  "nothing upgradable" gate.
- Fixed the 32-bit runtime as before; no functional change to the game.
- SteamCMD self-update verified at build; container start no longer depends on
  a silent best-effort step.
- Entrypoint: free-space check, automatic repair of an interrupted install,
  exponential retry backoff (5/15/30 s), `game build` in the startup log,
  `mapcycle.txt` loaded without the `cfg/cfg` warning.
- Health probe: socket inode matched against `srcds_linux`.
- `USER 1000:1000`, `/etc/hl2dm-release`, base digest label.
- Compose: `init`, `cap_drop: ALL`, log rotation, health `start_interval`.
- Docs refreshed; measured sizes and CVE status.

### 2026-11-10 — `2026-v1.0`

- Two-stage build (SteamCMD preloaded), i386 libcurl, ncurses compatibility
  symlinks, improved health probe, graceful stop during install, cvar quoting,
  mapcycle written atomically, volume/permission checks, OCI labels.

### 2026-10-xx — `2026-10-v1`

- First public image: single-stage build, SteamCMD self-update at build,
  `server.cfg`/`mapcycle.txt`/`motd.txt` deployed from the image.

## Upgrading

Pull v1.1 and recreate the container with the existing `hl2dm_data` volume and
the same RCON env file. Back up any existing `hl2mp/addons` before the upgrade.

```bash
docker pull svk2907/hl2dm-server-2026-v1.1:latest
docker stop hl2dm-server
docker rm hl2dm-server

docker run -d \
  --name hl2dm-server \
  --restart unless-stopped \
  --env-file /path/to/hl2dm-rcon.env \
  -p 27015:27015/udp -p 127.0.0.1:27015:27015/tcp -p 27005:27005/udp \
  -v hl2dm_data:/home/steam/hl2dm_server \
  svk2907/hl2dm-server-2026-v1.1:latest
```

The entrypoint redeploys `server.cfg`, `mapcycle.txt` and `motd.txt` from the
image on every start (same content as before), so no manual config migration is
needed. To roll back, stop v1.1 and move its `hl2mp/addons` directory aside
on the volume (or restore the pre-upgrade addon backup) before recreating with
`svk2907/hl2dm-server-2026-v1.0:latest`. The `.vdf` would otherwise still load
Metamod from the shared volume. Keep the moved directory for its SQLite data.

## Notes

- Requires an `amd64` (x86-64) host — the 32-bit Source engine binary is not
  available for arm64.
- Allow at least 2.5 GB for the image, game volume and SteamCMD staging.
- `cfg/mapcycle.txt` is regenerated from the image default on every start; to
  add a map copy the `.bsp` into `hl2mp/maps/` and list it in `SRCDS_MAPCYCLE`.
- `motd.txt` contains third-party widgets (a Bitcoin chart and a visitor
  counter) from the original configuration. They are unchanged.
- Half-Life 2 and HL2DM are trademarks of Valve Corporation. This project is not
  affiliated with or endorsed by Valve. Game content is downloaded anonymously
  via SteamCMD at runtime and requires no host game licence.
