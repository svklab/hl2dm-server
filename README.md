# Half-Life 2 Deathmatch Server

Dedicated **HL2DM** server (Valve App ID `232370`) in Docker: Debian 13, preloaded
SteamCMD, Metamod:Source + SourceMod + SoD Stats, and a small chat plugin that
prints the ranking commands to chat because HL2DM cannot render SourceMod panels.

- Image: `svk2907/hl2dm-server-2026-v2.0:latest`
- Base: `debian:trixie`, `linux/amd64`, runs as `1000:1000` (non-root)
- Updated Steam HL2DM server: build 11345306 (16 December 2026)
- Game content: ~1 GB on disk (~810 MB download), fetched by SteamCMD into a
  volume on first start
- Add-ons: Metamod:Source 1.12 (build 1231), SourceMod 1.12.0 (build 7264),
  SoD Stats 1.0.11, `sodstats_chat` 1.0.0 (checksums verified at build)

## Quick start

```bash
docker volume create hl2dm_data

docker run -d --name hl2dm-server --restart unless-stopped \
  --init \
  --security-opt no-new-privileges:true --cap-drop ALL \
  --pids-limit 256 --memory 2g \
  -p 27015:27015/udp \
  -p 127.0.0.1:27015:27015/tcp \
  -p 27005:27005/udp \
  -v hl2dm_data:/home/steam/hl2dm_server \
  svk2907/hl2dm-server-2026-v2.0:latest
```

Compose equivalent:

```yaml
services:
  hl2dm:
    image: svk2907/hl2dm-server-2026-v2.0:latest
    container_name: hl2dm-server
    restart: unless-stopped
    init: true
    stop_signal: SIGINT
    stop_grace_period: 15s
    ports:
      - "27015:27015/udp"
      - "127.0.0.1:27015:27015/tcp"
      - "27005:27005/udp"
    volumes:
      - hl2dm_data:/home/steam/hl2dm_server
    security_opt:
      - no-new-privileges:true
    cap_drop:
      - ALL
    pids_limit: 256
    mem_limit: 2g
    logging:
      driver: json-file
      options: { max-size: "10m", max-file: "3" }

volumes:
  hl2dm_data:
```

Connect to `<server-ip>:27015`. The volume is not optional: without it the game
content is re-downloaded on every container recreation.

## Ports

| Port | Proto | Purpose |
|---|---|---|
| 27015 | UDP | game traffic (required for players) |
| 27015 | TCP | RCON — publish on `127.0.0.1` only |
| 27005 | UDP | client/voice |

## Player commands

Type in game chat. `top10` / `top`, `statsme` and `session` are caught before
they reach public chat and answered privately, so the `!` or `/` prefix is
optional. `rank` is printed by SoD Stats itself; who sees it is set by
`sm_stats_displaymode` (0 = everyone, 1 = requester only, 2 = chat).

| Command | What it shows |
|---|---|
| `rank` | your place in the overall ranking and points |
| `top10` / `top` | top 10 players: points and K/D |
| `statsme` | all-time stats: points, kills/deaths, K/D, headshots, accuracy, time played |
| `session` | stats since you joined: kills/deaths, K/D, time in game |

Examples: `top10`, `!top10`, `/top10`, `statsme`, `!statsme`, `/session`.
Stats are stored in
`hl2mp/addons/sourcemod/data/sqlite/sourcemod-local.sq3` inside the volume, so
they survive container updates. If the server has just started,
`top10`/`statsme` may answer that the stats database is not ready yet — try
again in a few seconds.

## Configuration

All settings are environment variables; configs are deployed from the image on
every start, so nothing has to be mounted.

