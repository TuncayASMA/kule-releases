#!/usr/bin/env bash
# Copyright (c) 2026 Tuncay Asma. Licensed under the Kule Source-Available License (see LICENSE).
# Hardened installer for Kule Control Plane and Node Agent.
# Usage (public releases repo): curl -fsSL https://github.com/TuncayASMA/kule-releases/releases/download/v0.4.1/install.sh -o install.sh && sudo bash ./install.sh --role both
# Usage (from unpacked tarball): sha256sum -c --ignore-missing SHA256SUMS && tar -xzf kule-v0.4.1-linux-amd64.tar.gz && sudo bash ./install.sh --role both --from-dir .
set -euo pipefail

ROLE="both"
VERSION="v0.4.1"
REPO="TuncayASMA/kule-releases"
FROM_DIR=""
LISTEN_ADDR="unix:/run/kule/kule.sock"
NODE_NAME="$(hostname -s 2>/dev/null || echo node-01)"
NODE_IPS="127.0.0.1"
DRY_RUN=0

usage() {
  cat <<'EOF'
Kule Installer (Zero-Trust Multi-Node Infrastructure Control Plane)

Usage:
  install.sh [options]

Options:
  --role <hub|agent|both>   Components to install (default: both)
  --version <vX.Y.Z>        Release tag to fetch (default: v0.4.1)
  --repo <owner/name>       GitHub releases repository (default: TuncayASMA/kule-releases)
  --from-dir <path>         Install from an unpacked local release bundle instead of downloading
  --listen <addr>           Hub listen address (default: unix:/run/kule/kule.sock)
  --node-name <name>        Local agent node ID/name (default: hostname -s)
  --node-ips <ip1,ip2>      Comma-separated SAN IPs for local mTLS cert (default: 127.0.0.1)
  --dry-run                 Print planned actions without modifying the system
  --help                    Show this help message
EOF
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --role) ROLE="${2:?missing value for --role}"; shift 2 ;;
    --version) VERSION="${2:?missing value for --version}"; shift 2 ;;
    --repo) REPO="${2:?missing value for --repo}"; shift 2 ;;
    --from-dir) FROM_DIR="${2:?missing value for --from-dir}"; shift 2 ;;
    --listen) LISTEN_ADDR="${2:?missing value for --listen}"; shift 2 ;;
    --node-name) NODE_NAME="${2:?missing value for --node-name}"; shift 2 ;;
    --node-ips) NODE_IPS="${2:?missing value for --node-ips}"; shift 2 ;;
    --dry-run) DRY_RUN=1; shift ;;
    --help|-h) usage; exit 0 ;;
    *) echo "Unknown option: $1" >&2; usage; exit 2 ;;
  esac
done

case "$ROLE" in
  hub|agent|both) ;;
  *) echo "ERROR: --role must be 'hub', 'agent', or 'both'" >&2; exit 2 ;;
esac

detect_arch() {
  case "$(uname -m)" in
    x86_64|amd64) echo "amd64" ;;
    aarch64|arm64) echo "arm64" ;;
    *) echo "ERROR: unsupported architecture $(uname -m); supported: amd64, arm64" >&2; exit 1 ;;
  esac
}

ARCH="$(detect_arch)"
OS="$(uname -s | tr '[:upper:]' '[:lower:]')"
if [[ "$OS" != "linux" ]]; then
  echo "ERROR: installer targets Linux hosts (detected: $OS)" >&2
  exit 1
fi

log() {
  printf '[kule-install] %s\n' "$*"
}

run_cmd() {
  if [[ "$DRY_RUN" -eq 1 ]]; then
    printf '[dry-run] %s\n' "$*"
  else
    "$@"
  fi
}

if [[ "$DRY_RUN" -eq 0 && "$(id -u)" -ne 0 ]]; then
  echo "ERROR: root privileges required (re-run with sudo or pass --dry-run)" >&2
  exit 1
