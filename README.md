# e-Rapor SMK Linux Deployment

Unofficial deployment tooling for running the official e-Rapor SMK Windows
package on Ubuntu Linux.

This repository does **not** contain or redistribute e-Rapor, its installer,
its extracted source, school databases, backups, credentials, or government
branding. The installer is downloaded from the official URL at deployment
time.

## Status

Validated with:

- Ubuntu 22.04 LTS amd64
- e-Rapor SMK 2025.1
- PHP 8.2 and ionCube Loader
- PostgreSQL 14
- Nginx and PHP-FPM

The login page, built-in `.xsp` backup, and built-in restore flow were tested
successfully on Linux. Dapodik integration was not tested.

## Requirements

- A fresh Ubuntu 22.04 amd64 VPS
- Root or passwordless `sudo`
- At least 2 GB RAM and 20 GB free disk
- A DNS hostname pointing to the VPS when HTTPS is enabled
- Permission to download and use the official e-Rapor package

## Install

Review the script before running it.

```bash
git clone https://github.com/luthpunk/erapor-smk-linux-deploy.git
cd erapor-smk-linux-deploy

sudo DOMAIN=erapor.example.org \
  INSTALLER_URL='https://smk.kemendikdasmen.go.id/storage/Instaler%20e-Rapor%20SMK%20Versi%202025.1.exe' \
  INSTALLER_SHA256='5cb4e37bbf15c3d72468109188b186418c20a4feeea18faa9099f1721712fb15' \
  ./install.sh
```

Without a domain, omit `DOMAIN`. Nginx will listen on the server IP over HTTP.
HTTPS can be enabled later:

```bash
sudo DOMAIN=erapor.example.org ./scripts/enable-https.sh
```

Temporary administrator credentials are written to:

```text
/root/erapor-admin-credentials.txt
```

Delete that file after changing the password in e-Rapor.

## Backups

The installer enables a daily PostgreSQL backup timer. Dumps are stored in
`/var/backups/erapor` and retained for 14 days.

The application's built-in `.xsp` backup remains available from the
administrator menu. Keep copies outside the VPS.

## Security

- PostgreSQL listens only on localhost.
- Only SSH, HTTP, and HTTPS are allowed through UFW.
- The Nginx document root is limited to the application's `public` directory.
- Cookies are marked Secure and HttpOnly when HTTPS is enabled.
- Installer payloads, databases, backups, and secrets are excluded by
  `.gitignore`.

Rotate VPS passwords and any DNS API tokens after provisioning. Do not commit
school data or application payloads.

## Disclaimer

This project is independent and is not affiliated with or endorsed by
Kemendikdasmen or the e-Rapor developers. Users remain responsible for
complying with the upstream application's terms and official guidance.
