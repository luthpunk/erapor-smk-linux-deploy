#!/bin/sh
set -eu

if [ "$(id -u)" -ne 0 ]; then
  echo "Jalankan script ini sebagai root." >&2
  exit 1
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
  echo "Installer ini ditujukan untuk Ubuntu 22.04 LTS." >&2
  exit 1
fi

INSTALLER_URL="${INSTALLER_URL:-https://smk.kemendikdasmen.go.id/storage/Instaler%20e-Rapor%20SMK%20Versi%202025.1.exe}"
INSTALLER_SHA256="${INSTALLER_SHA256:-5cb4e37bbf15c3d72468109188b186418c20a4feeea18faa9099f1721712fb15}"

repo_dir="$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)"
app_dir="${APP_DIR:-/var/www/erapor}"
db_name="${DB_NAME:-db_neweraporsmk}"
db_port="${DB_PORT:-54975}"
domain="${DOMAIN:-_}"
work_dir="/var/lib/erapor-installer"
installer="$work_dir/erapor-installer.exe"
extract_dir="$work_dir/extracted"

case "$app_dir" in
  /*) ;;
  *) echo "APP_DIR harus berupa path absolut." >&2; exit 1 ;;
esac
case "$db_name" in
  *[!A-Za-z0-9_]*|'') echo "DB_NAME mengandung karakter yang tidak valid." >&2; exit 1 ;;
esac
case "$db_port" in
  *[!0-9]*|'') echo "DB_PORT harus berupa angka." >&2; exit 1 ;;
esac
case "$domain" in
  *[!A-Za-z0-9._-]*) echo "DOMAIN mengandung karakter yang tidak valid." >&2; exit 1 ;;
esac

export DEBIAN_FRONTEND=noninteractive

apt-get update
apt-get install -y \
  ca-certificates curl software-properties-common postgresql-14 \
  postgresql-client-14 nginx certbot python3-certbot-nginx ufw rsync xz-utils \
  openssl

add-apt-repository -y ppa:ondrej/php
apt-get update
apt-get install -y \
  php8.2-cli php8.2-fpm php8.2-common php8.2-curl php8.2-gd php8.2-intl \
  php8.2-mbstring php8.2-pgsql php8.2-xml php8.2-zip php8.2-bz2

if ! swapon --show --noheadings | grep -q .; then
  fallocate -l 2G /swapfile
  chmod 600 /swapfile
  mkswap /swapfile
  swapon /swapfile
  grep -q '^/swapfile ' /etc/fstab || echo '/swapfile none swap sw 0 0' >> /etc/fstab
fi

mkdir -p "$work_dir"
curl -fL --retry 3 "$INSTALLER_URL" -o "$installer"
printf '%s  %s\n' "$INSTALLER_SHA256" "$installer" | sha256sum -c -

inno_version=1.9
inno_archive="$work_dir/innoextract.tar.xz"
inno_url="https://constexpr.org/innoextract/files/innoextract-$inno_version/innoextract-$inno_version-linux.tar.xz"
curl -fL "$inno_url" -o "$inno_archive"
curl -fL \
  "https://constexpr.org/innoextract/files/innoextract-$inno_version/SHA256SUMS" \
  -o "$work_dir/innoextract-SHA256SUMS"
(
  cd "$work_dir"
  grep "innoextract-$inno_version-linux.tar.xz\$" innoextract-SHA256SUMS \
    | sed "s|innoextract-$inno_version-linux.tar.xz|$(basename "$inno_archive")|" \
    | sha256sum -c -
)
tar -xJf "$inno_archive" -C "$work_dir"
innoextract="$work_dir/innoextract-$inno_version-linux/innoextract"

rm -rf "$extract_dir"
mkdir -p "$extract_dir"
"$innoextract" --extract --output-dir "$extract_dir" "$installer"

ioncube_archive="$work_dir/ioncube.tar.gz"
curl -fL \
  'https://downloads.ioncube.com/loader_downloads/ioncube_loaders_lin_x86-64.tar.gz' \
  -o "$ioncube_archive"
tar -xzf "$ioncube_archive" -C "$work_dir"
php_ext_dir="$(php8.2 -r 'echo ini_get("extension_dir");')"
install -m 0644 "$work_dir/ioncube/ioncube_loader_lin_8.2.so" \
  "$php_ext_dir/ioncube_loader_lin_8.2.so"
printf 'zend_extension=%s/ioncube_loader_lin_8.2.so\n' "$php_ext_dir" \
  > /etc/php/8.2/mods-available/ioncube.ini
ln -sf /etc/php/8.2/mods-available/ioncube.ini /etc/php/8.2/cli/conf.d/00-ioncube.ini
ln -sf /etc/php/8.2/mods-available/ioncube.ini /etc/php/8.2/fpm/conf.d/00-ioncube.ini

systemctl enable --now postgresql php8.2-fpm nginx
sudo -u postgres psql -v ON_ERROR_STOP=1 \
  -c "ALTER SYSTEM SET port = '$db_port';"
systemctl restart postgresql

if ! sudo -u postgres psql -p "$db_port" -Atc \
  "SELECT 1 FROM pg_database WHERE datname='$db_name'" | grep -q 1; then
  sudo -u postgres createdb -p "$db_port" "$db_name"
  sudo -u postgres psql -p "$db_port" -d "$db_name" \
    -f "$extract_dir/app/temp/dberaporkemd2025.sql"
fi

mkdir -p "$app_dir"
rsync -a --delete "$extract_dir/app/wwwroot/" "$app_dir/"

db_password_sql="$work_dir/set-db-password.sql"
cd "$app_dir"
php -r '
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

admin_password="$(openssl rand -base64 18 | tr -d '\n')"
admin_hash="$(printf '%s' "$admin_password" | sha512sum | cut -d' ' -f1)"
admin_salt="$(sudo -u postgres psql -p "$db_port" -d "$db_name" -Atc \
  "SELECT salt FROM public.user_login WHERE userid='administrator'")"
stored_hash="$(printf '%s' "$admin_hash$admin_salt" | sha512sum | cut -d' ' -f1)"
sudo -u postgres psql -p "$db_port" -d "$db_name" -v ON_ERROR_STOP=1 \
  -c "UPDATE public.user_login
      SET password='$stored_hash', is_logged_in=0
      WHERE userid='administrator';" >/dev/null
credentials_file="/root/erapor-admin-credentials.txt"
umask 077
cat > "$credentials_file" <<EOF
Username: administrator
Password sementara: $admin_password
EOF

chown -R www-data:www-data "$app_dir"
find "$app_dir" -type d -exec chmod 750 {} \;
find "$app_dir" -type f -exec chmod 640 {} \;
find "$app_dir/public" "$app_dir/writable" -type d -exec chmod 770 {} \;
find "$app_dir/public" "$app_dir/writable" -type f -exec chmod 660 {} \;

sed -i 's/^;\?date.timezone =.*/date.timezone = Asia\/Jakarta/' /etc/php/8.2/fpm/php.ini
sed -i 's/^memory_limit =.*/memory_limit = 512M/' /etc/php/8.2/fpm/php.ini
sed -i 's/^max_execution_time =.*/max_execution_time = 0/' /etc/php/8.2/fpm/php.ini
sed -i 's/^max_input_time =.*/max_input_time = -1/' /etc/php/8.2/fpm/php.ini
sed -i 's/^post_max_size =.*/post_max_size = 512M/' /etc/php/8.2/fpm/php.ini
sed -i 's/^upload_max_filesize =.*/upload_max_filesize = 512M/' /etc/php/8.2/fpm/php.ini
sed -i 's/^pm.max_children =.*/pm.max_children = 8/' /etc/php/8.2/fpm/pool.d/www.conf
sed -i 's/^pm.start_servers =.*/pm.start_servers = 2/' /etc/php/8.2/fpm/pool.d/www.conf
sed -i 's/^pm.min_spare_servers =.*/pm.min_spare_servers = 1/' /etc/php/8.2/fpm/pool.d/www.conf
sed -i 's/^pm.max_spare_servers =.*/pm.max_spare_servers = 3/' /etc/php/8.2/fpm/pool.d/www.conf

