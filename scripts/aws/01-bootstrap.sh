#!/usr/bin/env bash
# Run ONCE on the new EC2 instance as the ubuntu user (plan section 4).
# Needs no passwords. Safe to run again: each step checks before it acts.
# From your laptop, copy both scripts over, then run this one on the instance:
#   scp -i ~/.ssh/aws-isba-4775 scripts/aws/*.sh ubuntu@<elastic-ip>:~
#   ssh -i ~/.ssh/aws-isba-4775 ubuntu@<elastic-ip>
#   bash 01-bootstrap.sh
set -euo pipefail

REPO="https://github.com/sharav07/career-platform.git"
BRANCH="${BRANCH:-aws-migration}"
APP_DIR="/opt/career-platform"

echo "== 1/6 Update packages"
sudo apt-get update -y
sudo DEBIAN_FRONTEND=noninteractive apt-get upgrade -y

echo "== 2/6 Install nginx, git, certbot, PostgreSQL 18 client"
sudo DEBIAN_FRONTEND=noninteractive apt-get install -y nginx git curl certbot python3-certbot-nginx
if ! sudo DEBIAN_FRONTEND=noninteractive apt-get install -y postgresql-client-18; then
  echo "postgresql-client-18 is not in the Ubuntu archive here. Adding the official PostgreSQL repository."
  sudo apt-get install -y postgresql-common
  sudo /usr/share/postgresql-common/pgdg/apt.postgresql.org.sh -y
  sudo DEBIAN_FRONTEND=noninteractive apt-get install -y postgresql-client-18
fi
pg_restore --version

echo "== 3/6 Add 1 GB swap (the t3.micro has 1 GiB of memory)"
if ! swapon --show | grep -q /swapfile; then
  sudo fallocate -l 1G /swapfile
  sudo chmod 600 /swapfile
  sudo mkswap /swapfile
  sudo swapon /swapfile
  grep -q '^/swapfile' /etc/fstab || echo '/swapfile none swap sw 0 0' | sudo tee -a /etc/fstab >/dev/null
fi
free -h

echo "== 4/6 Install uv"
if [ ! -x "$HOME/.local/bin/uv" ]; then
  curl -LsSf https://astral.sh/uv/install.sh | sh
fi
export PATH="$HOME/.local/bin:$PATH"
uv --version

echo "== 5/6 Get the app code ($BRANCH)"
sudo mkdir -p "$APP_DIR"
sudo chown ubuntu:ubuntu "$APP_DIR"
if [ ! -d "$APP_DIR/.git" ]; then
  git clone "$REPO" "$APP_DIR"
fi
cd "$APP_DIR"
git fetch origin
git checkout "$BRANCH"
git pull --ff-only origin "$BRANCH"

echo "== 6/6 Install Python dependencies (production only)"
uv sync --locked --no-dev
test -x "$APP_DIR/.venv/bin/uvicorn" && echo "uvicorn installed"

echo
echo "Done. Next: copy the dump to this machine from your laptop, then run 02-restore-and-start.sh."