| Variable | Default | Notes |
|---|---|---|
| `SRCDS_HOSTNAME` | `HL2DM Server -- Happy gaming` | UTF-8 and quotes supported |
| `SRCDS_MAXPLAYERS` | `12` | 1–64 |
| `SRCDS_MAP` | `dm_overwatch` | starting map |
| `SRCDS_MAPCYCLE` | 8-map default | `\|`-separated, regenerates `cfg/mapcycle.txt` |
| `SRCDS_TICKRATE` | `66` | 10–1000 |
| `SRCDS_REGION` | `3` | Europe; `255` = world |
| `SRCDS_PASSWORD` | — | server password |
| `SRCDS_RCON_PASSWORD` | — | enables RCON; keep it in a private env file |
| `SRCDS_PORT` | `27015` | game port |
| `SRCDS_CLIENT_PORT` | `27005` | client port |
| `SRCDS_IP` | `0.0.0.0` | bind address |
| `SRCDS_EXTRA_CVARS` | — | extra convars, one per line |
| `SRCDS_EXTRA_ARGS` | — | extra `srcds_run` arguments |
| `SRCDS_VALIDATE` | `0` | `1` = re-hash all content on start |
| `SRCDS_APP_UPDATE` | `1` | `0` = skip Steam, start from existing content |
| `SRCDS_STOP_TIMEOUT` | `8` | seconds to wait for a graceful `quit` |

`SRCDS_MAP` and every entry of `SRCDS_MAPCYCLE` are limited to letters, digits,
`_` and `-` (max 64 characters); `SRCDS_IP` accepts an IPv4/IPv6 address or
hostname. Invalid values stop the container before SteamCMD runs.

Defaults in game: deathmatch free-for-all (`mp_teamplay 0`), 12 players, frag
limit 50, time limit 20 min, rotation
`dm_lockdown`, `dm_overwatch`, `dm_powerhouse`, `dm_resistance`, `dm_runoff`,
`dm_steamlab`, `dm_underpass`, `halls3` (custom map, not shipped by SteamCMD —
put the `.bsp` into `hl2mp/maps/` or drop it from the cycle).

## Game updates in v2.0

SteamCMD updates app 232370 on container startup. Online startup requires
matching PatchVersion and ServerVersion at least `11345306` (16 December 2026).
Newer releases are accepted. The minimum build is declared once as
`HL2DM_MIN_VERSION`, passed to the entrypoint and recorded in
`/etc/hl2dm-release`. Offline mode skips the minimum version check. Game files
remain on the volume. Back it up before upgrading.

Docker health checks the process and UDP socket. To check Steam compatibility
separately, run `sh check-version.sh hl2dm-server` on the host (Docker, curl,
Python 3). Exit status: 0 current, 1 outdated, 2 unavailable. If outdated,
restart the container during a maintenance window with updates enabled and
check the version again. No automatic restart interrupts active players.

## First start and updates

| Phase | What happens | Size |
|---|---|---|
| `SteamCMD 1/2` | version check (SteamCMD is baked into the image) | seconds |
| `SteamCMD 2/2` | game content download/update | ~810 MB download, ~1 GB on disk first time |

A warm start reaches `content ready` in under a minute. An interrupted download
is detected and repaired with `app_update ... validate`. The entrypoint checks
free space (needs ~1200 MB for a first install) before downloading.

## Health and logs

```bash
docker inspect --format '{{.State.Health.Status}}' hl2dm-server   # healthy
docker logs -f hl2dm-server
```

The container is healthy only when `srcds_linux` is running and owns the bound
UDP socket on 27015. While the entrypoint installs or validates content the
probe exits 1 (`state installing`): Docker reports `starting` during the 1800 s
start period with a 10 s probe interval, and `unhealthy` only if the install
outlasts it. `docker stop` sends SIGINT, the entrypoint issues the console
`quit`, and the server exits cleanly (no SIGKILL).

Logs are capped at 3 × 10 MB with Compose. Game logs are written to the volume.

## RCON (admins)

Set `SRCDS_RCON_PASSWORD` in a private env file (`chmod 600`) and keep TCP 27015
on loopback. From another machine use an SSH tunnel:

```bash
ssh -L 27015:127.0.0.1:27015 user@server
```

Useful RCON commands: `status`, `meta version`, `sm version`, `sm plugins list`,
`sm exts list`, `changelevel <map>`.

