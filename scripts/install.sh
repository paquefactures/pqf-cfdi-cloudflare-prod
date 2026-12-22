#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."

die() { echo "error: $*" >&2; exit 1; }

[[ "${EUID}" -eq 0 ]] || die "ejecuta este script con sudo"
command -v cloudflared >/dev/null || die "falta cloudflared en /usr/local/bin (ver docs/RUNBOOK.md)"

cfg_source="cloudflared/config.yml"
[[ -f "$cfg_source" ]] || die "crea cloudflared/config.yml desde cloudflared/config.example.yml y edita UUID y dominio"
if grep -q 'REEMPLAZAR' "$cfg_source"; then
  die "cloudflared/config.yml aún contiene REEMPLAZAR"
fi

creds_source="${1:-${CLOUDFLARED_CREDENTIALS:-}}"
if [[ -n "$creds_source" ]]; then
  [[ -f "$creds_source" ]] || die "no existe el archivo de credenciales: $creds_source"
elif [[ ! -f /etc/cloudflared/credentials.json ]]; then
  die "pasa la ruta de las credenciales: sudo ./scripts/install.sh ~/.cloudflared/<UUID>.json"
fi

cloudflared tunnel --config "$cfg_source" ingress validate

if ! id -u cloudflared >/dev/null 2>&1; then
  useradd --system --no-create-home --shell /usr/sbin/nologin cloudflared
fi

install -d -m 0750 -o root -g cloudflared /etc/cloudflared
install -m 0640 -o root -g cloudflared "$cfg_source" /etc/cloudflared/config.yml
if [[ -n "$creds_source" ]]; then
  install -m 0640 -o root -g cloudflared "$creds_source" /etc/cloudflared/credentials.json
else
  chown root:cloudflared /etc/cloudflared/credentials.json
  chmod 0640 /etc/cloudflared/credentials.json
fi

install -m 0644 -o root -g root systemd/cloudflared.service /etc/systemd/system/cloudflared.service
systemctl daemon-reload
systemctl enable cloudflared.service
systemctl restart cloudflared.service

echo "==> cloudflared instalado y activo"
systemctl --no-pager --lines=0 status cloudflared.service
