#!/usr/bin/env bash
# ==============================================================================
# Orange Pi RV2 Laboratory - system-report.sh
# ==============================================================================
# Назначение
# ----------
# Скрипт собирает безопасный базовый отчёт о текущем состоянии Orange Pi RV2:
# версию ОС и ядра, процессор, оперативную память, накопители, файловые системы,
# сетевые интерфейсы, температуры, время работы и среднюю нагрузку.
#
# Где храним скрипты проекта
# --------------------------
# 1. scripts/
#    Повторно используемые служебные и диагностические shell-скрипты проекта.
#    Этот файл должен находиться по пути:
#
#        orange-pi-rv2-lab/scripts/system-report.sh
#
# 2. experiments/<дата>-<название>/
#    Одноразовые сценарии, команды и результаты конкретного эксперимента.
#
# 3. Каталоги 06-peripherals/, 07-kernel-drivers/, 08-machine-vision/
#    Исходный код, относящийся к конкретной аппаратной или программной ветви.
#
# Как запустить из командной строки
# ---------------------------------
# Перейдите в корень клонированного репозитория:
#
#     cd ~/orange-pi-rv2-lab
#
# При первом запуске разрешите выполнение файла:
#
#     chmod +x scripts/system-report.sh
#
# Запуск с выводом отчёта на экран:
#
#     ./scripts/system-report.sh
#
# Запуск без изменения прав доступа:
#
#     bash scripts/system-report.sh
#
# Сохранение отчёта в файл вне репозитория:
#
#     ./scripts/system-report.sh | tee "$HOME/system-report-$(date +%F-%H%M%S).txt"
#
# Важно
# -----
# Перед публикацией отчёта проверьте сетевые адреса, имена интерфейсов,
# имена устройств и другие сведения, которые могут быть чувствительными.
# Скрипт ничего не изменяет в системе и не требует запуска через sudo.
# ==============================================================================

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
