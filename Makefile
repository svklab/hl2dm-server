IMAGE   ?= svk2907/hl2dm-server-2026-v1.0
TAG     ?= latest
VERSION ?= 2026-v1.0
REVISION ?= $(shell git rev-parse --short HEAD 2>/dev/null || echo unknown)
CREATED  ?= $(shell date -u +%Y-%m-%dT%H:%M:%SZ)
BASE_IMAGE ?= debian:trixie-slim
# Digest of the locally pulled base, recorded in the image labels so a running
# container can be traced back to the exact Debian snapshot it was built from.
BASE_DIGEST ?= $(shell docker image inspect --format '{{if .RepoDigests}}{{index .RepoDigests 0}}{{end}}' $(BASE_IMAGE) 2>/dev/null | sed 's/^.*@//' | sed 's/^$$/unknown/')

.PHONY: build lint test run push release clean

# --pull makes the build pick up the latest debian:trixie-slim; the Dockerfile
# then runs `apt-get full-upgrade` and fails the build if any package is left
# upgradable, so the image cannot be published with stale packages.
build:
	docker build --pull --platform linux/amd64 \
		--build-arg VERSION="$(VERSION)" \
		--build-arg REVISION="$(REVISION)" \
		--build-arg CREATED="$(CREATED)" \
		--build-arg BASE_DIGEST="$(BASE_DIGEST)" \
		-t "$(IMAGE):$(TAG)" .

# DL3008 (pin apt versions) is ignored on purpose: the build is supposed to
# take the current trixie packages and then proves it upgraded all of them.
lint:
	docker run --rm -i --entrypoint hadolint hadolint/hadolint --ignore DL3008 - < Dockerfile
	docker run --rm -v "$(CURDIR)":/mnt -w /mnt koalaman/shellcheck:stable \
		run.sh healthcheck.sh

# Image-level smoke test: no network, no volume, no game content needed.
test:
	docker run --rm --entrypoint /bin/sh "$(IMAGE):$(TAG)" -c '\
		set -e; \
		sh -n /home/steam/run.sh; \
		sh -n /home/steam/healthcheck.sh; \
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
		dpkg --audit; \
		echo "smoke test OK"'
	@echo "--- invalid input is rejected before SteamCMD is touched"
	@docker run --rm -e SRCDS_PORT=notanumber "$(IMAGE):$(TAG)" 2>&1 | grep -q "SRCDS_PORT must be a number" \
		&& echo "validation test OK"
	@echo "--- missing content with SRCDS_APP_UPDATE=0 is reported clearly"
	@docker run --rm -e SRCDS_APP_UPDATE=0 "$(IMAGE):$(TAG)" 2>&1 | grep -q "SRCDS_APP_UPDATE=0 but .*srcds_run is missing" \
		&& echo "offline-start test OK"
	@echo "--- health probe is unhealthy without a server"
	@! docker run --rm --entrypoint /home/steam/healthcheck.sh "$(IMAGE):$(TAG)" >/dev/null 2>&1 \
		&& echo "healthcheck test OK"

run:
	docker run --rm -it --name hl2dm-server \
		-p 27015:27015/udp -p 27015:27015/tcp -p 27005:27005/udp \
		-v hl2dm_data:/home/steam/hl2dm_server \
		"$(IMAGE):$(TAG)"

# The version is already part of the repository name
# (hl2dm-server-2026-v1.0), so only the latest tag is published.
push:
	docker push "$(IMAGE):$(TAG)"

# Same image, but pushed with full provenance and an SBOM attached; Docker Hub
# then shows where the image was built and which packages it contains.
release:
	docker buildx build --pull --platform linux/amd64 \
		--build-arg VERSION="$(VERSION)" \
		--build-arg REVISION="$(REVISION)" \
		--build-arg CREATED="$(CREATED)" \
		--build-arg BASE_DIGEST="$(BASE_DIGEST)" \
		--provenance=mode=max --sbom=true \
		-t "$(IMAGE):$(TAG)" --push .

clean:
	-docker rmi "$(IMAGE):$(TAG)"
