#!/usr/bin/env bash
# ==============================================================================
# Orange Pi RV2 Laboratory - system-report.sh
# ==============================================================================
# Назначение
# ----------
# Скрипт собирает безопасный базовый отчёт о текущем состоянии Orange Pi RV2:
# версию ОС и ядра, процессор, оперативную память, накопители, файловые системы,
# сетевые интерфейсы, температуры SoC и NVMe, время работы и среднюю нагрузку.
#
# Путь в репозитории
# ------------------
#     orange-pi-rv2-lab/scripts/system-report.sh
#
# Запуск из корня репозитория
# ---------------------------
#     cd ~/orange-pi-rv2-lab
#     chmod +x scripts/system-report.sh
#     ./scripts/system-report.sh
#
# Альтернативный запуск
# ---------------------
#     bash scripts/system-report.sh
#
# Сохранение отчёта вне репозитория
# ---------------------------------
#     ./scripts/system-report.sh | tee "$HOME/system-report-$(date +%F-%H%M%S).txt"
#
# Важно
# -----
# Скрипт ничего не изменяет в системе. Для чтения NVMe SMART он пытается
# использовать текущие права, а затем sudo без интерактивного запроса пароля.
# Если доступ не разрешён, раздел NVMe выводит понятное предупреждение.
# Перед публикацией отчёта удалите чувствительные сетевые данные.
#
# Файл должен храниться с окончаниями строк LF, а не CRLF.
# ==============================================================================

set -Eeuo pipefail
export LC_ALL=C

section() {
    printf '\n%s\n' "--- $1 ---"
}

run_if_available() {
    local command_name="$1"
    shift

    if command -v "$command_name" >/dev/null 2>&1; then
        "$@" || true
    else
        printf '%s: command not found\n' "$command_name"
    fi
}

printf '=== Orange Pi RV2 system report ===\n'
printf 'Generated: %s\n' "$(date --iso-8601=seconds)"

section 'OS and kernel'
uname -a || true
if [[ -r /etc/os-release ]]; then
    cat /etc/os-release
fi

section 'CPU'
run_if_available lscpu lscpu

section 'Memory'
run_if_available free free -h

section 'Block devices'
run_if_available lsblk lsblk -o NAME,MODEL,SERIAL,SIZE,FSTYPE,MOUNTPOINTS

section 'Filesystems'
run_if_available df df -hT

section 'Network interfaces'
run_if_available ip ip -brief address

section 'SoC thermal zones'
thermal_found=0
for zone in /sys/class/thermal/thermal_zone*; do
    [[ -d "$zone" && -r "$zone/type" && -r "$zone/temp" ]] || continue

    thermal_found=1
    zone_type="$(cat "$zone/type" 2>/dev/null || printf 'unknown')"
    zone_temp="$(cat "$zone/temp" 2>/dev/null || true)"

    if [[ "$zone_temp" =~ ^-?[0-9]+$ ]]; then
        awk -v name="$zone_type" -v value="$zone_temp" \
            'BEGIN { printf "%-32s %.1f C\n", name, value / 1000 }'
    else
        printf '%-32s unavailable\n' "$zone_type"
    fi
done

if (( thermal_found == 0 )); then
    printf 'No readable thermal zones found.\n'
fi

section 'lm-sensors'
if command -v sensors >/dev/null 2>&1; then
    sensors || true
else
    printf 'sensors: command not found\n'
fi

section 'NVMe SMART temperatures'
if ! command -v nvme >/dev/null 2>&1; then
    printf 'nvme: command not found; install package nvme-cli.\n'
else
    nvme_found=0

    for controller in /dev/nvme[0-9]*; do
        [[ "$controller" =~ ^/dev/nvme[0-9]+$ ]] || continue
        [[ -e "$controller" ]] || continue

        nvme_found=1
        controller_name="$(basename "$controller")"
        model_file="/sys/class/nvme/$controller_name/model"
        serial_file="/sys/class/nvme/$controller_name/serial"

        model="unknown-model"
        serial="unknown-serial"

        if [[ -r "$model_file" ]]; then
            model="$(tr -d '\0' < "$model_file" | sed 's/^[[:space:]]*//;s/[[:space:]]*$//')"
        fi

        if [[ -r "$serial_file" ]]; then
            serial="$(tr -d '\0' < "$serial_file" | sed 's/^[[:space:]]*//;s/[[:space:]]*$//')"
        fi

        printf '%s | %s | SN %s\n' "$controller" "$model" "$serial"

        smart_output=''
        if smart_output="$(nvme smart-log "$controller" 2>/dev/null)"; then
            :
        elif command -v sudo >/dev/null 2>&1 && \
             smart_output="$(sudo -n nvme smart-log "$controller" 2>/dev/null)"; then
            :
        else
            printf '  SMART unavailable without elevated privileges.\n'
            continue
        fi

        printf '%s\n' "$smart_output" |
            awk -F: '
                {
                    key = tolower($1)
                    if (key ~ /temperature/ ||
                        key ~ /critical_warning/ ||
                        key ~ /warning temperature time/ ||
                        key ~ /critical composite temperature time/) {
                        sub(/^[[:space:]]+/, "", $2)
                        printf "  %-45s %s\n", $1 ":", $2
                    }
                }
            '
    done

    if (( nvme_found == 0 )); then
        printf 'No NVMe controllers found.\n'
    fi
fi

section 'Uptime and load'
run_if_available uptime uptime

printf '\nReport complete. Review output before publishing; remove sensitive network details.\n'
