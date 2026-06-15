# Deployment e-Rapor SMK di Linux

Peralatan deployment tidak resmi untuk menjalankan paket resmi e-Rapor SMK
versi Windows pada Ubuntu Linux.

Repository ini **tidak** menyertakan atau mendistribusikan ulang aplikasi
e-Rapor, installer, hasil ekstraksi kode, database sekolah, berkas backup,
kredensial, atau identitas visual pemerintah. Installer diunduh dari URL resmi
saat proses deployment.

## Status Pengujian

Telah diuji menggunakan:

- Ubuntu 22.04 LTS amd64
- e-Rapor SMK 2025.1
- PHP 8.2 dan ionCube Loader
- PostgreSQL 14
- Nginx dan PHP-FPM

Halaman login, fitur backup bawaan `.xsp`, dan proses restore bawaan telah
berhasil diuji di Linux. Integrasi Dapodik belum diuji.

## Persyaratan

- VPS baru dengan Ubuntu 22.04 amd64
- Akses root atau `sudo` tanpa password
- Minimal RAM 2 GB dan ruang disk kosong 20 GB
- Hostname DNS yang mengarah ke VPS jika HTTPS akan digunakan
- Izin untuk mengunduh dan menggunakan paket resmi e-Rapor

## Instalasi

Periksa isi script sebelum menjalankannya.

```bash
git clone https://github.com/luthpunk/erapor-smk-linux-deploy.git
cd erapor-smk-linux-deploy

sudo DOMAIN=erapor.example.org ./install.sh
```

URL installer resmi e-Rapor SMK 2025.1 dan checksum SHA-256 sudah menjadi nilai
default. Pengguna tidak perlu mengubah script. Variabel `INSTALLER_URL` dan
`INSTALLER_SHA256` tetap dapat diisi melalui environment untuk menggunakan
rilis resmi yang berbeda.

Jika belum memiliki domain, hapus variabel `DOMAIN`. Nginx akan melayani
aplikasi melalui alamat IP server menggunakan HTTP. HTTPS dapat diaktifkan
kemudian:

```bash
sudo ./install.sh

# Aktifkan HTTPS setelah domain tersedia:
sudo DOMAIN=erapor.example.org ./scripts/enable-https.sh
```

Kredensial administrator sementara disimpan di:

```text
/root/erapor-admin-credentials.txt
```

Hapus berkas tersebut setelah mengganti password melalui aplikasi e-Rapor.

## Backup

Installer mengaktifkan timer backup PostgreSQL harian. Berkas dump disimpan di
`/var/backups/erapor` selama 14 hari.

Fitur backup bawaan `.xsp` tetap tersedia melalui menu administrator. Simpan
salinannya di luar VPS.

## Keamanan

- PostgreSQL hanya mendengarkan koneksi dari localhost.
- UFW hanya mengizinkan akses SSH, HTTP, dan HTTPS.
- Document root Nginx dibatasi ke direktori `public` milik aplikasi.
- Cookie ditandai sebagai Secure dan HttpOnly ketika HTTPS aktif.
- Payload installer, database, backup, dan rahasia dikecualikan melalui
  `.gitignore`.

Ganti password VPS dan token API DNS setelah provisioning. Jangan commit data
sekolah atau payload aplikasi.

## Penafian

Proyek ini bersifat independen serta tidak berafiliasi atau didukung oleh
Kemendikdasmen maupun pengembang e-Rapor. Pengguna bertanggung jawab untuk
mematuhi ketentuan aplikasi resmi dan panduan dari pihak pengembang.
