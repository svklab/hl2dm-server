IMAGE   ?= svk2907/hl2dm-server-2026-v2.0
TAG     ?= latest
VERSION ?= 2026-v2.0
HL2DM_MIN_VERSION ?= 11345306
# --dirty: an uncommitted tree must not be labelled with a clean commit.
REVISION ?= $(shell git describe --always --dirty --abbrev=7 2>/dev/null || echo unknown)
CREATED  ?= $(shell date -u +%Y-%m-%dT%H:%M:%SZ)
BASE_IMAGE ?= debian:trixie
ENV_FILE ?= /dev/null
BASE_DIGEST := $(shell docker image inspect --format '{{if .RepoDigests}}{{index .RepoDigests 0}}{{end}}' $(BASE_IMAGE) 2>/dev/null | sed 's/^.*@//')
BASE_REF = $(BASE_IMAGE)@$(BASE_DIGEST)

.PHONY: build lint test run push release clean

# Pull first and use the resolved digest for both FROM and the OCI label.
# Re-execute APT even when the digest has not changed since the last build.
build:
	docker pull --platform linux/amd64 "$(BASE_IMAGE)"
	$(MAKE) build-image

.PHONY: build-image
build-image:
	test -n "$(BASE_DIGEST)"
	docker build --pull --no-cache --platform linux/amd64 \
		--build-arg BASE_IMAGE="$(BASE_IMAGE)" \
		--build-arg BASE_REF="$(BASE_REF)" \
		--build-arg VERSION="$(VERSION)" \
		--build-arg HL2DM_MIN_VERSION="$(HL2DM_MIN_VERSION)" \
		--build-arg REVISION="$(REVISION)" \
		--build-arg CREATED="$(CREATED)" \
		--build-arg BASE_DIGEST="$(BASE_DIGEST)" \
		-t "$(IMAGE):$(TAG)" .

# DL3008 (pin apt versions) is ignored on purpose: the build is supposed to
# take the current trixie packages and then proves it upgraded all of them.
lint:
	docker run --rm --env-file "$(ENV_FILE)" -i --entrypoint hadolint hadolint/hadolint --ignore DL3008 - < Dockerfile
	docker run --rm --env-file "$(ENV_FILE)" -v "$(CURDIR)":/mnt -w /mnt koalaman/shellcheck:stable \
		run.sh healthcheck.sh addons-src/prepare.sh

