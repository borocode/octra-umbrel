#!/usr/bin/env bash
set -euo pipefail

echo "=================================================="
echo "Starting Octra Lite Node for Umbrel"
echo "=================================================="

PACKAGE_DIR="${OCTRA_PACKAGE_DIR:-/opt/octra/mainnet}"
RELEASE_DIR="${OCTRA_RELEASE_DIR:-/var/lib/octra/release}"
STAGE_DIR="${OCTRA_STAGE_DIR:-/var/lib/octra/stage}"
DATA_DIR="${OCTRA_DATA_DIR:-/var/lib/octra/data}"
LEGACY_DEVNET_DIR="/var/lib/octra/devnet"
STATUS_FILE="${OCTRA_STATUS_FILE:-/var/lib/octra/umbrel-status.json}"
API_PORT="${OCTRA_API_PORT:-8081}"
P2P_PORT="${OCTRA_P2P_PORT:-9000}"
CONSENSUS_PORT="${OCTRA_CONSENSUS_PORT:-19000}"
NODE_ROLE="${NODE_ROLE:-observer}"
NODE_NAME="${NODE_NAME:-umbrel-octra-node}"
BOOTSTRAP="${OCTRA_BOOTSTRAP:-1}"
SNAPSHOT_SCRIPT_URL="https://octra-mainnet-keys.s3.fr-par.scw.cloud/v2/get_snapshot.py"
SNAPSHOT_SCRIPT_SHA256="c9dfbae01b2c17ab935fbb3ffcb4462e42e2e3cb2864e2f8d21de7745405577e"
SNAPSHOT_ARCHIVE_URL="https://octra-mainnet-keys.s3.fr-par.scw.cloud/v1/2731713"
MIN_FREE_GB="${OCTRA_MIN_FREE_GB:-220}"

NODE_PID=""
DASHBOARD_PID=""
BOOTSTRAP_PID=""

write_status() {
  local state="$1"
  local detail="$2"
  python3 - "$STATUS_FILE" "$state" "$detail" "$NODE_ROLE" "$NODE_NAME" "$DATA_DIR" <<'PY'
import json, os, sys, time
path, state, detail, role, name, data_dir = sys.argv[1:]
payload = {
    "status": state,
    "detail": detail,
    "role": role,
    "node_name": name,
    "network": "Octra Mainnet",
    "chain_id": "octra-mainnet",
    "data_dir": data_dir,
    "updated_at": time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime()),
}
tmp = path + ".tmp"
with open(tmp, "w", encoding="utf-8") as handle:
    json.dump(payload, handle)
os.replace(tmp, path)
PY
}

local_ipv4() {
  if [ -n "${PUBLIC_HOST:-}" ] && [ "${PUBLIC_HOST}" != "127.0.0.1" ]; then
    printf '%s\n' "$PUBLIC_HOST"
    return
  fi
  python3 - <<'PY'
import socket
sock = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
try:
    sock.connect(("1.1.1.1", 80))
    print(sock.getsockname()[0])
except OSError:
    print("127.0.0.1")
finally:
    sock.close()
PY
}

free_gb() {
  python3 - "$1" <<'PY'
import os, sys
st = os.statvfs(sys.argv[1])
print(int(st.f_bavail * st.f_frsize / 1_000_000_000))
PY
}

has_head() {
  [ -f "$DATA_DIR/HEAD.json" ] || [ -f "$DATA_DIR/head.json" ]
}

run_as_octra() {
  if [ "$(id -u)" -eq 0 ]; then
    setpriv --reuid=octra --regid=octra --init-groups -- "$@"
  else
    "$@"
  fi
}

prepare_dirs() {
  mkdir -p /var/lib/octra/logs /var/lib/octra/wallet "$STAGE_DIR"
  if [ "$(id -u)" -eq 0 ]; then
    chown -R octra:octra /var/lib/octra
  fi
  chmod 700 /var/lib/octra "$STAGE_DIR" || true

  if [ -d "$LEGACY_DEVNET_DIR" ]; then
    echo "Leaving previous Devnet data in place at $LEGACY_DEVNET_DIR"
    echo "Mainnet uses $DATA_DIR and does not reuse the Devnet store."
  fi
}