sed \
  -e "s|__SERVER_NAME__|$domain|g" \
  -e "s|__APP_DIR__|$app_dir|g" \
  "$repo_dir/templates/nginx.conf.template" > /etc/nginx/sites-available/erapor
ln -sf /etc/nginx/sites-available/erapor /etc/nginx/sites-enabled/erapor
rm -f /etc/nginx/sites-enabled/default

install -m 0750 "$repo_dir/scripts/backup-erapor" /usr/local/sbin/backup-erapor
install -m 0644 "$repo_dir/templates/erapor-backup.service" \
  /etc/systemd/system/erapor-backup.service
install -m 0644 "$repo_dir/templates/erapor-backup.timer" \
  /etc/systemd/system/erapor-backup.timer
systemctl daemon-reload
systemctl enable --now erapor-backup.timer

ufw allow OpenSSH
ufw allow 'Nginx Full'
ufw --force enable

nginx -t
systemctl restart php8.2-fpm
systemctl reload nginx

if [ -n "${DOMAIN:-}" ] && [ "${ENABLE_HTTPS:-1}" = "1" ]; then
  DOMAIN="$DOMAIN" APP_DIR="$app_dir" \
    LETSENCRYPT_EMAIL="${LETSENCRYPT_EMAIL:-}" \
    "$repo_dir/scripts/enable-https.sh"
fi

echo "Deployment e-Rapor selesai."
echo "Direktori aplikasi: $app_dir"
echo "PostgreSQL: 127.0.0.1:$db_port/$db_name"
echo "Kredensial administrator sementara: $credentials_file"
