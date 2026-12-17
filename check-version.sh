#!/bin/sh
# Host-side read-only check. 0=current, 1=outdated, 2=unknown.
set -eu
version=$(docker exec "${1:-hl2dm-server}" sed -n 's/^ServerVersion=//p' /home/steam/hl2dm_server/hl2mp/steam.inf) || exit 2
version=$(printf %s "$version" | tr -d '\r')
case "$version" in ''|*[!0-9]*) exit 2 ;; esac
reply=$(curl -fsS --max-time 12 "https://api.steampowered.com/ISteamApps/UpToDateCheck/v1/?appid=320&version=$version") || exit 2
printf '%s' "$reply" | python3 -c '
import json, sys
try:
    r = json.load(sys.stdin)["response"]
    if r["success"] is True:
        if r["up_to_date"] is True:
            print("Current:", sys.argv[1])
            sys.exit(0)
        if r["up_to_date"] is False and str(r["required_version"]).isdigit():
            print("Outdated:", sys.argv[1], "required:", r["required_version"])
            sys.exit(1)
except (ValueError, KeyError, TypeError):
    pass
sys.exit(2)
' "$version"
