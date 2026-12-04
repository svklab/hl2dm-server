#!/bin/sh
set -eu

dest=$1
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT

fetch() {
    curl -fsSL --retry 5 --connect-timeout 15 --max-time 180 -o "$tmp/$1" "$2"
    printf '%s  %s\n' "$3" "$tmp/$1" | sha256sum -c -
}

fetch mms.tar.gz https://mms.alliedmods.net/mmsdrop/1.12/mmsource-1.12.0-git1231-linux.tar.gz \
    12605ab107b2dbf0c3820b48c37b0e5fc0dde92acbb8d7282e6a92d06aa36a74
fetch sm.tar.gz https://sm.alliedmods.net/smdrop/1.12/sourcemod-1.12.0-git7264-linux.tar.gz \
    9dcc70fe9aabed71ec75821d40ebab4bb1b81f1dc8df49e82d1e5f53c051e5a7
# The BartK Wayback snapshot returns HTTP 404. Use the specified 2023-07-07 mirror.
# Its archive also matches the original MD5: 7a4b9dbb8e350534a6635ef6d2951f5d.
fetch sodstats.zip https://gamebanana.com/dl/1014583 \
    952d21dd71c709c816cfe51498f6d217bd5877428479294859a0316b67d38fc3

tar -xzf "$tmp/mms.tar.gz" -C "$tmp"
tar -xzf "$tmp/sm.tar.gz" -C "$tmp"
unzip -p "$tmp/sodstats.zip" sodstats.smx > "$tmp/addons/sourcemod/plugins/sodstats.smx"
printf '%s  %s\n' 6c0622cb46973af4d28885a29ac1264adfe289fe05e22287bb1d10a23f0b8a10 \
    "$tmp/addons/sourcemod/plugins/sodstats.smx" | sha256sum -c -

test -s "$tmp/addons/metamod/bin/server.so"
test -s "$tmp/addons/metamod/bin/metamod.2.hl2dm.so"
test -s "$tmp/addons/sourcemod/bin/sourcemod.2.hl2dm.so"
test -s "$tmp/addons/sourcemod/configs/databases.cfg"
mkdir -p "$dest" "$tmp/addons/sourcemod/data/sqlite"
# The HL2DM engine only loads its 32-bit modules. Keep the shared libraries,
# data and gamedata but omit the other engine builds and their 64-bit loaders.
rm -r "$tmp/addons/metamod/bin/linux64" "$tmp/addons/sourcemod/bin/x64" \
    "$tmp/addons/sourcemod/extensions/x64"
rm "$tmp/addons/metamod_x64.vdf" "$tmp/addons/sourcemod/bin/sourcemod_mm.x64.so"
find "$tmp/addons/metamod/bin" "$tmp/addons/sourcemod/bin" "$tmp/addons/sourcemod/extensions" \
    -type f -name '*.2.*.so' ! -name '*.2.hl2dm.so' -delete
mv "$tmp/addons" "$dest/addons"
mv "$tmp/cfg/sourcemod" "$dest/cfg"

# Companion plugin: SoD Stats panels are not rendered by HL2DM, so the same
# numbers are printed to chat. Source is shipped for reproducibility.
install -m 0644 /build-addons/addons/sourcemod/plugins/sodstats_chat.smx \
    "$dest/addons/sourcemod/plugins/sodstats_chat.smx"
install -m 0644 /build-addons/addons/sourcemod/scripting/sodstats_chat.sp \
    "$dest/addons/sourcemod/scripting/sodstats_chat.sp"

cp /build-addons/VERSION "$dest/VERSION"
chown -R root:root "$dest"
find "$dest" -type d -exec chmod 0755 {} +
find "$dest" -type f -exec chmod 0644 {} +
chmod 0755 "$dest/addons/sourcemod/scripting/spcomp" "$dest/addons/sourcemod/scripting/spcomp64"