place_release() {
  if [ -d "$RELEASE_DIR/bin" ] && [ -f "$RELEASE_DIR/network.env" ]; then
    echo "Release bundle already present at $RELEASE_DIR"
    return
  fi
  echo "Placing mainnet release bundle..."
  local inventory network_sha
  inventory=$(run_as_octra python3 -IB "$PACKAGE_DIR/controls/lib/join_release.py" list | awk '$1 == "inventory_sha256" {print $3}')
  network_sha=$(awk '{print $1}' "$PACKAGE_DIR/config/network.env.sha256")
  run_as_octra python3 -IB "$PACKAGE_DIR/controls/lib/join_release.py" place \
    --inventory-sha "$inventory" \
    --root "$RELEASE_DIR" \
    --network "$PACKAGE_DIR/config/network.env" \
    --network-sha "$network_sha"
}

download_snapshot() {
  if has_head; then
    echo "Committed HEAD already present in $DATA_DIR"
    return
  fi
  if [ -e "$DATA_DIR" ] && [ ! -f "$DATA_DIR/HEAD.json" ]; then
    echo "Data directory exists without a committed HEAD; leaving it for snapshot resume checks."
  fi

  local free
  free=$(free_gb /var/lib/octra)
  if [ "$free" -lt "$MIN_FREE_GB" ]; then
    write_status "waiting" "Need at least ${MIN_FREE_GB} GB free for the mainnet snapshot; ${free} GB available"
    echo "Not enough free disk for the mainnet snapshot (${free} GB available)."
    return 1
  fi

  write_status "bootstrapping" "Downloading and verifying the Octra mainnet snapshot"
  local script="/tmp/get_snapshot.py"
  curl -fsSL -o "$script" "$SNAPSHOT_SCRIPT_URL"
  echo "${SNAPSHOT_SCRIPT_SHA256}  ${script}" | sha256sum --check --strict

  local jobs=2
  local mem_kb
  mem_kb=$(awk '/MemAvailable:/ {print $2}' /proc/meminfo)
  if [ "${mem_kb:-0}" -ge 20000000 ]; then
    jobs=4
  fi

  # Official installer refuses to run as root and expects the placed release.
  run_as_octra python3 -IB "$script" \
    --from "$SNAPSHOT_ARCHIVE_URL" \
    --package "$PACKAGE_DIR" \
    --release "$RELEASE_DIR" \
    --stage "$STAGE_DIR" \
    --data "$DATA_DIR" \
    --jobs "$jobs"
}

ensure_identity() {
  local advertise="$1"
  local network_sha
  network_sha=$(awk '{print $1}' "$PACKAGE_DIR/config/network.env.sha256")

  if [ ! -f "$RELEASE_DIR/host.env" ]; then
    run_as_octra python3 -IB "$PACKAGE_DIR/controls/lib/join_layout.py" \
      --root "$RELEASE_DIR" \
      --network-sha "$network_sha" \
      --data "$DATA_DIR" \
      --advertise "$advertise" \
      --api-port "$API_PORT" \
      --p2p-port "$P2P_PORT" \
      --consensus-port "$CONSENSUS_PORT" \
      --write
  fi

  if [ ! -f "$DATA_DIR/wallet.json" ]; then
    echo "Creating local node identity. Back up $DATA_DIR/wallet.json privately."
    if ! run_as_octra python3 -IB "$PACKAGE_DIR/controls/lib/join_layout.py" \
      --root "$RELEASE_DIR" \
      --network-sha "$network_sha" \
      --data "$DATA_DIR" \
      --advertise "$advertise" \
      --api-port "$API_PORT" \
      --p2p-port "$P2P_PORT" \
      --consensus-port "$CONSENSUS_PORT" \
      --new-identity; then
      run_as_octra python3 -IB "$PACKAGE_DIR/controls/lib/join_layout.py" \
        --root "$RELEASE_DIR" \
        --network-sha "$network_sha" \
        --data "$DATA_DIR" \
        --advertise "$advertise" \
        --api-port "$API_PORT" \
        --p2p-port "$P2P_PORT" \
        --consensus-port "$CONSENSUS_PORT" \
        --finish-identity
    fi
  fi
}

