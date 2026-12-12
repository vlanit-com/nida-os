#!/usr/bin/env bash
set -euo pipefail
export PODMAN_IGNORE_CGROUPSV1_WARNING=1
PASS=/etc/nida/atc-admin-password
if [ ! -f "$PASS" ]; then
    echo "nida-atc-secret: no $PASS" >&2
    exit 0
fi
if podman secret exists atc-admin-password 2>/dev/null; then
    exit 0
fi
# stdout = id секрета; не блокируем openrc и не шумим в serial
podman secret create atc-admin-password "$PASS" >/dev/null
