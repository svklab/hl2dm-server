#!/bin/sh
# =============================================================================
#  HL2DM container health probe (2026-v2.0)
#
#  Exit codes (as required by the Docker HEALTHCHECK contract):
#    0  healthy / ready to serve
#    1  unhealthy / not serving yet
#
#  The probe reports healthy only once srcds_linux is running (and is not a
#  zombie) AND the game UDP port is bound BY srcds_linux.
#
#  Version 1 of this probe matched any socket on the local port. That is a
#  weaker statement than "the game server is listening": another process in
#  the same network namespace could hold the port while srcds_linux is stuck.
#  The probe therefore collects the socket inodes for the local port from
#  /proc/net/udp and /proc/net/udp6 and then looks for one of those inodes in
#  /proc/<pid>/fd of srcds_linux. Only the local address field is matched, so
#  an outbound socket whose *remote* port happens to be 27015 cannot make the
#  probe pass.
#
#  While the entrypoint is still fetching or validating game content the probe
#  exits 1; the image's start-period is large enough to cover a normal first-run
#  download, so Docker reports "starting" rather than "unhealthy" unless the
#  install outlasts the start-period.
#
#  Depends only on /bin/sh, cat, awk, grep and readlink (coreutils) - no procps
#  required.
# =============================================================================
set -u

STEAM_HOME="${STEAM_HOME:-/home/steam}"
STATE_FILE="${STEAM_HOME}/.hl2dm-state"
PORT="${SRCDS_PORT:-27015}"

case "$PORT" in
    ''|*[!0-9]*)
        echo "SRCDS_PORT is not numeric: '${PORT}'"
        exit 1
        ;;
esac
if [ "$PORT" -lt 1 ] || [ "$PORT" -gt 65535 ]; then
    echo "SRCDS_PORT is out of range: ${PORT}"
    exit 1
fi

state="$(cat "$STATE_FILE" 2>/dev/null || echo unknown)"
case "$state" in
    installing)
        echo "installing game content - not serving yet"
        exit 1
        ;;
    running)
        : # fall through to the liveness checks
        ;;
    *)
        echo "entrypoint has not reached the serving state yet (state=${state})"
        exit 1
        ;;
esac

# 1. the server process must exist (scan /proc, avoids a procps dependency)
pid=""
for d in /proc/[0-9]*; do
    [ -r "$d/comm" ] || continue
    [ "$(cat "$d/comm" 2>/dev/null || true)" = "srcds_linux" ] || continue
    pid="${d#/proc/}"
    break
done
if [ -z "$pid" ]; then
    echo "srcds_linux is not running"
    exit 1
fi

# 2. a zombie process still has a /proc entry and a bound socket may linger;
#    treat it as unhealthy.
pstate="$(awk '/^State:/ {print $2}' "/proc/${pid}/status" 2>/dev/null || true)"
if [ "$pstate" = "Z" ]; then
    echo "srcds_linux is a zombie"
    exit 1
fi

# 3. the game UDP port must be bound; /proc/net/udp* prints it in hex.
hex="$(printf '%04X' "$PORT" 2>/dev/null || true)"
if [ -z "$hex" ]; then
    echo "cannot convert udp port ${PORT} to hex"
    exit 1
fi

# Inodes of all UDP sockets whose *local* port is $PORT, IPv4 and IPv6.
inodes="$(awk -v port="$hex" '
    NR > 1 {
        n = split($2, a, ":")
        if (n == 2 && toupper(a[2]) == toupper(port)) print $10
    }
' /proc/net/udp /proc/net/udp6 2>/dev/null || true)"
if [ -z "$inodes" ]; then
    echo "udp port ${PORT} is not bound"
    exit 1
fi

# 4. one of those sockets must be held by srcds_linux itself, not just by
#    anything else in the container's network namespace.
for fd in "/proc/${pid}/fd/"*; do
    [ -e "$fd" ] || [ -L "$fd" ] || continue
    target="$(readlink "$fd" 2>/dev/null || true)"
    case "$target" in
        socket:\[*\]) ino="${target#socket:[}"; ino="${ino%]}" ;;
        *) continue ;;
    esac
    for bound in $inodes; do
        if [ "$bound" = "$ino" ]; then
            echo "healthy: srcds_linux (pid ${pid}) is serving on udp/${PORT}"
            exit 0
        fi
    done
done

echo "udp port ${PORT} is bound, but not by srcds_linux"
exit 1
