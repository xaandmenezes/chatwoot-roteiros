#!/usr/bin/env bash
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
RUBY_VERSION="$(tr -d '[:space:]' < "$REPO_ROOT/.ruby-version")"
NODE_VERSION="$(tr -d '[:space:]' < "$REPO_ROOT/.nvmrc")"
PNPM_VERSION="10.2.0"
BUNDLER_VERSION="2.5.16"
PGDATA="$HOME/.local/share/chatwoot-pgdata"
PGLOG="$HOME/.local/share/chatwoot-pg.log"
REDIS_DIR="$HOME/.local/share/chatwoot-redis"

# Ensure non-interactive shells can source ~/.bashrc exports
if [ -f "$HOME/.bashrc" ]; then
  sed -i '/case \$- in/,/esac/d' "$HOME/.bashrc" 2>/dev/null || true
fi

# 1. Install Ubuntu system dependencies if any required binary/package is missing
REQUIRED_PACKAGES=(
  build-essential
  pkg-config
  libpq-dev
  libvips-dev
  libyaml-dev
  libffi-dev
  libssl-dev
  zlib1g-dev
  libreadline-dev
  libgmp-dev
  libprotobuf-dev
  protobuf-compiler
  imagemagick
  postgresql
  postgresql-contrib
  postgresql-16-pgvector
  redis-server
)

MISSING_PACKAGES=()
for pkg in "${REQUIRED_PACKAGES[@]}"; do
  if ! dpkg-query -W -f='${Status}' "$pkg" 2>/dev/null | grep -q '^install ok installed$'; then
    MISSING_PACKAGES+=("$pkg")
  fi
done

if [ "${#MISSING_PACKAGES[@]}" -gt 0 ]; then
  sudo DEBIAN_FRONTEND=noninteractive apt-get update
  sudo DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends "${MISSING_PACKAGES[@]}"
fi

# 2. Install Node and pnpm via nvm (prefer existing /opt/nvm when present)
export NVM_DIR="${NVM_DIR:-/opt/nvm}"
if [ -s "$NVM_DIR/nvm.sh" ]; then
  # shellcheck source=/dev/null
  . "$NVM_DIR/nvm.sh"
  if ! nvm ls "$NODE_VERSION" >/dev/null 2>&1; then
    nvm install "$NODE_VERSION"
  fi
  nvm alias default "$NODE_VERSION" >/dev/null
  nvm use "$NODE_VERSION" >/dev/null
  NODE_BIN_DIR="$(dirname "$(nvm which "$NODE_VERSION")")"
  if [ -d "$NVM_DIR/versions/node/v${NODE_VERSION}" ]; then
    ln -sfn "$NVM_DIR/versions/node/v${NODE_VERSION}" "$NVM_DIR/current"
  fi
else
  NODE_BIN_DIR="$(dirname "$(command -v node)")"
fi

export PATH="$HOME/.local/share/mise/shims:$HOME/.local/bin:${NODE_BIN_DIR}:$PATH"

if ! pnpm --version 2>/dev/null | grep -qx "$PNPM_VERSION"; then
  npm install -g "pnpm@${PNPM_VERSION}"
fi

# 3. Install mise, Ruby, and Bundler
if ! command -v mise >/dev/null 2>&1 && [ ! -x "$HOME/.local/bin/mise" ]; then
  curl -fsSL https://mise.run | sh
fi
mise settings set ruby.compile false
mise trust "$REPO_ROOT"
if ! mise ls ruby "$RUBY_VERSION" 2>/dev/null | grep -q "$RUBY_VERSION"; then
  MISE_RUBY_COMPILE=0 mise install "ruby@${RUBY_VERSION}"
fi
mise use -g "ruby@${RUBY_VERSION}"
mise reshim
if ! gem list -i bundler -v "$BUNDLER_VERSION" >/dev/null 2>&1; then
  gem install bundler -v "$BUNDLER_VERSION" --no-document
  mise reshim
fi

# Persist PATH idempotently in ~/.bashrc
PATH_LINE="export PATH=\"\$HOME/.local/share/mise/shims:\$HOME/.local/bin:${NODE_BIN_DIR}:\$PATH\""
touch "$HOME/.bashrc"
grep -qxF "$PATH_LINE" "$HOME/.bashrc" || echo "$PATH_LINE" >> "$HOME/.bashrc"

