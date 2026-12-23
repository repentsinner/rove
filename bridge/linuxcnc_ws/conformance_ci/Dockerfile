# LinuxCNC binding-conformance image (SPEC §spec:binding-conformance).
#
# Debian bookworm + the linuxcnc.org apt repository, with
# linuxcnc-uspace pinned to the reference machine's version. The
# Python binding ships inside linuxcnc-uspace (the linuxcnc.org
# packaging carries no separate python3-linuxcnc) and lands in the
# system interpreter (bookworm: Python 3.11). The daemon venv is
# created with --system-site-packages so it sees the binding — the
# same arrangement as a production host install (../README.md).
#
# Built by tools/ci/conformance.sh, which passes the version pin from
# tools/versions.yaml (single source of truth). System-wide installs
# here are container-internal: the container is the isolation
# boundary, so the no-system-tooling rule for dev machines does not
# apply inside it.

FROM debian:bookworm-slim

# Exact linuxcnc-uspace package version (e.g. "1:2.9.8"). No default:
# the build fails unless tools/ci/conformance.sh supplies the pin, so
# a repo-side package bump cannot drift in silently.
ARG LINUXCNC_DEB_VERSION

# LinuxCNC archive signing key for the bookworm dists ("EMC Archive
# Signing Key <emc-board@linuxcnc.org>") — the key the linuxcnc.org
# installer script (https://www.linuxcnc.org/linuxcnc-install.sh)
# trusts for buster/bullseye/bookworm. Pinned by full fingerprint and
# verified after download.
ARG LINUXCNC_KEY_FINGERPRINT=EEDD0D29F81DCAA0D258661F3CB9FD148F374FEF

RUN set -eux; \
    test -n "${LINUXCNC_DEB_VERSION}"; \
    apt-get update; \
    apt-get install -y --no-install-recommends \
        ca-certificates curl gnupg python3-venv python3-pip; \
    curl -fsSL \
        "https://keyserver.ubuntu.com/pks/lookup?op=get&search=0x${LINUXCNC_KEY_FINGERPRINT}" \
        -o /tmp/linuxcnc-key.asc; \
    gpg --show-keys --with-colons /tmp/linuxcnc-key.asc \
        | grep -q "^fpr:::::::::${LINUXCNC_KEY_FINGERPRINT}:"; \
    gpg --dearmor < /tmp/linuxcnc-key.asc \
        > /usr/share/keyrings/linuxcnc.gpg; \
    rm /tmp/linuxcnc-key.asc; \
    echo "deb [arch=amd64,arm64 signed-by=/usr/share/keyrings/linuxcnc.gpg] https://www.linuxcnc.org/ bookworm base 2.9-uspace" \
        > /etc/apt/sources.list.d/linuxcnc.list; \
    apt-get update; \
    apt-get install -y --no-install-recommends \
        "linuxcnc-uspace=${LINUXCNC_DEB_VERSION}"; \
    rm -rf /var/lib/apt/lists/*

# Daemon venv over the system interpreter so the linuxcnc binding is
# importable. pytest mirrors the [dependency-groups] dev pin in
# ../pyproject.toml; the daemon and its runtime dependencies install
# at container start from the mounted repo (entrypoint.sh), so source
# changes never require an image rebuild.
RUN python3 -m venv --system-site-packages /opt/linuxcnc-ws \
    && /opt/linuxcnc-ws/bin/pip install --no-cache-dir "pytest>=9.0,<10"

# LinuxCNC runs as a normal user — uspace rtapi_app exits without
# becoming ready under uid 0 (observed: every insmod failing instantly
# while the container ran as root). The user owns the venv so the
# entrypoint can install the daemon from the mounted repo.
#
# rtapi_app ships setuid root for realtime scheduling and hardware
# access; a sim needs neither, and the setuid privilege juggling
# leaves the SysV uuid segment (rtapi_init, shmget 0600) owned by a
# different uid than the rest of the stack — "could not open shared
# memory for uuid" (observed round 3). Non-setuid rtapi_app is the
# supported non-realtime mode: the whole stack runs as one user.
RUN useradd --create-home cnc && chown -R cnc:cnc /opt/linuxcnc-ws \
    && chmod u-s /usr/bin/rtapi_app
USER cnc
ENV HOME=/home/cnc
