#!/usr/bin/env bash
set -euo pipefail

printf '=== Orange Pi RV2 system report ===\n'
printf 'Generated: %s\n\n' "$(date --iso-8601=seconds)"

printf '%s\n' '--- OS and kernel ---'
uname -a
if [[ -r /etc/os-release ]]; then
  cat /etc/os-release
fi

printf '\n%s\n' '--- CPU ---'
lscpu || true

printf '\n%s\n' '--- Memory ---'
free -h

printf '\n%s\n' '--- Block devices ---'
lsblk -o NAME,MODEL,SIZE,FSTYPE,MOUNTPOINTS

printf '\n%s\n' '--- Filesystems ---'
df -hT

printf '\n%s\n' '--- Network interfaces ---'
ip -brief address

printf '\n%s\n' '--- Temperature sensors ---'
if command -v sensors >/dev/null 2>&1; then
  sensors || true
else
  for zone in /sys/class/thermal/thermal_zone*; do
    [[ -r "$zone/type" && -r "$zone/temp" ]] || continue
    type=$(cat "$zone/type")
    temp=$(cat "$zone/temp")
    awk -v t="$type" -v v="$temp" 'BEGIN { printf "%s: %.1f C\n", t, v/1000 }'
  done
fi

printf '\n%s\n' '--- Uptime and load ---'
uptime

printf '\nReport complete. Review output before publishing; remove any sensitive network details.\n'
