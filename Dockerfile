# syntax=docker/dockerfile:1
#
# HL2DM (Half-Life 2: Deathmatch) dedicated server - Debian 13 trixie
#
# Image:  svk2907/hl2dm-server-2026-v2.0:latest
# Source: https://github.com/svklab/hl2dm-server
#
# Layout, launch principles and the SRCDS_* interface are UNCHANGED from the
# previous builds of this image: non-root user steam (UID/GID 1000), game
# content fetched by SteamCMD into the mounted volume, configs deployed from
# /opt/hl2dm-defaults, entrypoint /home/steam/run.sh, STOPSIGNAL SIGINT ->
# console quit.
#
# What is different in the 2026-11-28 refresh of 2026-v1.0:
#   - the base is pulled again and every package is brought to the current
#     trixie level with `apt-get full-upgrade`; the build FAILS if anything is
#     left upgradable, so a published image cannot silently ship stale
#     packages. The 2026-11-10 build shipped openssl 3.5.7-1~deb13u3 (open HIGH
#     advisories), krb5 1.21.3-5+deb13u1 (14 HIGH CVEs fixed in u2) and libc6
#     2.41-12+deb13u4; current trixie is 3.5.9, u2 and u5;
#   - the SteamCMD self-update at build time is verified (3 attempts, then the
#     build fails) instead of best-effort: a preloaded SteamCMD that cannot run
#     would make every container start slower, not faster;
#   - /etc/hl2dm-release records version, revision, build time, base digest and
#     the package state, so a running container can be identified;
#   - the OCI labels carry the base digest too;
#   - USER is numeric (1000:1000) so orchestrators that cannot resolve the
#     steam name (Kubernetes runAsNonRoot with a strict policy) accept it;
#   - HEALTHCHECK has a start interval: during the 30 min start period the
#     probe runs every 10 s instead of every 30 s, so a warm start reports
#     healthy sooner;
#   - the entrypoint repairs an incomplete game install, checks free space
#     before a first download and loads mapcycle without the
#     "cfg/cfg/mapcycle.txt was not found" warning;
#   - the health probe ties the bound UDP socket to srcds_linux through
#     /proc/<pid>/fd instead of trusting any socket on that port.
#
# Hardening and maintenance in the 2026-12-17 refresh:
#   - the minimum HL2DM build (11345306, 16 December 2026) is declared once as
#     HL2DM_MIN_VERSION, exported to the entrypoint and recorded in
#     /etc/hl2dm-release instead of being duplicated in run.sh;
#   - SRCDS_MAP, every SRCDS_MAPCYCLE entry and SRCDS_IP are validated before
#     SteamCMD is touched; those values end up inside a `script -c` command
#     line, so shell metacharacters are rejected instead of executed;
#   - SUID/SGID bits are stripped from the runtime image: nothing in it needs
#     them, and callers are still expected to use no-new-privileges + cap_drop.
#
# server.cfg, mapcycle.txt and motd.txt are UNCHANGED.
#
# The base image is deliberately not pinned so a rebuild picks up Debian
# security updates; the build then upgrades every installed package. For a
# reproducible build, pass a digest:
#     docker build --build-arg BASE_REF=debian:trixie@sha256:... .
#
# Game content is NOT baked in. SteamCMD fetches app 232370 on first start
# into $HL2DM_INSTALL_DIR, which is expected to be a volume.

ARG BASE_IMAGE=debian:trixie
ARG BASE_REF=${BASE_IMAGE}

# =============================================================================
# Stage 1 - SteamCMD
#
# SteamCMD is bootstrapped and self-updated here. The full self-update is
# ~200 MB and would otherwise be re-downloaded by every new container; baking
# it into the image keeps phase 1/2 at startup a fast version check. Only the
# resulting /home/steam/steamcmd and /home/steam/.steam trees are copied into
# the final image; curl, the i386 toolchain and the apt lists stay behind.
#
# The SteamCMD tree is kept complete (linux32, linux64, package, siteserverui):
# trimming it looks like a size win but makes the first container start
# re-download and re-extract the packages the self-update needs, which is
# exactly the delay this stage exists to avoid.
# =============================================================================
FROM ${BASE_REF} AS steamcmd

ARG DEBIAN_FRONTEND=noninteractive
ENV HOME=/home/steam \
    STEAMCMD_DIR=/home/steam/steamcmd

