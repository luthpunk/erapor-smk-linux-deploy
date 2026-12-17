#!/bin/sh
set -eu

if [ "$(id -u)" -ne 0 ]; then
  exec sudo -E sh "$0" "$@"
fi

app_dir="${APP_DIR:-/var/www/erapor}"
web_port="${WEB_PORT:-8080}"

cat > /etc/nginx/sites-available/erapor <<EOF
server {
    listen $web_port;
    listen [::]:$web_port;
    server_name _;

    root $app_dir/public;
    index index.php;
    client_max_body_size 512M;

    set \$fcgi_https "";
    if (\$http_x_forwarded_proto = "https") {
        set \$fcgi_https "on";
    }
    set \$fcgi_host \$http_host;
    if (\$http_x_forwarded_host != "") {
        set \$fcgi_host \$http_x_forwarded_host;
    }

    location / {
        try_files \$uri \$uri/ /index.php?\$query_string;
    }

    location ~ \.php\$ {
        include snippets/fastcgi-php.conf;
        fastcgi_pass unix:/run/php/php8.2-fpm.sock;
        fastcgi_read_timeout 3600;
        fastcgi_send_timeout 3600;
        fastcgi_param HTTP_PROXY "";
        fastcgi_param HTTP_HOST \$fcgi_host;
        fastcgi_param SERVER_NAME \$fcgi_host;
        fastcgi_param HTTPS \$fcgi_https;
        fastcgi_param HTTP_X_FORWARDED_PROTO \$http_x_forwarded_proto;
    }

    location ~ /\. {
        deny all;
    }

    location ~* \.(?:sql|env|ini|log|bak)\$ {
        deny all;
    }
}
EOF

pg_ctlcluster 14 main start || true
mkdir -p /run/php
chown www-data:www-data /run/php
nginx -t
service php8.2-fpm restart
service nginx restart

if [ -f /root/.erapor-tunnel-token ] && command -v cloudflared >/dev/null 2>&1; then
  pkill -f "cloudflared tunnel" 2>/dev/null || true
  TOKEN="$(tr -d '\r\n' < /root/.erapor-tunnel-token)"
  nohup cloudflared tunnel --no-autoupdate run --token "$TOKEN" >/var/log/cloudflared-erapor.log 2>&1 &
  echo "Cloudflare Tunnel dijalankan di background."
fi

echo "e-Rapor SMK aktif kembali!"
if [ -n "${CODESPACE_NAME:-}" ]; then
  echo "URL: https://${CODESPACE_NAME}-${web_port}.${GITHUB_CODESPACES_PORT_FORWARDING_DOMAIN:-app.github.dev}"
fi