fi

STAGE_DIR=""
cleanup() {
  if [[ -n "$STAGE_DIR" && -d "$STAGE_DIR" ]]; then
    rm -rf "$STAGE_DIR"
  fi
}
trap cleanup EXIT

TARBALL="kule-${VERSION}-linux-${ARCH}.tar.gz"
if [[ -n "$FROM_DIR" ]]; then
  log "Using local release directory: $FROM_DIR ($ARCH)"
  BUNDLE_DIR="$FROM_DIR"
else
  BASE_URL="https://github.com/${REPO}/releases/download/${VERSION}"
  log "Target release archive: ${BASE_URL}/${TARBALL}"
  if [[ "$DRY_RUN" -eq 1 ]]; then
    BUNDLE_DIR="/tmp/dry-run-bundle"
  else
    umask 077
    STAGE_DIR="$(mktemp -d)"
    BUNDLE_DIR="${STAGE_DIR}/bundle"
    mkdir -p "$BUNDLE_DIR"

    log "Downloading ${TARBALL} and SHA256SUMS..."
    if command -v gh >/dev/null 2>&1 && gh auth status >/dev/null 2>&1; then
      gh release download "${VERSION}" --repo "${REPO}" --dir "${STAGE_DIR}" \
        --pattern "SHA256SUMS" --pattern "${TARBALL}"
    elif [[ -n "${GITHUB_TOKEN:-}" ]]; then
      REL_JSON="${STAGE_DIR}/release.json"
      curl -fsSL \
        -H "Authorization: Bearer ${GITHUB_TOKEN}" \
        -H "Accept: application/vnd.github+json" \
        "https://api.github.com/repos/${REPO}/releases/tags/${VERSION}" -o "$REL_JSON"
      for asset_name in "SHA256SUMS" "${TARBALL}"; do
        ASSET_URL="$(python3 - "$REL_JSON" "$asset_name" <<'PY'
import json, sys
data = json.load(open(sys.argv[1], encoding="utf-8"))
for a in data.get("assets", []):
    if a.get("name") == sys.argv[2]:
        print(a.get("url", ""))
        break
PY
)"
        if [[ -z "$ASSET_URL" ]]; then
          echo "ERROR: release asset ${asset_name} not found for ${REPO}@${VERSION}" >&2
          exit 1
        fi
        curl -fsSL \
          -H "Authorization: Bearer ${GITHUB_TOKEN}" \
          -H "Accept: application/octet-stream" \
          "$ASSET_URL" -o "${STAGE_DIR}/${asset_name}"
      done
      rm -f "$REL_JSON"
    else
      curl -fsSL "${BASE_URL}/SHA256SUMS" -o "${STAGE_DIR}/SHA256SUMS"
      curl -fsSL "${BASE_URL}/${TARBALL}" -o "${STAGE_DIR}/${TARBALL}"
    fi

    log "Verifying SHA-256 checksum..."
    (
      cd "$STAGE_DIR"
      grep " ${TARBALL}\$" SHA256SUMS | sha256sum -c -
    )
    tar -xzf "${STAGE_DIR}/${TARBALL}" -C "$BUNDLE_DIR"
  fi
fi

KULE_SRC="${BUNDLE_DIR}/kule"
AGENT_SRC="${BUNDLE_DIR}/kule-agent"
KULE_SVC_SRC="${BUNDLE_DIR}/deploy/systemd/kule.service"
AGENT_SVC_SRC="${BUNDLE_DIR}/deploy/systemd/kule-agent.service"

if [[ "$DRY_RUN" -eq 0 ]]; then
  if [[ ("$ROLE" == "hub" || "$ROLE" == "both") && ! -f "$KULE_SRC" ]]; then
    echo "ERROR: missing kule binary at $KULE_SRC" >&2
    exit 1
  fi
  if [[ ("$ROLE" == "agent" || "$ROLE" == "both") && ! -f "$AGENT_SRC" ]]; then
    echo "ERROR: missing kule-agent binary at $AGENT_SRC" >&2
    exit 1
  fi