# 4. Start user-owned PostgreSQL 16 cluster
if [ ! -f "$PGDATA/PG_VERSION" ]; then
  mkdir -p "$PGDATA"
  /usr/lib/postgresql/16/bin/initdb -D "$PGDATA" -U postgres --auth=trust --encoding=UTF8 --locale=C.UTF-8
  grep -q "^shared_preload_libraries" "$PGDATA/postgresql.conf" || \
    echo "shared_preload_libraries = 'pg_stat_statements'" >> "$PGDATA/postgresql.conf"
fi
if ! pg_isready -h 127.0.0.1 -p 5432 >/dev/null 2>&1; then
  /usr/lib/postgresql/16/bin/pg_ctl -D "$PGDATA" -l "$PGLOG" -o "-k /tmp -h 127.0.0.1 -p 5432" start
fi
pg_isready -h 127.0.0.1 -p 5432 >/dev/null

# 5. Start local Redis
mkdir -p "$REDIS_DIR"
if ! redis-cli -h 127.0.0.1 -p 6379 ping 2>/dev/null | grep -q PONG; then
  redis-server --daemonize yes --bind 127.0.0.1 --port 6379 --dir "$REDIS_DIR" --logfile "$REDIS_DIR/redis.log"
fi
redis-cli -h 127.0.0.1 -p 6379 ping >/dev/null

# 6. Bootstrap gitignored .env (never overwrite existing file or embed static secrets)
cd "$REPO_ROOT"
if [ ! -f .env ]; then
  cp .env.example .env
  sed -i -e 's|^POSTGRES_HOST=postgres$|POSTGRES_HOST=localhost|' \
         -e 's|^REDIS_URL=redis://redis:6379$|REDIS_URL=redis://localhost:6379|' \
         -e 's|^FRONTEND_URL=http://0\.0\.0\.0:3000$|FRONTEND_URL=http://localhost:3000|' \
         -e "s|^SECRET_KEY_BASE=replace_with_lengthy_secure_hex$|SECRET_KEY_BASE=$(openssl rand -hex 64)|" \
         .env
fi

# 7. Install Ruby and JS dependencies
bundle check >/dev/null 2>&1 || bundle install --jobs="$(nproc)" --retry=3
mise reshim
pnpm install --frozen-lockfile

# 8. Prepare development and test databases without modifying tracked schema/model files
prepare_db() {
  local rails_env="$1"
  local db_name="$2"
  local run_seed="$3"

  if ! psql -h 127.0.0.1 -p 5432 -U postgres -lqt | cut -d '|' -f 1 | grep -qw "$db_name"; then
    RAILS_ENV="$rails_env" ANNOTATERB_SKIP_ON_DB_TASKS=1 POSTGRES_STATEMENT_TIMEOUT=600s bundle exec rails db:create
  fi

  if ! psql -h 127.0.0.1 -p 5432 -U postgres -d "$db_name" -tAc "SELECT 1 FROM information_schema.tables WHERE table_name='ar_internal_metadata'" 2>/dev/null | grep -q 1; then
    RAILS_ENV="$rails_env" ANNOTATERB_SKIP_ON_DB_TASKS=1 POSTGRES_STATEMENT_TIMEOUT=600s bundle exec rails db:schema:load
  fi

  if RAILS_ENV="$rails_env" ANNOTATERB_SKIP_ON_DB_TASKS=1 bundle exec rails db:migrate:status 2>/dev/null | grep -qE '^\s+down\s+'; then
    RAILS_ENV="$rails_env" ANNOTATERB_SKIP_ON_DB_TASKS=1 POSTGRES_STATEMENT_TIMEOUT=600s bundle exec rails runner \
      "Rails.application.load_tasks; ActiveRecord.dump_schema_after_migration = false; Rake::Task['db:migrate'].invoke"
  fi

  if [ "$run_seed" = "true" ]; then
    local accounts_count
    accounts_count="$(psql -h 127.0.0.1 -p 5432 -U postgres -d "$db_name" -tAc "SELECT count(*) FROM accounts" 2>/dev/null | tr -d '[:space:]')"
    if [ "${accounts_count:-0}" = "0" ]; then
      RAILS_ENV="$rails_env" ANNOTATERB_SKIP_ON_DB_TASKS=1 POSTGRES_STATEMENT_TIMEOUT=600s bundle exec rails db:seed
    fi
  fi
}

prepare_db development chatwoot_dev true
prepare_db test chatwoot_test false
