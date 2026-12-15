#!/bin/zsh
# Makes a code that gives a plan with cloud speech, and prints it.
#   script/new-code.sh <hours a month> [devices=1] [days=forever] [note]
# A code counts per device: a person's Mac and iPhone are two.
set -euo pipefail
cd "${0:A:h}/.."
export WRANGLER_HIDE_BANNER=true
hours=${1:?usage: new-code.sh <hours a month> [devices] [days] [note]}
devices=${2:-1}
days=${3:-null}
note=${4:-}
[[ $hours == <-> && $devices == <-> && ( $days == null || $days == <-> ) ]] || { print -u2 "hours, devices and days are whole numbers"; exit 1 }
# 16 letters and digits, without the ones that read alike (0 O 1 I L).
code=$(head -c 512 /dev/urandom | LC_ALL=C tr -dc 'ABCDEFGHJKMNPQRSTUVWXYZ23456789' | cut -c 1-16)
(( $#code == 16 ))
npx wrangler d1 execute instant --remote --command \
  "insert into code (code, monthly_seconds, days, max_uses, note, created_at) values ('$code', $((hours * 3600)), $days, $devices, '${note//\'/''}', unixepoch())" > /dev/null
print "${code[1,4]}-${code[5,8]}-${code[9,12]}-${code[13,16]}"
