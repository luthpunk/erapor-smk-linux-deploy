#!/bin/sh
set -eu

if [ "$(id -u)" -ne 0 ]; then
  exec sudo -E sh "$0" "$@"
fi

case "$(dpkg --print-architecture)" in
  amd64) ;;
  *)
    echo "Saat ini hanya Ubuntu amd64 yang didukung." >&2
    exit 1
    ;;
esac

. /etc/os-release
if [ "${ID:-}" != "ubuntu" ] || [ "${VERSION_ID:-}" != "22.04" ]; then
  echo "Script ini ditujukan untuk Ubuntu 22.04 LTS (Codespaces)." >&2
  exit 1
fi

INSTALLER_URL="${INSTALLER_URL:-https://smk.kemendikdasmen.go.id/storage/Instaler%20e-Rapor%20SMK%20Versi%202025.1.exe}"
INSTALLER_SHA256="${INSTALLER_SHA256:-5cb4e37bbf15c3d72468109188b186418c20a4feeea18faa9099f1721712fb15}"

app_dir="${APP_DIR:-/var/www/erapor}"
db_name="${DB_NAME:-db_neweraporsmk}"
db_port="${DB_PORT:-54975}"
web_port="${WEB_PORT:-8080}"
work_dir="/var/lib/erapor-installer"
installer="$work_dir/erapor-installer.exe"
extract_dir="$work_dir/extracted"

export DEBIAN_FRONTEND=noninteractive
export LC_ALL=C.UTF-8

echo "[1/7] Menginstal PostgreSQL 14, Nginx, dan PHP 8.2..."
apt-get update
apt-get install -y \
  ca-certificates curl software-properties-common postgresql-14 \
  postgresql-client-14 nginx rsync xz-utils openssl locales

add-apt-repository -y ppa:ondrej/php
apt-get update
apt-get install -y \
  php8.2-cli php8.2-fpm php8.2-common php8.2-curl php8.2-gd php8.2-intl \
  php8.2-mbstring php8.2-pgsql php8.2-xml php8.2-zip php8.2-bz2

echo "[2/7] Mengunduh & memverifikasi installer resmi e-Rapor SMK..."
mkdir -p "$work_dir"
if [ ! -f "$installer" ] || ! printf '%s  %s\n' "$INSTALLER_SHA256" "$installer" | sha256sum -c - >/dev/null 2>&1; then
  curl -fL --retry 3 "$INSTALLER_URL" -o "$installer"
  printf '%s  %s\n' "$INSTALLER_SHA256" "$installer" | sha256sum -c -
fi

echo "[3/7] Mengekstrak paket e-Rapor dengan innoextract..."
inno_version=1.9
inno_archive="$work_dir/innoextract.tar.xz"
innoextract="$work_dir/innoextract-$inno_version-linux/innoextract"
if [ ! -x "$innoextract" ]; then
  curl -fL "https://constexpr.org/innoextract/files/innoextract-$inno_version/innoextract-$inno_version-linux.tar.xz" -o "$inno_archive"
  curl -fL "https://constexpr.org/innoextract/files/innoextract-$inno_version/SHA256SUMS" -o "$work_dir/innoextract-SHA256SUMS"
  (
    cd "$work_dir"
    grep "innoextract-$inno_version-linux.tar.xz\$" innoextract-SHA256SUMS \
      | sed "s|innoextract-$inno_version-linux.tar.xz|$(basename "$inno_archive")|" \
      | sha256sum -c -
  )
  tar -xJf "$inno_archive" -C "$work_dir"
fi

rm -rf "$extract_dir"
mkdir -p "$extract_dir"
"$innoextract" --extract --output-dir "$extract_dir" "$installer" >/dev/null

echo "[4/7] Memasang ionCube Loader untuk PHP 8.2..."
ioncube_archive="$work_dir/ioncube.tar.gz"
if [ ! -f "$work_dir/ioncube/ioncube_loader_lin_8.2.so" ]; then
  curl -fL 'https://downloads.ioncube.com/loader_downloads/ioncube_loaders_lin_x86-64.tar.gz' -o "$ioncube_archive"
  tar -xzf "$ioncube_archive" -C "$work_dir"
fi
php_ext_dir="$(php8.2 -r 'echo ini_get("extension_dir");')"
install -m 0644 "$work_dir/ioncube/ioncube_loader_lin_8.2.so" "$php_ext_dir/ioncube_loader_lin_8.2.so"
printf 'zend_extension=%s/ioncube_loader_lin_8.2.so\n' "$php_ext_dir" > /etc/php/8.2/mods-available/ioncube.ini
ln -sf /etc/php/8.2/mods-available/ioncube.ini /etc/php/8.2/cli/conf.d/00-ioncube.ini
ln -sf /etc/php/8.2/mods-available/ioncube.ini /etc/php/8.2/fpm/conf.d/00-ioncube.ini

echo "[5/7] Menyiapkan PostgreSQL 14 (port $db_port)..."
if ! pg_lsclusters -h | grep -q '^14[[:space:]]\+main'; then
  pg_createcluster 14 main
fi
pg_ctlcluster 14 main start || true