# The 32-bit SteamCMD binary is what steamcmd.sh selects on x86-64, so the
# i386 runtime libraries are needed in the builder as well as in the runtime.
# The locale is generated here too: SteamCMD calls setlocale("en_US.UTF-8")
# with that literal string and would otherwise print a warning. The apt and
# locale-gen commands run under LANG=C so they do not warn about the locale
# before it exists; only SteamCMD itself gets en_US.UTF-8.
RUN set -eux; \
    export LANG=C LC_ALL=C; \
    dpkg --add-architecture i386; \
    apt-get -o Acquire::Retries=3 -o APT::Update::Error-Mode=any update; \
    apt-get -y -o Dpkg::Options::=--force-confold -o Dpkg::Options::=--force-confdef full-upgrade; \
    apt-get -y --no-install-recommends install \
        ca-certificates \
        curl \
        unzip \
        locales \
        libc6:i386 \
        libstdc++6:i386 \
        libgcc-s1:i386 \
        zlib1g:i386; \
    sed -i 's/^# *\(en_US.UTF-8 UTF-8\)/\1/' /etc/locale.gen; \
    locale-gen en_US.UTF-8; \
    mkdir -p "${STEAMCMD_DIR}" "${HOME}/.steam/sdk32"; \
    tmp="$(mktemp -d)"; \
    ok=0; \
    for attempt in 1 2 3; do \
        if curl -fsSL --retry 5 --retry-delay 2 --retry-all-errors \
                -o "${tmp}/steamcmd_linux.tar.gz" \
                "https://steamcdn-a.akamaihd.net/client/installer/steamcmd_linux.tar.gz" \
           && tar -tzf "${tmp}/steamcmd_linux.tar.gz" >/dev/null; then \
            ok=1; break; \
        fi; \
        echo "SteamCMD download attempt ${attempt} failed, retrying..." >&2; \
        sleep 3; \
    done; \
    [ "${ok}" = 1 ] || { echo "FATAL: cannot download SteamCMD" >&2; exit 1; }; \
    tar -xzf "${tmp}/steamcmd_linux.tar.gz" -C "${STEAMCMD_DIR}"; \
    rm -rf "${tmp}"; \
    chmod +x "${STEAMCMD_DIR}/steamcmd.sh"; \
    ok=0; \
    for attempt in 1 2 3; do \
        if LANG=en_US.UTF-8 LC_ALL=en_US.UTF-8 \
                "${STEAMCMD_DIR}/steamcmd.sh" +login anonymous +quit; then \
            ok=1; break; \
        fi; \
        echo "SteamCMD self-update attempt ${attempt} failed, retrying..." >&2; \
        sleep 5; \
    done; \
    [ "${ok}" = 1 ] || { echo "FATAL: SteamCMD self-update failed" >&2; exit 1; }; \
    test -x "${STEAMCMD_DIR}/linux32/steamcmd"; \
    test -s "${STEAMCMD_DIR}/linux32/steamclient.so"; \
    ln -sfn "${STEAMCMD_DIR}/linux32/steamclient.so" "${HOME}/.steam/sdk32/steamclient.so"; \
    rm -rf "${HOME}/.steam/steam/logs" "${STEAMCMD_DIR}/linux32/logs"; \
    apt-get -y --purge autoremove; \
    apt-get clean; \
    rm -rf /var/lib/apt/lists/* /var/cache/apt/archives/*

# Download and check the locked add-on archives outside the runtime image.
COPY addons-src/ /build-addons/
RUN sh /build-addons/prepare.sh /opt/hl2dm-addons

# =============================================================================
# Stage 2 - runtime image
# =============================================================================
FROM ${BASE_REF}

ARG BASE_IMAGE
ARG BASE_DIGEST=unknown
ARG VERSION=2026-v2.0
ARG HL2DM_MIN_VERSION=11345306
ARG REVISION=unknown
ARG CREATED=1970-01-01T00:00:00Z

LABEL org.opencontainers.image.title="HL2DM dedicated server ${VERSION}" \
      org.opencontainers.image.description="Half-Life 2 Deathmatch dedicated server on Debian 13 trixie with SteamCMD, Metamod:Source, SourceMod and SoD Stats (Steam HL2DM build ${HL2DM_MIN_VERSION}+)" \
      org.opencontainers.image.base.name="${BASE_IMAGE}" \
      org.opencontainers.image.base.digest="${BASE_DIGEST}" \
      org.opencontainers.image.version="${VERSION}" \
      org.opencontainers.image.revision="${REVISION}" \
      org.opencontainers.image.created="${CREATED}" \
      org.opencontainers.image.licenses="Valve EULA" \
      org.opencontainers.image.source="https://github.com/svklab/hl2dm-server" \
      org.opencontainers.image.url="https://hub.docker.com/r/svk2907/hl2dm-server-2026-v2.0" \
      org.opencontainers.image.documentation="https://github.com/svklab/hl2dm-server" \
      org.opencontainers.image.authors="svklab" \
      org.opencontainers.image.vendor="svklab"

# The engine and SteamCMD call setlocale() with the literal string
# "en_US.UTF-8" (not the value of LANG), so that locale must actually exist or
# both print
#   WARNING: setlocale('en_US.UTF-8') failed, using locale: 'C'.
# and non-ASCII characters (Cyrillic hostnames, nicknames) break. C.UTF-8 is
# built into glibc but does NOT satisfy that lookup, hence the 'locales'
# package and the locale-gen step below.
ENV LANG=en_US.UTF-8 \
    LANGUAGE=en_US:en \
    LC_ALL=en_US.UTF-8 \
    TZ=Etc/UTC \
    STEAM_USER=steam \
    STEAM_UID=1000 \
    STEAM_GID=1000 \
    STEAM_HOME=/home/steam \
    STEAMCMD_DIR=/home/steam/steamcmd \
    HL2DM_INSTALL_DIR=/home/steam/hl2dm_server \
    HL2DM_DEFAULT_DIR=/opt/hl2dm-defaults \
    SRCDS_APP_ID=232370 \
    HL2DM_MIN_VERSION=${HL2DM_MIN_VERSION}

# Runtime libraries for the 32-bit Source engine:
#   libc6:i386, libstdc++6:i386, libgcc-s1:i386, zlib1g:i386
# The libcurl packages are not required to start srcds_linux, but the engine's
# crash reporter and replay_srv.so link against them; without them the console
# prints "libcurl.so: cannot open shared object file" at shutdown.
#
# The engine also asks for libtinfo.so.5 / libncurses.so.5. Debian trixie only
# ships the ncurses 6 ABI; the compatibility symlinks below keep the loader
# warning out of the console. The server itself links no ncurses symbols.
#
# The base is fully upgraded here so the image contains the current trixie
# packages, not whatever the base tag happened to hold at build time. The
# simulation at the end is a hard gate: if apt still sees an upgradable
# package the build stops instead of publishing a stale image.
ARG DEBIAN_FRONTEND=noninteractive
RUN set -eux; \
    export LANG=C LC_ALL=C; \
    dpkg --add-architecture i386; \
    apt-get -o Acquire::Retries=3 -o APT::Update::Error-Mode=any update; \
    apt-get -y -o Dpkg::Options::=--force-confold -o Dpkg::Options::=--force-confdef full-upgrade; \
    apt-get -y --no-install-recommends -o Dpkg::Options::=--force-confold -o Dpkg::Options::=--force-confdef install \
        ca-certificates \
        tzdata \
        locales \
        libc6:i386 \
        libstdc++6:i386 \
        libgcc-s1:i386 \
        zlib1g:i386 \
        libcurl4t64:i386 \
        libcurl3t64-gnutls:i386 \
        libtinfo6:i386 \
        libncurses6:i386; \
    ln -sfn libtinfo.so.6 /usr/lib/i386-linux-gnu/libtinfo.so.5; \
    ln -sfn libncurses.so.6 /usr/lib/i386-linux-gnu/libncurses.so.5; \
    sed -i 's/^# *\(en_US.UTF-8 UTF-8\)/\1/' /etc/locale.gen; \
    locale-gen en_US.UTF-8; \
    update-locale LANG=en_US.UTF-8; \
    apt-get -y --purge autoremove; \
    apt-get -y -o Dpkg::Options::=--force-confold -o Dpkg::Options::=--force-confdef full-upgrade; \
    dpkg --audit > /tmp/apt-upgrade.txt; \
    test ! -s /tmp/apt-upgrade.txt; \
    LC_ALL=C apt-get -s -o Debug::NoLocking=1 full-upgrade > /tmp/apt-upgrade.txt; \
    grep -qx '0 upgraded, 0 newly installed, 0 to remove and 0 not upgraded.' /tmp/apt-upgrade.txt; \
    tail -n 1 /tmp/apt-upgrade.txt; \
    rm -f /tmp/apt-upgrade.txt; \
    apt-get clean; \
    rm -rf /var/lib/apt/lists/* /var/cache/apt/archives/*; \
    find / -xdev -type f -perm /6000 -exec chmod ug-s {} +

# ---------------------------------------------------------------- steam user
RUN set -eux; \
    groupadd -g "${STEAM_GID}" "${STEAM_USER}"; \
    useradd --uid "${STEAM_UID}" --gid "${STEAM_GID}" \
            --create-home --home-dir "${STEAM_HOME}" \
            --shell /bin/bash "${STEAM_USER}"; \
    mkdir -p "${STEAM_HOME}/.steam/sdk32" \
             "${STEAM_HOME}/.steam/steam/userdata/0/config" \
             "${HL2DM_INSTALL_DIR}" \
             "${HL2DM_DEFAULT_DIR}"; \
    chown -R "${STEAM_USER}:${STEAM_USER}" "${STEAM_HOME}"

# ------------------------------------------------------- default configs (ro)
# Deployed into the game directory by run.sh on every start, with SRCDS_* env
# vars applied on top. Copied as root and made read-only for everyone: the
# running server must not be able to rewrite its own defaults, and a compromise
# of the game process must not be able to persist there.
#
# server.cfg, mapcycle.txt and motd.txt are UNCHANGED.
COPY cfg/ ${HL2DM_DEFAULT_DIR}/
RUN set -eux; \
    chown -R root:root "${HL2DM_DEFAULT_DIR}"; \
    find "${HL2DM_DEFAULT_DIR}" -type d -exec chmod 0755 {} +; \
    find "${HL2DM_DEFAULT_DIR}" -type f -exec chmod 0444 {} +

# Root-owned staging, deployed by run.sh after SteamCMD updates the game volume.
COPY --from=steamcmd /opt/hl2dm-addons/ /opt/hl2dm-addons/

# ----------------------------------------------- entrypoint + health probe (ro)
COPY run.sh healthcheck.sh ${STEAM_HOME}/
RUN set -eux; \
    chown root:root "${STEAM_HOME}/run.sh" "${STEAM_HOME}/healthcheck.sh"; \
    chmod 0755 "${STEAM_HOME}/run.sh" "${STEAM_HOME}/healthcheck.sh"; \
    sh -n "${STEAM_HOME}/run.sh"; \
    sh -n "${STEAM_HOME}/healthcheck.sh"

# ------------------------------------------------------- preloaded SteamCMD
# Copied from the builder stage with the runtime UID/GID. The SteamCMD tree is
# writable by steam because steamcmd self-updates on every start.
COPY --from=steamcmd --chown=steam:steam /home/steam/steamcmd/ ${STEAMCMD_DIR}/
COPY --from=steamcmd --chown=steam:steam /home/steam/.steam/ ${STEAM_HOME}/.steam/
RUN set -eux; \
    mkdir -p "${STEAM_HOME}/.steam/sdk32"; \
    ln -sfn "${STEAMCMD_DIR}/linux32/steamclient.so" \
            "${STEAM_HOME}/.steam/sdk32/steamclient.so"; \
    chown -h "${STEAM_USER}:${STEAM_USER}" "${STEAM_HOME}/.steam/sdk32/steamclient.so"

# ------------------------------------------------------------ release record
# Tiny, readable fingerprint of the build. `docker run --rm --entrypoint cat
# <image> /etc/hl2dm-release` answers "which build is this and is it current?".
RUN set -eux; \
    { \
        echo "IMAGE=svk2907/hl2dm-server-2026-v2.0"; \
        echo "VERSION=${VERSION}"; \
        echo "REVISION=${REVISION}"; \
        echo "CREATED=${CREATED}"; \
        echo "BASE=${BASE_IMAGE}"; \
        echo "BASE_DIGEST=${BASE_DIGEST}"; \
        echo "PACKAGES=fully-upgraded-at-build"; \
        echo "STEAMCMD=preloaded-self-updated"; \
        echo "HL2DM_MIN_VERSION=${HL2DM_MIN_VERSION}"; \
        printf 'ADDONS=%s\n' "$(cat /opt/hl2dm-addons/VERSION)"; \
    } > /etc/hl2dm-release; \
    chmod 0444 /etc/hl2dm-release

# Numeric on purpose: the name steam is only cosmetic and some orchestrators
# refuse to start an image whose USER is not numeric.
USER 1000:1000
WORKDIR ${STEAM_HOME}

EXPOSE 27015/udp 27015/tcp 27005/udp

# The Source engine ignores SIGTERM and its own SIGINT handler does not actually
# terminate it. The entrypoint keeps PID 1 and translates the signal into the
# console command 'quit' on a FIFO, which the engine does honour - see run.sh.
STOPSIGNAL SIGINT

# A first install downloads ~810 MB (~1 GB on disk). 30 minutes covers ~0.5 MB/s; a slower CDN
# can be accommodated with `docker run --health-start-period=...` or the
# compose healthcheck override. The probe is only healthy once srcds_linux is
# running AND the game UDP port is bound by that process. The start interval
# makes the probe run every 10 s during the start period, so a warm start flips
# to healthy quickly instead of waiting up to 30 s for the next interval.
HEALTHCHECK --interval=30s --timeout=5s --start-period=1800s --start-interval=10s --retries=3 \
    CMD ["/home/steam/healthcheck.sh"]

ENTRYPOINT ["/home/steam/run.sh"]