fi

if [[ "$ROLE" == "hub" || "$ROLE" == "both" ]]; then
  if [[ "$DRY_RUN" -eq 1 ]]; then
    log "[dry-run] Ensure system user 'kule', dirs (/etc/kule, /var/lib/kule), install /usr/local/bin/kule, init PKI, write /etc/kule/kule.yaml if absent, enable kule.service"
  else
    if ! id -u kule >/dev/null 2>&1; then
      useradd --system --home-dir /var/lib/kule --shell /usr/sbin/nologin kule
    fi
    install -d -m 0750 -o root -g kule /etc/kule /etc/kule/pki
    install -d -m 0700 -o kule -g kule /var/lib/kule
    install -m 0755 -o root -g root "$KULE_SRC" /usr/local/bin/kule

    if [[ ! -f /etc/kule/pki/ca.crt ]]; then
      log "Initializing internal TLS 1.3 CA and hub-client credentials..."
      /usr/local/bin/kule init-pki --dir /etc/kule/pki --hub-ips "127.0.0.1"
      chown -R root:kule /etc/kule/pki
      chmod 0750 /etc/kule/pki
      chmod 0600 /etc/kule/pki/ca.key
      chmod 0640 /etc/kule/pki/hub-client.key /etc/kule/pki/hub-client.crt /etc/kule/pki/ca.crt
    fi

    if [[ ! -f /etc/kule/kule.yaml ]]; then
      log "Writing starter /etc/kule/kule.yaml (listen=${LISTEN_ADDR})..."
      cat > /etc/kule/kule.yaml <<EOF
listen_addr: "${LISTEN_ADDR}"
db_path: "/var/lib/kule/kule.db"
poll_interval_seconds: 15
session_ttl_hours: 24
cookie_secure: true
trusted_proxies:
  - "127.0.0.1/32"
  - "::1/128"
pki:
  ca_cert: "/etc/kule/pki/ca.crt"
  client_cert: "/etc/kule/pki/hub-client.crt"
  client_key: "/etc/kule/pki/hub-client.key"
nodes:
  - id: "${NODE_NAME}"
    name: "${NODE_NAME}"
    address: "https://127.0.0.1:2444"
    tailscale_ip: "127.0.0.1"
    enabled: true
EOF
      chown root:kule /etc/kule/kule.yaml
      chmod 0640 /etc/kule/kule.yaml
    fi

    if [[ -f "$KULE_SVC_SRC" ]]; then
      install -m 0644 -o root -g root "$KULE_SVC_SRC" /etc/systemd/system/kule.service
    fi
  fi
fi

if [[ "$ROLE" == "agent" || "$ROLE" == "both" ]]; then
  if [[ "$DRY_RUN" -eq 1 ]]; then
    log "[dry-run] Ensure /etc/kule-agent/pki & /var/backups/kule, install /usr/local/bin/kule-agent, issue local cert if role=both, write /etc/kule-agent/agent.yaml if absent, enable kule-agent.service"
  else
    install -d -m 0700 -o root -g root /etc/kule-agent /etc/kule-agent/pki /var/backups/kule
    install -m 0755 -o root -g root "$AGENT_SRC" /usr/local/bin/kule-agent

    if [[ "$ROLE" == "both" && -f /etc/kule/pki/ca.key && ! -f /etc/kule-agent/pki/node.crt ]]; then
      log "Issuing ServerAuth-only mTLS certificate for local agent (${NODE_NAME})..."
      /usr/local/bin/kule issue-node --pki-dir /etc/kule/pki --out /etc/kule-agent/pki --name "$NODE_NAME" --ips "$NODE_IPS" --dns "${NODE_NAME},localhost"
      chown -R root:root /etc/kule-agent/pki
      chmod 0600 /etc/kule-agent/pki/node.key
      chmod 0644 /etc/kule-agent/pki/ca.crt /etc/kule-agent/pki/node.crt
    fi

    if [[ ! -f /etc/kule-agent/agent.yaml ]]; then
      log "Writing starter /etc/kule-agent/agent.yaml (allow_terminal: false)..."
      cat > /etc/kule-agent/agent.yaml <<EOF