## Security

- Non-root `1000:1000`; the image does not need capabilities and the examples
  drop them all (`--cap-drop ALL`, `no-new-privileges`).
- Config defaults are root-owned and read-only (`0444`) in `/opt/hl2dm-defaults`;
  the game process cannot rewrite its own configs.
- SUID/SGID bits are cleared from the runtime image; the server needs none.
- `SRCDS_MAP`, `SRCDS_MAPCYCLE` entries and `SRCDS_IP` are validated before
  SteamCMD runs; shell metacharacters are rejected.
- No secrets are baked into the image; the RCON password comes from the env file.
- `read_only: true` is **not** supported: SteamCMD self-updates into
  `/home/steam/steamcmd` and the entrypoint writes its state/FIFO to
  `/home/steam` at every start.
- Docker-published ports bypass ufw rules, so rate-limit the game UDP ports on
  the host if the server is exposed to the internet.

## Troubleshooting

| Symptom | Fix |
|---|---|
| `permission denied` on a bind mount | `chown -R 1000:1000 /srv/hl2dm` |
| `... MB free, 1200 MB required` | free space on the volume |
| `game content is incomplete ... repair` | informational: interrupted download is being fixed |
| long `unhealthy` on first start | ~810 MB download; raise `--health-start-period` if the CDN is slow |
| `udp port 27015 is bound, but not by srcds_linux` | engine hung or still starting; check logs, restart |
| `map <name>.bsp not found` | map not on the volume; add the `.bsp` or remove it from the cycle |
| `Couldn't exec banned_user.cfg` | volume is read-only; it must be writable by UID 1000 |
| `unknown command "sv_maxunlag"` | harmless legacy convars from Valve's stock config |
| `assert_*.dmp` on shutdown | engine noise; the server still exits 0 |

## Build from source

```bash
git clone https://github.com/svklab/hl2dm-server.git
cd hl2dm-server

make build                     # current debian:trixie + full package upgrade
make lint ENV_FILE=/dev/null   # hadolint + shellcheck
make test ENV_FILE=/dev/null   # image smoke test, no game content needed
make release                   # push with provenance + SBOM
```

The build fails if any installed package is still upgradable, so a published
image cannot silently ship stale packages. Add-on archives are verified against
SHA-256 digests in `addons-src/prepare.sh`.

## Image details

| | |
|---|---|
| Image | `svk2907/hl2dm-server-2026-v2.0:latest` |
| Base | `debian:trixie` (Debian 13), fully upgraded at build |
| Architecture | `linux/amd64` |
| Steam App ID | `232370` |
| Steam HL2DM build | `11345306` (16 Dec 2026) minimum, checked online at startup |
| User | `1000:1000` (`steam`) |
| Data / volume | `/home/steam/hl2dm_server` |
| Defaults | `/opt/hl2dm-defaults`, `/opt/hl2dm-addons` (read-only) |
| Stop signal | `SIGINT` → console `quit` → exit 0 |
| Build info | `docker run --rm --entrypoint cat <image> /etc/hl2dm-release` |

## Upgrade and rollback

```bash
docker pull svk2907/hl2dm-server-2026-v2.0:latest
docker stop hl2dm-server && docker rm hl2dm-server
# re-run the docker run/compose command with the same volume and env file
```

Add-ons are redeployed when the bundled version changes; SourceMod settings,
SQLite stats and logs are preserved. To roll back, move `hl2mp/addons` aside (or
restore a backup) before starting the older image — Metamod is loaded from the
shared volume.

## Notes

- `amd64` only (the Source engine binary is 32-bit x86).
- Allow at least 2.5 GB for the image, volume and SteamCMD staging.
- `motd.txt` keeps the third-party widgets from the original configuration.
- Half-Life 2 and HL2DM are trademarks of Valve Corporation. This project is not
  affiliated with or endorsed by Valve; game content is downloaded anonymously
  through SteamCMD at runtime.