if ! pg_isready -p "$db_port" >/dev/null 2>&1; then
  current_port="$(pg_lsclusters -h | awk '$1=="14" && $2=="main" {print $3}')"
  sudo -u postgres psql -p "${current_port:-5432}" -v ON_ERROR_STOP=1 \
    -c "ALTER SYSTEM SET port = '$db_port';"
  sed -i "s/^port = .*/port = $db_port/" /etc/postgresql/14/main/postgresql.conf
  pg_ctlcluster 14 main restart
fi

i=0
while ! pg_isready -p "$db_port" >/dev/null 2>&1; do
  i=$((i + 1))
  [ "$i" -ge 20 ] && { echo "PostgreSQL gagal aktif di port $db_port." >&2; exit 1; }
  sleep 1
done

new_db=0
if ! sudo -u postgres psql -p "$db_port" -Atc \
  "SELECT 1 FROM pg_database WHERE datname='$db_name'" | grep -q 1; then
  sudo -u postgres createdb -p "$db_port" "$db_name"
  sudo -u postgres psql -p "$db_port" -d "$db_name" \
    -f "$extract_dir/app/temp/dberaporkemd2025.sql" >/dev/null
  new_db=1
fi

echo "[6/7] Menyalin aplikasi e-Rapor & menyetel kredensial..."
mkdir -p "$app_dir"
rsync -a --delete "$extract_dir/app/wwwroot/" "$app_dir/"

db_password_sql="$work_dir/set-db-password.sql"
cd "$app_dir"
php8.2 -r '
define("ROOTPATH", getcwd() . DIRECTORY_SEPARATOR);
define("APPPATH", ROOTPATH . "app/");
define("WRITEPATH", ROOTPATH . "writable/");
define("ENVIRONMENT", "production");
require "vendor/autoload.php";
require "app/Config/Database.php";
$config = new \Config\Database();
$password = str_replace("'"'"'", "'"'"''"'"'", $config->default["password"]);
echo "ALTER USER postgres PASSWORD '"'"'" . $password . "'"'"';\n";
' > "$db_password_sql"
sudo -u postgres psql -p "$db_port" -f "$db_password_sql" >/dev/null
rm -f "$db_password_sql"

credentials_file="/root/erapor-admin-credentials.txt"
if [ "$new_db" -eq 1 ] || [ ! -f "$credentials_file" ]; then
  admin_password="$(openssl rand -base64 18 | tr -d '\n')"
  admin_hash="$(printf '%s' "$admin_password" | sha512sum | cut -d' ' -f1)"
  admin_salt="$(sudo -u postgres psql -p "$db_port" -d "$db_name" -Atc \
    "SELECT salt FROM public.user_login WHERE userid='administrator'")"
  stored_hash="$(printf '%s' "$admin_hash$admin_salt" | sha512sum | cut -d' ' -f1)"
  sudo -u postgres psql -p "$db_port" -d "$db_name" -v ON_ERROR_STOP=1 \
    -c "UPDATE public.user_login
        SET password='$stored_hash', is_logged_in=0
        WHERE userid='administrator';" >/dev/null
  umask 077
  cat > "$credentials_file" <<EOF
Username: administrator
Password sementara: $admin_password
EOF
fi

chown -R www-data:www-data "$app_dir"
find "$app_dir" -type d -exec chmod 750 {} \;
find "$app_dir" -type f -exec chmod 640 {} \;
find "$app_dir/public" "$app_dir/writable" -type d -exec chmod 770 {} \;
find "$app_dir/public" "$app_dir/writable" -type f -exec chmod 660 {} \;

echo "[7/7] Mengonfigurasi PHP-FPM & Nginx (port $web_port)..."
sed -i 's/^;\?date.timezone =.*/date.timezone = Asia\/Jakarta/' /etc/php/8.2/fpm/php.ini
sed -i 's/^memory_limit =.*/memory_limit = 512M/' /etc/php/8.2/fpm/php.ini
sed -i 's/^max_execution_time =.*/max_execution_time = 0/' /etc/php/8.2/fpm/php.ini
sed -i 's/^max_input_time =.*/max_input_time = -1/' /etc/php/8.2/fpm/php.ini
sed -i 's/^post_max_size =.*/post_max_size = 512M/' /etc/php/8.2/fpm/php.ini
sed -i 's/^upload_max_filesize =.*/upload_max_filesize = 512M/' /etc/php/8.2/fpm/php.ini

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

ln -sf /etc/nginx/sites-available/erapor /etc/nginx/sites-enabled/erapor
rm -f /etc/nginx/sites-enabled/default

mkdir -p /run/php
chown www-data:www-data /run/php
nginx -t
service php8.2-fpm restart
service nginx restart

echo ""
echo "======================================================"
echo " e-Rapor SMK SIAP DI CODESPACES!"
echo "======================================================"
cat "$credentials_file"
if [ -n "${CODESPACE_NAME:-}" ]; then
  echo "URL: https://${CODESPACE_NAME}-${web_port}.${GITHUB_CODESPACES_PORT_FORWARDING_DOMAIN:-app.github.dev}"
else
  echo "URL lokal: http://localhost:${web_port}"
fi
echo ""
echo "Tips:"
echo " - Buka tab PORTS di bawah -> pastikan port $web_port aktif."
echo " - Klik kanan port $web_port -> Port Visibility -> Public (jika ingin dibagikan ke guru lain)."
echo " - Selesai dipakai malam ini: cukup STOP Codespace (jangan Delete), Jumat tinggal buka lagi!"
echo "======================================================"
