# Utilidades comunes para los pasos de Railway (las usa cada .command)
cd "$(dirname "$0")"
export PATH="/opt/homebrew/bin:/usr/local/bin:$HOME/.homebrew/bin:$PATH"
export NVM_DIR="$HOME/.nvm"
if ! command -v npx >/dev/null 2>&1 && [ -s "$NVM_DIR/nvm.sh" ]; then . "$NVM_DIR/nvm.sh"; fi
LOG="$(pwd)/railway_log.txt"
rw() { npx -y @railway/cli@latest "$@"; }
