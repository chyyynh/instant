#!/bin/zsh
# Deploys the website (site/public) to Cloudflare Workers. Needs `npx wrangler login` once.
set -euo pipefail
cd "${0:A:h}/../site"
WRANGLER_HIDE_BANNER=true npx -y wrangler@latest deploy "$@"