# Image-level smoke test: no network, no volume, no game content needed.
test:
	docker run --rm --env-file "$(ENV_FILE)" --entrypoint /bin/sh "$(IMAGE):$(TAG)" -c '\
		set -e; \
		sh -n /home/steam/run.sh; \
		sh -n /home/steam/healthcheck.sh; \
		test "$$HL2DM_MIN_VERSION" = "$(HL2DM_MIN_VERSION)"; \
		test -z "$$(find / -xdev -type f -perm /6000 2>/dev/null)"; \
		id -u steam | grep -qx 1000; \
		id -g steam | grep -qx 1000; \
		locale -a | grep -qi "en_US.utf8"; \
		test -x /home/steam/steamcmd/steamcmd.sh; \
		test -s /home/steam/steamcmd/linux32/steamclient.so; \
		test -e /usr/lib/i386-linux-gnu/libcurl.so.4; \
		test -e /usr/lib/i386-linux-gnu/libcurl-gnutls.so.4; \
		test -e /usr/lib/i386-linux-gnu/libtinfo.so.5; \
		test -e /usr/lib/i386-linux-gnu/libncurses.so.5; \
		test -r /opt/hl2dm-defaults/server.cfg; \
		test -r /opt/hl2dm-defaults/mapcycle.txt; \
		test -r /opt/hl2dm-defaults/motd.txt; \
		test "$$(stat -c %a /opt/hl2dm-defaults/server.cfg)" = 444; \
		test "$$(stat -c %U /opt/hl2dm-defaults)" = root; \
		test -r /etc/hl2dm-release; \
		! command -v curl >/dev/null 2>&1; \
		test -z "$$(ls -A /var/lib/apt/lists)"; \
		test -z "$$(ls -A /var/cache/apt/archives)"; \
		test -z "$$(dpkg --audit)"; \
		echo "smoke test OK"'
	@if [ "$(VERSION)" != "2026-v1.0" ]; then \
		docker run --rm --env-file "$(ENV_FILE)" --entrypoint /bin/sh "$(IMAGE):$(TAG)" -ec '\
			cd /opt/hl2dm-addons; \
			test ! -w .; test -r addons/metamod.vdf; \
			test -r addons/sourcemod/bin/sourcemod.2.hl2dm.so; \
			test -r addons/sourcemod/plugins/sodstats_chat.smx; \
			test -r addons/sourcemod/scripting/sodstats_chat.sp; \
			test ! -e addons/sourcemod/plugins/xfix.smx; \
			printf "%s  %s\n" 6c0622cb46973af4d28885a29ac1264adfe289fe05e22287bb1d10a23f0b8a10 addons/sourcemod/plugins/sodstats.smx | sha256sum -c -'; \
	fi
	@echo "--- invalid input is rejected before SteamCMD is touched"
	@docker run --rm --env-file "$(ENV_FILE)" -e SRCDS_PORT=notanumber "$(IMAGE):$(TAG)" 2>&1 | grep -q "SRCDS_PORT must be a number" \
		&& echo "validation test OK"
	@docker run --rm --env-file "$(ENV_FILE)" -e 'SRCDS_MAP=dm_overwatch;id' "$(IMAGE):$(TAG)" 2>&1 | grep -q "SRCDS_MAP contains invalid characters" \
		&& echo "map validation test OK"
	@docker run --rm --env-file "$(ENV_FILE)" -e 'SRCDS_IP=0.0.0.0;id' "$(IMAGE):$(TAG)" 2>&1 | grep -q "SRCDS_IP is not an IP address or hostname" \
		&& echo "ip validation test OK"
	@docker run --rm --env-file "$(ENV_FILE)" -e 'SRCDS_MAPCYCLE=dm_lockdown|dm_overwatch;id' "$(IMAGE):$(TAG)" 2>&1 | grep -q "SRCDS_MAPCYCLE contains invalid characters" \
		&& echo "mapcycle validation test OK"
	@docker run --rm --env-file "$(ENV_FILE)" -e 'SRCDS_MAPCYCLE=dm_lockdown|' "$(IMAGE):$(TAG)" 2>&1 | grep -q "SRCDS_MAPCYCLE must not be empty" \
		&& echo "empty mapcycle entry test OK"
	@echo "--- missing content with SRCDS_APP_UPDATE=0 is reported clearly"
	@docker run --rm --env-file "$(ENV_FILE)" -e SRCDS_APP_UPDATE=0 "$(IMAGE):$(TAG)" 2>&1 | grep -q "SRCDS_APP_UPDATE=0 but .*srcds_run is missing" \
		&& echo "offline-start test OK"
	@echo "--- release record is consistent with the image itself"
	@created=$$(docker image inspect --format '{{index .Config.Labels "org.opencontainers.image.created"}}' "$(IMAGE):$(TAG)"); \
		docker run --rm --entrypoint /bin/sh "$(IMAGE):$(TAG)" -ec "\
			grep -qx 'CREATED=$$created' /etc/hl2dm-release; \
			grep -qx 'HL2DM_MIN_VERSION=$(HL2DM_MIN_VERSION)' /etc/hl2dm-release; \
			grep -qx 'REVISION=$(REVISION)' /etc/hl2dm-release" \
		&& echo "release record test OK"
	@echo "--- health probe is unhealthy without a server"
	@status=0; docker run --rm --env-file "$(ENV_FILE)" --entrypoint /home/steam/healthcheck.sh "$(IMAGE):$(TAG)" >/dev/null 2>&1 || status=$$?; \
		test "$$status" -eq 1 \
		&& echo "healthcheck test OK"

run:
	docker run --rm -it --name hl2dm-server --env-file "$(ENV_FILE)" \
		-p 27015:27015/udp -p 127.0.0.1:27015:27015/tcp -p 27005:27005/udp \
		-v hl2dm_data:/home/steam/hl2dm_server \
		"$(IMAGE):$(TAG)"

# The version is already part of the repository name
# (hl2dm-server-2026-v2.0), so only the latest tag is published.
push:
	docker push "$(IMAGE):$(TAG)"

# Same image, but pushed with full provenance and an SBOM attached; Docker Hub
# then shows where the image was built and which packages it contains.
release:
	docker pull --platform linux/amd64 "$(BASE_IMAGE)"
	$(MAKE) release-image

.PHONY: release-image
release-image:
	test -n "$(BASE_DIGEST)"
	docker buildx build --pull --no-cache --platform linux/amd64 \
		--build-arg BASE_IMAGE="$(BASE_IMAGE)" \
		--build-arg BASE_REF="$(BASE_REF)" \
		--build-arg VERSION="$(VERSION)" \
		--build-arg HL2DM_MIN_VERSION="$(HL2DM_MIN_VERSION)" \
		--build-arg REVISION="$(REVISION)" \
		--build-arg CREATED="$(CREATED)" \
		--build-arg BASE_DIGEST="$(BASE_DIGEST)" \
		--provenance=mode=max --sbom=true \
		-t "$(IMAGE):$(TAG)" --push .

clean:
	-docker rmi "$(IMAGE):$(TAG)"
