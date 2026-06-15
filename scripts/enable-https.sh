#!/bin/sh
set -eu

if [ "$(id -u)" -ne 0 ]; then
  echo "Jalankan script ini sebagai root." >&2
  exit 1
fi

: "${DOMAIN:?Isi DOMAIN dengan hostname yang mengarah ke server ini}"

email_args="--register-unsafely-without-email"
if [ -n "${LETSENCRYPT_EMAIL:-}" ]; then
  email_args="--email $LETSENCRYPT_EMAIL"
fi

# shellcheck disable=SC2086
certbot --nginx -d "$DOMAIN" --non-interactive --agree-tos \
  $email_args --redirect

app_dir="${APP_DIR:-/var/www/erapor}"
cat >> "$app_dir/.env" <<'EOF'

CI_ENVIRONMENT = production
app.forceGlobalSecureRequests = true
cookie.secure = true
cookie.httponly = true
cookie.samesite = Lax
session.cookieSecure = true
session.cookieHTTPOnly = true
session.cookieSameSite = Lax
EOF

chown www-data:www-data "$app_dir/.env"
chmod 640 "$app_dir/.env"

if ! grep -q 'Strict-Transport-Security' /etc/nginx/sites-available/erapor; then
  sed -i '/add_header Referrer-Policy/a\
    add_header Strict-Transport-Security "max-age=31536000" always;' \
    /etc/nginx/sites-available/erapor
fi

nginx -t
systemctl reload nginx
systemctl restart php8.2-fpm

echo "HTTPS aktif di https://$DOMAIN"
