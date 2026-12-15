#!/bin/sh
set -eu

if [ "$(id -u)" -ne 0 ]; then
  exec sudo -E sh "$0" "$@"
fi

web_port="${WEB_PORT:-8080}"

pg_ctlcluster 14 main start || true
mkdir -p /run/php
chown www-data:www-data /run/php
service php8.2-fpm restart
service nginx restart

echo "e-Rapor SMK aktif kembali!"
if [ -n "${CODESPACE_NAME:-}" ]; then
  echo "URL: https://${CODESPACE_NAME}-${web_port}.${GITHUB_CODESPACES_PORT_FORWARDING_DOMAIN:-app.github.dev}"
fi
