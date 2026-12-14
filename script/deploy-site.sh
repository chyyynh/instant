#!/bin/zsh
# Deploys the website (site/public) to Cloudflare Workers. Needs `npx wrangler login` once.
set -euo pipefail
cd "${0:A:h}/../site"
# The English, Japanese and Korean pages, from the Chinese one (site/translate.py).
python3 translate.py
WRANGLER_HIDE_BANNER=true npx -y wrangler@latest deploy "$@"
