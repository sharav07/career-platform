#!/usr/bin/env bash
# Run on the EC2 instance after 01-bootstrap.sh and after the dump files are copied
# into the ubuntu home folder (plan sections 5 and 6). It asks for secrets with
# hidden input, so no password is typed on the command line or saved in history.
#
# Needs in ~/ : railway-2026-11-02.dump
set -euo pipefail

APP_DIR="/opt/career-platform"
DUMP="$HOME/railway-2026-11-02.dump"
DB="career"
MASTER_USER="cpadmin"
APP_USER="career_app"
SERVER_NAME="${SERVER_NAME:-aws.sharavjiwrajka.me}"

[ -f "$DUMP" ] || { echo "Missing $DUMP. Copy it from your laptop with scp first."; exit 1; }

read -r -p "RDS endpoint (host name only, from the RDS console): " RDS_HOST
read -r -s -p "RDS master password (cpadmin): " MASTER_PW; echo
read -r -s -p "App password for career_app (letters and digits only): " APP_PW; echo
read -r -p "Expected SHA-256 of the dump (from 'shasum -a 256' on your laptop): " EXPECTED_SHA

case "$APP_PW" in *[!A-Za-z0-9]*) echo "App password must be letters and digits only."; exit 1;; esac

echo "== 1/7 Check the dump hash"
ACTUAL_SHA="$(sha256sum "$DUMP" | cut -d' ' -f1)"
if [ "$ACTUAL_SHA" != "$EXPECTED_SHA" ]; then
  echo "STOP: hash differs. expected=$EXPECTED_SHA actual=$ACTUAL_SHA"
  exit 1
fi
chmod 600 "$DUMP"
echo "hash matches"

export PGPASSWORD="$MASTER_PW"
PSQL=(psql -h "$RDS_HOST" -U "$MASTER_USER" -d "$DB" -v ON_ERROR_STOP=1 -X -q)

echo "== 2/7 Check the database is reachable"
"${PSQL[@]}" -At -c "select version();"

echo "== 3/7 Restore into the empty database"
TABLES="$("${PSQL[@]}" -At -c "select count(*) from information_schema.tables where table_schema='public';")"
if [ "$TABLES" != "0" ]; then
  echo "The public schema already has $TABLES tables. Not restoring on top of existing data."
  echo "If a previous run failed half way, stop and ask before dropping anything."
  exit 1
fi
START=$(date +%s)
pg_restore --no-owner --no-acl -h "$RDS_HOST" -U "$MASTER_USER" -d "$DB" "$DUMP"
echo "restore took $(( $(date +%s) - START )) seconds"

echo "== 4/7 Compare table counts with the Railway backup"
check() { # table expected
  local got
  got="$("${PSQL[@]}" -At -c "select count(*) from $1;")"
  if [ "$got" = "$2" ]; then echo "ok    $1 = $got"; else echo "DIFF  $1 expected $2 got $got"; BAD=1; fi
}
BAD=0
check profiles 1
check profile_links 3
check experiences 11
check experience_achievements 33
check education 2
check projects 1
check project_links 1
check skill_groups 0
check skills 0
check certifications 0
[ "$BAD" = "0" ] || { echo "STOP: counts do not match the Railway backup."; exit 1; }

echo "== 5/7 Create the read-only app user"
EXISTS="$("${PSQL[@]}" -At -c "select 1 from pg_roles where rolname='$APP_USER';")"
if [ "$EXISTS" = "1" ]; then
  "${PSQL[@]}" -v pw="$APP_PW" <<'SQL'
ALTER ROLE career_app LOGIN PASSWORD :'pw';
SQL
else
  "${PSQL[@]}" -v pw="$APP_PW" <<'SQL'
CREATE ROLE career_app LOGIN PASSWORD :'pw';
SQL
fi
"${PSQL[@]}" <<'SQL'
GRANT CONNECT ON DATABASE career TO career_app;
GRANT USAGE ON SCHEMA public TO career_app;
GRANT SELECT ON ALL TABLES IN SCHEMA public TO career_app;
SQL
unset PGPASSWORD
export PGPASSWORD="$APP_PW"
APP_PSQL=(psql -h "$RDS_HOST" -U "$APP_USER" -d "$DB" -X -q)
echo "career_app can read: $("${APP_PSQL[@]}" -At -c 'select count(*) from profiles;') profile row(s)"
if "${APP_PSQL[@]}" -c "delete from profiles where false;" >/dev/null 2>&1; then
  echo "STOP: career_app can write. It must be read-only."; exit 1
else
  echo "career_app is refused on DELETE, as intended"
fi
unset PGPASSWORD MASTER_PW

echo "== 6/7 App environment file, systemd service, Nginx"
sudo mkdir -p /etc/career-platform
printf 'DATABASE_URL=postgresql://%s:%s@%s:5432/%s?sslmode=require\n' "$APP_USER" "$APP_PW" "$RDS_HOST" "$DB" | sudo tee /etc/career-platform/env >/dev/null
sudo chown root:root /etc/career-platform/env
sudo chmod 600 /etc/career-platform/env

sudo tee /etc/systemd/system/career-platform.service >/dev/null <<UNIT
[Unit]
Description=Career platform (FastAPI)
After=network.target

[Service]
User=ubuntu
WorkingDirectory=$APP_DIR
EnvironmentFile=/etc/career-platform/env
ExecStart=$APP_DIR/.venv/bin/uvicorn app.main:app --host 127.0.0.1 --port 8000 --workers 2 --proxy-headers
Restart=on-failure

[Install]
WantedBy=multi-user.target
UNIT

sudo tee /etc/nginx/sites-available/career-platform >/dev/null <<NGINX
server {
    listen 80;
    server_name $SERVER_NAME;

    location / {
        proxy_pass http://127.0.0.1:8000;
        proxy_set_header Host \$host;
        proxy_set_header X-Real-IP \$remote_addr;
        proxy_set_header X-Forwarded-For \$proxy_add_x_forwarded_for;
        proxy_set_header X-Forwarded-Proto \$scheme;
    }
}
NGINX
sudo ln -sf /etc/nginx/sites-available/career-platform /etc/nginx/sites-enabled/career-platform
sudo rm -f /etc/nginx/sites-enabled/default
sudo nginx -t
sudo systemctl daemon-reload
sudo systemctl enable --now career-platform
sudo systemctl reload nginx
sleep 3

echo "== 7/7 Check the app"
curl -fsS http://127.0.0.1:8000/health; echo
CODE="$(curl -s -o /dev/null -w '%{http_code}' http://127.0.0.1:8000/)"
echo "GET / returned $CODE (must be 200, not the 503 fallback)"
[ "$CODE" = "200" ] || { sudo journalctl -u career-platform -n 30 --no-pager; exit 1; }

shred -u "$DUMP" 2>/dev/null || rm -f "$DUMP"
echo "Dump deleted from this machine. Originals stay on your laptop and in iCloud."
echo
echo "Done. Next: Cloudflare A record for $SERVER_NAME, then:"
echo "  sudo certbot --nginx -d $SERVER_NAME --redirect"
