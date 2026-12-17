# Half-Life 2 Deathmatch Server (2026-v2.0)

Dedicated **HL2DM** server (App ID `232370`) in Docker: Debian 13, preloaded
SteamCMD, Metamod:Source, SourceMod and in-game rankings.

- Image: `svk2907/hl2dm-server-2026-v2.0:latest`
- Base `debian:trixie`, `linux/amd64`, non-root `1000:1000`
- Updated Steam HL2DM server: build 11345306 (16 December 2026)
- Game content ~1 GB on disk (~810 MB download), fetched into a volume on first start
- Add-ons: Metamod:Source 1.12 (1231), SourceMod 1.12.0 (7264), SoD Stats 1.0.11,
  `sodstats_chat` companion (checksums verified at build)

## Quick start

```bash
docker volume create hl2dm_data

docker run -d --name hl2dm-server --restart unless-stopped \
  --init --security-opt no-new-privileges:true --cap-drop ALL \
  --pids-limit 256 --memory 2g \
  -p 27015:27015/udp \
  -p 127.0.0.1:27015:27015/tcp \
  -p 27005:27005/udp \
  -v hl2dm_data:/home/steam/hl2dm_server \
  svk2907/hl2dm-server-2026-v2.0:latest
```

Compose:

```yaml
services:
  hl2dm:
    image: svk2907/hl2dm-server-2026-v2.0:latest
    container_name: hl2dm-server
    restart: unless-stopped
    init: true
    stop_signal: SIGINT
    ports:
      - "27015:27015/udp"
      - "127.0.0.1:27015:27015/tcp"
      - "27005:27005/udp"
    volumes:
      - hl2dm_data:/home/steam/hl2dm_server
    security_opt: [ no-new-privileges:true ]
    cap_drop: [ ALL ]
    pids_limit: 256
    mem_limit: 2g
    logging:
      driver: json-file
      options: { max-size: "10m", max-file: "3" }

volumes:
  hl2dm_data:
```

Connect to `<server-ip>:27015`. The volume is required — otherwise the game
content is re-downloaded on every container recreation.

## Ports

| Port | Proto | Purpose |
|---|---|---|
| 27015 | UDP | game traffic (required) |
| 27015 | TCP | RCON, bind to `127.0.0.1` only |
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

Examples: `top10`, `!top10`, `/top10`, `statsme`, `!statsme`, `/session`. Stats are stored in
`hl2mp/addons/sourcemod/data/sqlite/sourcemod-local.sq3` on the volume and
survive updates.

## Configuration

| Variable | Default | Notes |
|---|---|---|
| `SRCDS_HOSTNAME` | `HL2DM Server -- Happy gaming` | UTF-8 supported |
| `SRCDS_MAXPLAYERS` | `12` | 1–64 |
| `SRCDS_MAP` | `dm_overwatch` | starting map |
| `SRCDS_MAPCYCLE` | 8-map default | `\|`-separated |
| `SRCDS_TICKRATE` | `66` | 10–1000 |
| `SRCDS_REGION` | `3` | Europe, `255` = world |
| `SRCDS_PASSWORD` | — | server password |
| `SRCDS_RCON_PASSWORD` | — | enables RCON (use a private env file) |
| `SRCDS_PORT` / `SRCDS_CLIENT_PORT` | `27015` / `27005` | |
| `SRCDS_IP` | `0.0.0.0` | bind address |
| `SRCDS_EXTRA_CVARS` / `SRCDS_EXTRA_ARGS` | — | extra convars / launch args |
| `SRCDS_VALIDATE` | `0` | `1` = re-hash content on start |
| `SRCDS_APP_UPDATE` | `1` | `0` = skip Steam, start fast |
| `SRCDS_STOP_TIMEOUT` | `8` | graceful `quit` timeout |

`SRCDS_MAP` and every entry of `SRCDS_MAPCYCLE` are limited to letters, digits,
`_` and `-` (max 64 characters); `SRCDS_IP` accepts an IPv4/IPv6 address or
hostname. Invalid values stop the container before SteamCMD runs.

Game defaults: deathmatch free-for-all, 12 players, frag limit 50, time limit
20 min, rotation `dm_lockdown`, `dm_overwatch`, `dm_powerhouse`,
`dm_resistance`, `dm_runoff`, `dm_steamlab`, `dm_underpass`, `halls3`
(`halls3` is a custom map and is not shipped by SteamCMD).

## Game updates in v2.0

Online startup checks app 232370 and requires matching game versions at
least `11345306` (16 December 2026). Later patches are accepted. The minimum
build is declared once as `HL2DM_MIN_VERSION`, passed to the entrypoint and
recorded in `/etc/hl2dm-release`. Offline mode skips the minimum. The game
stays on the volume; back it up first.
Docker health checks the process and socket. Run `sh check-version.sh` from
the GitHub repository on the host with Docker, curl and Python 3 to check
Steam compatibility (0 current, 1 outdated, 2 unknown). Restart the container
with updates enabled to install a new patch, then repeat the check.

## Startup, health, shutdown

- `SteamCMD 1/2` — version check (SteamCMD baked into the image), seconds.
- `SteamCMD 2/2` — game content, ~810 MB download (~1 GB on disk) on first
  install; interrupted downloads are repaired automatically.
- Healthy only when `srcds_linux` runs and owns UDP/27015. While installing the
  probe exits 1: Docker reports `starting` during the 1800 s start period
  (probe every 10 s) and `unhealthy` only if the install outlasts it.
- `docker stop` → SIGINT → console `quit` → clean exit 0.

## Security

- Non-root `1000:1000`; no capabilities needed — the examples drop all of them.
- Default configs are root-owned and read-only in `/opt/hl2dm-defaults`.
- SUID/SGID bits are cleared from the runtime image; the server needs none.
- `SRCDS_MAP`, `SRCDS_MAPCYCLE` entries and `SRCDS_IP` are validated before
  SteamCMD runs; shell metacharacters are rejected.
- No secrets in the image; RCON password comes from the env file.
- `read_only: true` is not supported: SteamCMD self-updates into
  `/home/steam/steamcmd` and the entrypoint writes state files to
  `/home/steam` on every start.
- Docker-published ports bypass ufw — rate-limit game UDP on the host.

## Troubleshooting

| Symptom | Fix |
|---|---|
| `permission denied` on bind mount | `chown -R 1000:1000 /srv/hl2dm` |
| `... MB free, 1200 MB required` | free space on the volume |
| long `unhealthy` on first start | ~810 MB download; raise `--health-start-period` |
| `map <name>.bsp not found` | add the `.bsp` to `hl2mp/maps` or drop it from the cycle |
| `Couldn't exec banned_user.cfg` | volume not writable by UID 1000 |
| `udp port 27015 is bound, but not by srcds_linux` | engine hung or starting; restart |
| `unknown command "sv_maxunlag"` | harmless legacy convars |

## Upgrade

```bash
docker pull svk2907/hl2dm-server-2026-v2.0:latest
docker stop hl2dm-server && docker rm hl2dm-server
# re-run the same docker run/compose command with the existing volume
```

Add-ons are redeployed when their version changes; SourceMod settings, SQLite
stats and logs are preserved.

## Notes

- `amd64` only; allow ~2.5 GB for image, volume and SteamCMD staging.
- Updated Steam HL2DM server build: `11345306` (16 December 2026), required as a
  minimum on online startup.
- Half-Life 2 and HL2DM are trademarks of Valve Corporation. Not affiliated with
  Valve; game content is downloaded anonymously via SteamCMD at runtime.
- Source and full documentation: <https://github.com/svklab/hl2dm-server>