load_network_env() {
  local line key value
  while IFS= read -r line || [ -n "$line" ]; do
    case "$line" in
      ''|\#*) continue ;;
    esac
    key=${line%%=*}
    value=${line#*=}
    export "$key=$value"
  done < "$PACKAGE_DIR/config/network.env"
}

start_node() {
  local advertise="$1"
  load_network_env
  export OCTRA_API_PORT="$API_PORT"
  export OCTRA_P2P_PORT="$P2P_PORT"
  export OCTRA_CONSENSUS_PORT="$CONSENSUS_PORT"
  export OCTRA_DATA_DIR="$DATA_DIR"
  export OCTRA_CONSENSUS_MODE="observer"
  export OCTRA_ADVERTISE_ENDPOINT="$advertise"
  export OCTRA_OPERATOR_RPC_URL="http://127.0.0.1:${API_PORT}/rpc"
  export OCTRA_PVAC_VERIFY_WORKER="$PACKAGE_DIR/_build/default/bin/octra_pvac_worker.exe"
  export OCTRA_LOG_COLOR="never"
  export OCTRA_LOG_LEVEL="info"

  echo "Starting Octra observer node on API port ${API_PORT}..."
  if [ "$(id -u)" -eq 0 ]; then
    setpriv --reuid=octra --regid=octra --init-groups -- \
      "$PACKAGE_DIR/_build/default/bin/octra_node.exe" --observer &
  else
    "$PACKAGE_DIR/_build/default/bin/octra_node.exe" --observer &
  fi
  NODE_PID=$!
}

shutdown_node() {
  echo "Received shutdown signal. Stopping Octra Node..."
  if [ -n "$BOOTSTRAP_PID" ]; then
    kill -TERM "$BOOTSTRAP_PID" 2>/dev/null || true
  fi
  if [ -n "$NODE_PID" ]; then
    kill -TERM "$NODE_PID" 2>/dev/null || true
    wait "$NODE_PID" 2>/dev/null || true
  fi
  kill "$DASHBOARD_PID" 2>/dev/null || true
  exit 0
}

trap shutdown_node SIGTERM SIGINT

prepare_dirs
write_status "starting" "Dashboard is up; preparing the mainnet observer"

echo "Launching Web Dashboard on port 8080..."
python3 /opt/octra/dashboard/server.py &
DASHBOARD_PID=$!

ADVERTISE_HOST=$(local_ipv4)
ADVERTISE="${ADVERTISE_HOST}:${CONSENSUS_PORT}"
echo "Advertising consensus endpoint ${ADVERTISE}"

if ! has_head; then
  if [ "$BOOTSTRAP" != "1" ]; then
    write_status "waiting" "Mainnet snapshot is missing and OCTRA_BOOTSTRAP is disabled"
    echo "Snapshot bootstrap skipped."
  else
    write_status "bootstrapping" "Preparing release bundle and mainnet snapshot"
    if place_release && download_snapshot; then
      write_status "bootstrapping" "Snapshot installed; creating observer identity"
    else
      write_status "waiting" "Mainnet snapshot is not installed yet"
    fi
  fi
fi

if has_head; then
  place_release || true
  ensure_identity "$ADVERTISE"
  write_status "starting" "Starting the mainnet observer"
else
  write_status "waiting" "Observer will start after a committed mainnet HEAD is present"
fi

# Keep the dashboard alive even while the node is waiting or restarting.
# Mainnet state is expensive to rebuild, so a crash does not wipe the store.
while true; do
  if has_head && [ -f "$DATA_DIR/wallet.json" ]; then
    start_node "$ADVERTISE"
    set +e
    wait "$NODE_PID"
    EXIT_CODE=$?
    set -e
    echo "Octra Node exited with code $EXIT_CODE."
    write_status "restarting" "Node exited with code ${EXIT_CODE}; restarting without wiping chain state"
    sleep 5
  else
    sleep 10
  fi

  if ! kill -0 "$DASHBOARD_PID" 2>/dev/null; then
    echo "Dashboard exited; restarting it."
    python3 /opt/octra/dashboard/server.py &
    DASHBOARD_PID=$!
  fi
done