node_id: "${NODE_NAME}"
node_name: "${NODE_NAME}"
listen_addr: "127.0.0.1:2444"
docker_socket: "/var/run/docker.sock"
backup_dir: "/var/backups/kule"
stack_root: "/opt/stack"
allow_mutations: true
allow_terminal: false
allow_root_terminal: false
pki:
  ca_cert: "/etc/kule-agent/pki/ca.crt"
  server_cert: "/etc/kule-agent/pki/node.crt"
  server_key: "/etc/kule-agent/pki/node.key"
EOF
      chown root:root /etc/kule-agent/agent.yaml
      chmod 0600 /etc/kule-agent/agent.yaml
    fi

    if [[ -f "$AGENT_SVC_SRC" ]]; then
      install -m 0644 -o root -g root "$AGENT_SVC_SRC" /etc/systemd/system/kule-agent.service
    fi
  fi
fi

if [[ "$DRY_RUN" -eq 0 && -x "$(command -v systemctl || true)" ]]; then
  systemctl daemon-reload
  if [[ "$ROLE" == "agent" || "$ROLE" == "both" ]]; then
    if [[ -f /etc/kule-agent/pki/node.crt ]]; then
      systemctl enable kule-agent || true
      systemctl restart kule-agent || log "WARNING: failed to restart kule-agent; inspect with 'journalctl -u kule-agent -n 50'."
    else
      systemctl enable kule-agent || true
      log "WARNING: /etc/kule-agent/pki/node.crt is missing; kule-agent was enabled but NOT started."
      log "WARNING: On the Hub run: sudo kule issue-node --pki-dir /etc/kule/pki --name ${NODE_NAME} --ips 127.0.0.1,<tailscale-ip> --dns ${NODE_NAME},localhost --out /root/${NODE_NAME}-pki"
      log "WARNING: Copy ca.crt, node.crt, and node.key (chmod 0600) to /etc/kule-agent/pki/, set listen_addr in /etc/kule-agent/agent.yaml to <tailscale-ip>:2444, then run: sudo systemctl restart kule-agent"
    fi
  fi
  if [[ "$ROLE" == "hub" || "$ROLE" == "both" ]]; then
    systemctl enable kule || true
    systemctl restart kule || log "WARNING: failed to restart kule; inspect with 'journalctl -u kule -n 50'."
  fi
fi

log "Installation steps complete for role='${ROLE}' arch='${ARCH}'."
cat <<'NEXT'

Next recommended steps:
  1. Generate your offline zero-knowledge backup key (keep private key off the Hub):
       kule backup-keygen --out ./backup-age-key.txt
     Add the printed `backup_age_recipient: "age1..."` to /etc/kule/kule.yaml, then restart the Hub:
       sudo systemctl restart kule
  2. Create your 2FA-enabled Hub administrator (hidden password prompt; use --password-stdin in scripts):
       sudo -u kule kule admin create --db /var/lib/kule/kule.db --username admin --enable-totp
  3. Expose the Hub over your Tailscale overlay (Unix socket):
       sudo tailscale serve --bg --https=2443 unix:/run/kule/kule.sock
  4. Verify mTLS, SQLite integrity, and Vault-HMAC audit chain:
       sudo -u kule kule doctor --config /etc/kule/kule.yaml
  5. To enroll another worker node (run as root because ca.key is root:0600):
       sudo kule issue-node --pki-dir /etc/kule/pki --name node-02 --ips 127.0.0.1,<tailscale-ip> --dns node-02,localhost --out /root/node-02-pki
NEXT
