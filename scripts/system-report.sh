#!/usr/bin/env bash
# ==============================================================================
# Orange Pi RV2 Laboratory - system-report.sh
# ==============================================================================
# Диагностический скрипт инвентаризации оборудования и ОС Orange Pi RV2.
# Он не изменяет настройки интерфейсов, не воспроизводит и не записывает звук,
# не переключает GPIO, не сканирует I2C-адреса, не передаёт CAN-кадры,
# не запускает поток с камер и не создаёт тестовые файлы на накопителях.
#
# Важно: это проверка обнаружения устройств и драйверов, а не полный
# функциональный тест. Наличие узла означает, что интерфейс опубликован ядром,
# но не доказывает исправность разъёма или внешнего устройства. Отсутствие узла
# может означать отключённый Device Tree, незагруженный драйвер, занятый ресурс
# или отсутствие соответствующей диагностической утилиты.
#
# Запуск из корня репозитория:
#
#     cd ~/orange-pi-rv2-lab
#     chmod +x scripts/system-report.sh
#     ./scripts/system-report.sh
#
# Сохранение отчёта вне репозитория:
#
#     ./scripts/system-report.sh | tee "$HOME/system-report-$(date +%F-%H%M%S).txt"
#
# Для некоторых опциональных разделов требуются дополнительные утилиты.
# В Ubuntu/Debian они обычно входят в пакеты:
# pciutils, usbutils, ethtool, iw, rfkill, bluez, alsa-utils,
# v4l-utils, i2c-tools, gpiod и nvme-cli.
# Команда media-ctl поставляется пакетом v4l-utils, а wdctl — util-linux.
# В других дистрибутивах названия пакетов могут отличаться.
#
# NVMe SMART сначала читается с текущими правами, затем через sudo -n.
# Опция -n запрещает запрос пароля: команда либо выполняется по уже доступным
# полномочиям, либо сразу возвращает ошибку. Для полного SMART-раздела можно
# запустить весь скрипт через sudo.
#
# Перед публикацией отчёта проверьте имя хоста, IP- и MAC-адреса,
# Bluetooth/Wi-Fi идентификаторы, серийные номера и другие чувствительные данные.
# При использовании tee отчёт записывается в указанный пользователем файл.
#
# Этот файл должен использовать Unix-окончания строк (LF).
# ==============================================================================

# set -E (errtrace) — наследовать trap ERR в функциях, подоболочках и
# подстановках команд. Сейчас trap ERR не задан, но режим сохранён для
# возможного расширения скрипта.
# set -e — завершать скрипт при необработанной ошибке; у Bash есть исключения
# для условий if/while, логических цепочек, отдельных конвейеров и команд с ||.
# set -u — считать обращение к незаданной переменной ошибкой.
# set -o pipefail — считать конвейер ошибочным, если ошиблась любая его команда.
set -Eeuo pipefail

# Фиксируем локаль C для стабильного вывода (английские названия, точка в числах)
export LC_ALL=C

# Если glob-шаблон не совпал ни с одним файлом, результат — пустой список,
# а не сам шаблон как строка
shopt -s nullglob

# ------------------------------------------------------------------------------
# Вспомогательные функции
# ------------------------------------------------------------------------------

# Печатает заголовок раздела отчёта
section() {
    printf '\n%s\n' "--- $1 ---"
}

# Сообщает, что утилита не найдена в PATH
command_missing() {
    printf '%s: command not found\n' "$1"
}

# Выполняет команду, только если соответствующий бинарник доступен.
# Первый аргумент — имя команды для проверки, остальные — сама команда с аргументами.
run_if_available() {
    local command_name="$1"
    shift

    if command -v "$command_name" >/dev/null 2>&1; then
        "$@" || true
    else
        command_missing "$command_name"
    fi
}

# Выводит ls -ld для существующих файловых узлов (device nodes).
# Если ни один не найден — печатает предупреждение.
# Функция оставлена как универсальный помощник; текущие разделы используют
# специализированный вывод и напрямую её не вызывают.
list_existing_nodes() {
    local found=0
    local node

    for node in "$@"; do
        [[ -e "$node" ]] || continue
        found=1
        ls -ld "$node" 2>/dev/null || true
    done

    if (( found == 0 )); then
        printf 'No matching device nodes found.\n'
    fi
}

# Безопасно читает текстовый файл sysfs/procfs.
# Аргументы: путь к файлу и (опционально) строка-заглушка при отсутствии доступа.
read_text_file() {
    local path="$1"
    local fallback="${2:-unavailable}"

    if [[ -r "$path" ]]; then
        cat "$path" 2>/dev/null || printf '%s' "$fallback"
    else
        printf '%s' "$fallback"
    fi
}

# ------------------------------------------------------------------------------
# Заголовок отчёта
# ------------------------------------------------------------------------------

printf '=== Orange Pi RV2 system report ===\n'
printf 'Generated: %s\n' "$(date --iso-8601=seconds)"
printf 'Host: %s\n' "$(hostname 2>/dev/null || printf 'unknown')"

# ------------------------------------------------------------------------------
# Идентификация платы и дерево устройств (Device Tree)
# ------------------------------------------------------------------------------

section 'Board identity and device tree'

# /proc/device-tree/model — строка модели из Device Tree (завершается нулём)
if [[ -r /proc/device-tree/model ]]; then
    printf 'Model: '
    tr -d '\0' < /proc/device-tree/model  # Убираем NUL-терминатор
    printf '\n'
else
    printf 'Model: unavailable\n'
fi

# /proc/device-tree/compatible — список совместимых строк через NUL
if [[ -r /proc/device-tree/compatible ]]; then
    printf 'Compatible strings:\n'
    tr '\0' '\n' < /proc/device-tree/compatible | sed 's/^/  /'
else
    printf 'Compatible strings: unavailable\n'
fi

# ------------------------------------------------------------------------------
# Операционная система и ядро
# ------------------------------------------------------------------------------

section 'OS and kernel'

# uname -a — версия ядра, архитектура, имя хоста, дата сборки
uname -a || true

# /etc/os-release — стандартный файл идентификации дистрибутива (systemd)
if [[ -r /etc/os-release ]]; then
    cat /etc/os-release
fi

# ------------------------------------------------------------------------------
# Процессор
# ------------------------------------------------------------------------------

section 'CPU'
# lscpu — подробная информация об архитектуре, ядрах, флагах CPU
run_if_available lscpu lscpu

# ------------------------------------------------------------------------------
# Память
# ------------------------------------------------------------------------------

section 'Memory'
# free -h — использование RAM и swap в человекочитаемом виде
run_if_available free free -h

# ------------------------------------------------------------------------------
# Блочные устройства
# ------------------------------------------------------------------------------

section 'Block devices'
# lsblk — дерево дисков, их модели, серийники, файловые системы, точки монтирования
run_if_available lsblk lsblk -o NAME,MODEL,SERIAL,SIZE,FSTYPE,MOUNTPOINTS,TRAN

# ------------------------------------------------------------------------------
# Файловые системы
# ------------------------------------------------------------------------------

section 'Filesystems'
# df -hT — занятое/свободное место с указанием типа ФС
run_if_available df df -hT

# ------------------------------------------------------------------------------
# Устройства и драйверы PCI Express
# ------------------------------------------------------------------------------

section 'PCIe devices and drivers'

# Предпочитаем lspci из pciutils. Резервный путь через sysfs выводит только
# PCI-адрес устройства и имя привязанного драйвера, поэтому менее информативен.
if command -v lspci >/dev/null 2>&1; then
    # -nn — вывод ID вендора/устройства в числовом виде,
    # -k — показать загруженный драйвер для каждого устройства
    lspci -nnk || true
else
    command_missing lspci
    pci_devices=(/sys/bus/pci/devices/*)
    if (( ${#pci_devices[@]} == 0 )); then
        printf 'No PCI devices found in sysfs.\n'
    else
        for device in "${pci_devices[@]}"; do
            printf '%s' "$(basename "$device")"
            # Симлинк driver указывает на модуль ядра, обслуживающий устройство
            if [[ -L "$device/driver" ]]; then
                printf ' driver=%s' "$(basename "$(readlink -f "$device/driver")")"
            fi
            printf '\n'
        done
    fi
fi

# ------------------------------------------------------------------------------
# USB-устройства и топология шины
# ------------------------------------------------------------------------------

section 'USB devices and topology'

if command -v lsusb >/dev/null 2>&1; then
    # Простой список устройств
    lsusb || true
    printf '\nUSB topology:\n'
    # -t — дерево портов и скоростей (USB 2.0 / 3.0 и т.д.)
    lsusb -t || true
else
    command_missing lsusb
fi

# ------------------------------------------------------------------------------
# Сетевые интерфейсы
# ------------------------------------------------------------------------------

section 'Network interfaces'
# Краткий список интерфейсов с IP-адресами (без лишних деталей)
run_if_available ip ip -brief address

# ------------------------------------------------------------------------------
# Драйверы сетевых интерфейсов и состояние линка
# ------------------------------------------------------------------------------

section 'Network drivers and link state'

network_found=0
# Перебираем всё в /sys/class/net, кроме lo (loopback)
for interface_path in /sys/class/net/*; do
    [[ -d "$interface_path" ]] || continue
    interface="$(basename "$interface_path")"
    [[ "$interface" == "lo" ]] && continue
    network_found=1

    printf '\n[%s]\n' "$interface"
    # operstate — up/down/unknown/dormant и т.д.
    printf 'operstate: %s\n' "$(read_text_file "$interface_path/operstate")"
    # carrier — 1 если кабель/линк обнаружен, 0 если нет
    printf 'carrier:   %s\n' "$(read_text_file "$interface_path/carrier")"
    # speed — скорость линка в Мбит/с, если драйвер публикует это поле.
    # Для Wi-Fi, виртуальных и отключённых интерфейсов значение часто недоступно.
    printf 'speed:     %s Mb/s\n' "$(read_text_file "$interface_path/speed")"

    if command -v ethtool >/dev/null 2>&1; then
        # -i — информация о драйвере, версии прошивки и bus
        ethtool -i "$interface" 2>/dev/null || true
        # Основные параметры линка: скорость, дуплекс, авто-согласование, наличие линка
        ethtool "$interface" 2>/dev/null |
            grep -E '^[[:space:]]*(Speed|Duplex|Auto-negotiation|Link detected):' || true
    fi
done

if (( network_found == 0 )); then
    printf 'No non-loopback network interfaces found.\n'
fi

# ------------------------------------------------------------------------------
# Wi-Fi и состояние радио (rfkill)
# ------------------------------------------------------------------------------

section 'Wi-Fi and radio state'

# rfkill list — показывает, какие радиоустройства (Wi-Fi, Bluetooth) заблокированы
run_if_available rfkill rfkill list

if command -v iw >/dev/null 2>&1; then
    # iw dev — список беспроводных интерфейсов, их phy и режимы
    iw dev || true
else
    command_missing iw
fi

# ------------------------------------------------------------------------------
# Bluetooth-контроллер
# ------------------------------------------------------------------------------

section 'Bluetooth controller'

if command -v bluetoothctl >/dev/null 2>&1; then
    # Таймаут 5 секунд, чтобы не зависнуть, если bluetoothd не отвечает
    if command -v timeout >/dev/null 2>&1; then
        timeout 5 bluetoothctl show 2>/dev/null || true
    else
        bluetoothctl show 2>/dev/null || true
    fi
else
    command_missing bluetoothctl
fi

# ------------------------------------------------------------------------------
# Аудиоустройства (ALSA)
# ------------------------------------------------------------------------------

section 'Audio devices (ALSA)'

# /proc/asound/cards — список звуковых карт, распознанных ALSA
if [[ -r /proc/asound/cards ]]; then
    cat /proc/asound/cards
else
    printf '/proc/asound/cards is unavailable.\n'
fi

printf '\nPlayback hardware:\n'
# aplay -l — список PCM-устройств вывода (playback)
run_if_available aplay aplay -l

printf '\nCapture hardware:\n'
# arecord -l — список PCM-устройств захвата (capture/микрофон)
run_if_available arecord arecord -l

printf '\nSound device nodes:\n'
# Узлы /dev/snd/* — controlC*, pcmC*, timer и т.д.
sound_nodes=(/dev/snd/*)
if (( ${#sound_nodes[@]} == 0 )); then
    printf 'No /dev/snd device nodes found.\n'
else
    ls -l "${sound_nodes[@]}" 2>/dev/null || true
fi

# ------------------------------------------------------------------------------
# Дисплей и DRM/KMS-коннекторы
# ------------------------------------------------------------------------------

section 'Display and DRM/KMS connectors'

# Узлы Direct Rendering Manager: card0, card1, renderD128 и т.д.
drm_nodes=(/dev/dri/*)
if (( ${#drm_nodes[@]} == 0 )); then
    printf 'No /dev/dri device nodes found.\n'
else
    ls -l "${drm_nodes[@]}" 2>/dev/null || true
fi

# Статус видеовыходов (HDMI, DSI, DP и т.д.) из sysfs DRM
connector_found=0
for status_file in /sys/class/drm/card*-*/status; do
    [[ -r "$status_file" ]] || continue
    connector_found=1
    connector_dir="$(dirname "$status_file")"
    connector_name="$(basename "$connector_dir")"
    connector_status="$(cat "$status_file" 2>/dev/null || printf 'unknown')"
    printf '\n%s: %s\n' "$connector_name" "$connector_status"

    # Имена доступных DRM-режимов, обычно разрешения вида 1920x1080.
    # Файл modes не обязан отдельно показывать частоту обновления.
    if [[ -r "$connector_dir/modes" ]]; then
        sed 's/^/  mode: /' "$connector_dir/modes" || true
    fi

done

if (( connector_found == 0 )); then
    printf 'No DRM connector status files found.\n'
fi

# ------------------------------------------------------------------------------
# Видеозахват, камеры и media-controller
# ------------------------------------------------------------------------------

section 'Video capture, camera and media-controller nodes'

# V4L2 (Video4Linux2) — видеоустройства, media-контроллеры, subdev-узлы
video_nodes=(/dev/video* /dev/media* /dev/v4l-subdev*)
if (( ${#video_nodes[@]} == 0 )); then
    printf 'No V4L2 or media-controller device nodes found.\n'
else
    ls -l "${video_nodes[@]}" 2>/dev/null || true
fi

if command -v v4l2-ctl >/dev/null 2>&1; then
    printf '\nV4L2 devices:\n'
    # --list-devices — сопоставляет /dev/video* с драйверами и bus info
    v4l2-ctl --list-devices 2>/dev/null || true
else
    command_missing v4l2-ctl
fi

if command -v media-ctl >/dev/null 2>&1; then
    # Топология media-графа для каждого /dev/media* (связи sensor→ISP→video)
    for media_node in /dev/media*; do
        [[ -e "$media_node" ]] || continue
        printf '\nMedia topology for %s:\n' "$media_node"
        media-ctl -d "$media_node" -p 2>/dev/null || true
    done
else
    command_missing media-ctl
fi

# ------------------------------------------------------------------------------
# Графика, видео и ускорители (NPU/VPU/DSP)
# ------------------------------------------------------------------------------

section 'Graphics, video and accelerator-related device nodes'

# Эвристически ищем распространённые имена узлов графики, NPU, VPU и DSP.
# Отсутствие совпадений не доказывает отсутствие ускорителя: фирменный драйвер
# может использовать другое имя, sysfs/debugfs или библиотечный API без /dev-узла.
accelerator_nodes=(/dev/dri/* /dev/*npu* /dev/*NPU* /dev/*vpu* /dev/*VPU* /dev/*dsp* /dev/*DSP*)
if (( ${#accelerator_nodes[@]} == 0 )); then
    printf 'No matching accelerator device nodes found.\n'
else
    ls -l "${accelerator_nodes[@]}" 2>/dev/null || true
fi

# ------------------------------------------------------------------------------
# GPIO-контроллеры
# ------------------------------------------------------------------------------

section 'GPIO controllers'

# Современный пользовательский интерфейс GPIO — /dev/gpiochip*.
# Наличие gpiochip не означает, что все линии выведены на гребёнку: часть может
# быть занята pinmux, системными функциями или другими драйверами.
gpio_nodes=(/dev/gpiochip*)
if (( ${#gpio_nodes[@]} == 0 )); then
    printf 'No GPIO character devices found.\n'
else
    ls -l "${gpio_nodes[@]}" 2>/dev/null || true
fi
# gpiodetect из libgpiod — список чипов, количество линий, метки
run_if_available gpiodetect gpiodetect

# ------------------------------------------------------------------------------
# Шины I2C (только список, без сканирования адресов)
# ------------------------------------------------------------------------------

section 'I2C buses (list only; no address scan)'

# Узлы шин I2C: /dev/i2c-0, i2c-1 и т.д.
i2c_nodes=(/dev/i2c-*)
if (( ${#i2c_nodes[@]} == 0 )); then
    printf 'No I2C device nodes found.\n'
else
    ls -l "${i2c_nodes[@]}" 2>/dev/null || true
fi
# i2cdetect -l — таблица шин с названиями адаптеров
run_if_available i2cdetect i2cdetect -l

# ------------------------------------------------------------------------------
# Узлы SPI
# ------------------------------------------------------------------------------

section 'SPI device nodes'

# spidev — универсальный пользовательский интерфейс к SPI.
# Отсутствие /dev/spidev* может означать не только отключённую шину, но и то,
# что SPI-устройство уже привязано к специализированному драйверу ядра.
spi_nodes=(/dev/spidev*)
if (( ${#spi_nodes[@]} == 0 )); then
    printf 'No spidev device nodes found. Interfaces may be disabled in Device Tree.\n'
else
    ls -l "${spi_nodes[@]}" 2>/dev/null || true
fi

# ------------------------------------------------------------------------------
# UART и последовательные порты
# ------------------------------------------------------------------------------

section 'UART and serial device nodes'

# Проверяются наиболее распространённые имена: ttyS* для UART SoC,
# ttyUSB* для USB-UART и ttyACM* для USB CDC ACM. Некоторые драйверы используют
# другие шаблоны, например ttyAMA*, поэтому пустой список не является
# абсолютным доказательством отсутствия последовательных портов.
serial_nodes=(/dev/ttyS* /dev/ttyUSB* /dev/ttyACM*)
if (( ${#serial_nodes[@]} == 0 )); then
    printf 'No matching UART or USB serial device nodes found.\n'
else
    ls -l "${serial_nodes[@]}" 2>/dev/null || true
fi

# ------------------------------------------------------------------------------
# CAN-интерфейсы
# ------------------------------------------------------------------------------

section 'CAN interfaces'

if command -v ip >/dev/null 2>&1; then
    # Выводим сетевые интерфейсы типа CAN (Controller Area Network).
    # У некоторых версий ip отсутствие CAN даёт пустой вывод с кодом 0.
    ip -details link show type can 2>/dev/null || printf 'No CAN network interfaces found.\n'
else
    command_missing ip
fi

# ------------------------------------------------------------------------------
# PWM-контроллеры
# ------------------------------------------------------------------------------

section 'PWM controllers'

# /sys/class/pwm/pwmchip* — экспортированные ядром PWM-контроллеры.
# Пустой каталог может означать отключённый Device Tree, отсутствие драйвера
# либо использование PWM другим подсистемным драйвером без пользовательского
# экспорта через sysfs.
pwm_chips=(/sys/class/pwm/pwmchip*)
if (( ${#pwm_chips[@]} == 0 )); then
    printf 'No PWM controllers exported through sysfs.\n'
else
    for chip in "${pwm_chips[@]}"; do
        # npwm — количество каналов, device — ссылка на родительское устройство
        printf '%s npwm=%s device=%s\n' \
            "$(basename "$chip")" \
            "$(read_text_file "$chip/npwm")" \
            "$(readlink -f "$chip/device" 2>/dev/null || printf 'unavailable')"
    done
fi

# ------------------------------------------------------------------------------
# RTC и системные часы
# ------------------------------------------------------------------------------

section 'RTC and system clock'

# Аппаратные часы реального времени
rtc_nodes=(/dev/rtc*)
if (( ${#rtc_nodes[@]} == 0 )); then
    printf 'No RTC device nodes found.\n'
else
    ls -l "${rtc_nodes[@]}" 2>/dev/null || true
fi

# /proc/driver/rtc — информация от драйвера RTC ядра
if [[ -r /proc/driver/rtc ]]; then
    cat /proc/driver/rtc
fi
# timedatectl — статус NTP, timezone, текущее время
run_if_available timedatectl timedatectl status

# ------------------------------------------------------------------------------
# Watchdog (сторожевой таймер)
# ------------------------------------------------------------------------------

section 'Watchdog devices'

# /dev/watchdog* — устройства сторожевого таймера
watchdog_nodes=(/dev/watchdog*)
if (( ${#watchdog_nodes[@]} == 0 )); then
    printf 'No watchdog device nodes found.\n'
else
    ls -l "${watchdog_nodes[@]}" 2>/dev/null || true
    if command -v wdctl >/dev/null 2>&1; then
        # wdctl запрашивает состояние и возможности watchdog и не задаёт
        # новый таймаут. Если устройство занято или недоступно, утилита может
        # получить сокращённые сведения через sysfs.
        for watchdog_node in "${watchdog_nodes[@]}"; do
            # Пропускаем /dev/watchdog (без цифры), если есть именованные /dev/watchdogN
            [[ "$watchdog_node" =~ /dev/watchdog[0-9]+$ ]] || continue
            wdctl "$watchdog_node" 2>/dev/null || true
        done
    else
        command_missing wdctl
    fi
fi

# ------------------------------------------------------------------------------
# LED-устройства
# ------------------------------------------------------------------------------

section 'LED devices'

# /sys/class/leds/* — управляемые светодиоды (триггеры, яркость)
led_devices=(/sys/class/leds/*)
if (( ${#led_devices[@]} == 0 )); then
    printf 'No LED class devices found.\n'
else
    for led in "${led_devices[@]}"; do
        printf '%-32s brightness=%s max=%s\n' \
            "$(basename "$led")" \
            "$(read_text_file "$led/brightness")" \
            "$(read_text_file "$led/max_brightness")"
    done
fi

# ------------------------------------------------------------------------------
# Источники питания (power_supply)
# ------------------------------------------------------------------------------

section 'Power-supply class devices'

# Батареи, зарядные устройства, USB-PD, AC-адаптеры
power_devices=(/sys/class/power_supply/*)
if (( ${#power_devices[@]} == 0 )); then
    printf 'No power_supply class devices found.\n'
else
    for supply in "${power_devices[@]}"; do
        printf '\n[%s]\n' "$(basename "$supply")"
        # Основные свойства: тип, статус, напряжение, ток и ёмкость.
        # Значения выводятся без пересчёта в исходных единицах power_supply:
        # voltage_now обычно в микровольтах, current_now в микроамперах,
        # capacity — в процентах, если драйвер поддерживает эти поля.
        for property in type status online voltage_now current_now capacity; do
            [[ -r "$supply/$property" ]] || continue
            printf '%-16s %s\n' "$property:" "$(cat "$supply/$property" 2>/dev/null || true)"
        done
    done
fi

# ------------------------------------------------------------------------------
# Термальные зоны SoC
# ------------------------------------------------------------------------------

section 'SoC thermal zones'

thermal_found=0
# Каждая thermal_zone* — датчик/зона: type (имя) и temp (миллиградусы Цельсия)
for zone in /sys/class/thermal/thermal_zone*; do
    [[ -d "$zone" && -r "$zone/type" && -r "$zone/temp" ]] || continue

    thermal_found=1
    zone_type="$(cat "$zone/type" 2>/dev/null || printf 'unknown')"
    zone_temp="$(cat "$zone/temp" 2>/dev/null || true)"

    # temp в тысячных градуса — делим на 1000 для вывода в °C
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

# ------------------------------------------------------------------------------
# HWMON-датчики, вентиляторы и PWM-каналы
# ------------------------------------------------------------------------------

section 'HWMON sensors, fan and PWM channels'

# /sys/class/hwmon/hwmon* — аппаратный мониторинг (lm-sensors framework)
hwmon_devices=(/sys/class/hwmon/hwmon*)
if (( ${#hwmon_devices[@]} == 0 )); then
    printf 'No hwmon devices found.\n'
else
    for hwmon in "${hwmon_devices[@]}"; do
        hwmon_name="$(read_text_file "$hwmon/name" "$(basename "$hwmon")")"
        printf '\n[%s] %s\n' "$(basename "$hwmon")" "$hwmon_name"

        # Ищем температуры, обороты вентиляторов и PWM-каналы.
        # Значения печатаются в сыром формате hwmon: temp*_input обычно
        # в миллиградусах Цельсия, fan*_input — обороты в минуту,
        # шкала pwm* зависит от драйвера и часто лежит в диапазоне 0..255.
        sensor_files=("$hwmon"/temp*_input "$hwmon"/fan*_input "$hwmon"/pwm*)
        sensor_found=0
        for sensor_file in "${sensor_files[@]}"; do
            [[ -f "$sensor_file" && -r "$sensor_file" ]] || continue
            sensor_found=1
            printf '%-24s %s\n' "$(basename "$sensor_file"):" \
                "$(cat "$sensor_file" 2>/dev/null || true)"
        done

        if (( sensor_found == 0 )); then
            printf 'No readable temperature, fan or PWM channels.\n'
        fi
    done
fi

# ------------------------------------------------------------------------------
# Вывод в формате lm-sensors
# ------------------------------------------------------------------------------

section 'lm-sensors formatted output'

# sensors — удобочитаемый вывод всех hwmon-данных (если установлен пакет lm-sensors)
run_if_available sensors sensors

# ------------------------------------------------------------------------------
# Температуры NVMe SMART
# ------------------------------------------------------------------------------

section 'NVMe SMART temperatures'

if ! command -v nvme >/dev/null 2>&1; then
    printf 'nvme: command not found; install package nvme-cli.\n'
else
    nvme_found=0

    # Перебираем NVMe-контроллеры /dev/nvme0, /dev/nvme1...
    for controller in /dev/nvme[0-9]*; do
        # Пропускаем имена вида nvme0n1 (это namespace, не контроллер)
        [[ "$controller" =~ ^/dev/nvme[0-9]+$ ]] || continue
        [[ -e "$controller" ]] || continue

        nvme_found=1
        controller_name="$(basename "$controller")"
        model_file="/sys/class/nvme/$controller_name/model"
        serial_file="/sys/class/nvme/$controller_name/serial"

        # Читаем модель и серийник из sysfs, обрезаем пробелы и NUL
        model="$(read_text_file "$model_file" 'unknown-model' | tr -d '\0' | sed 's/^[[:space:]]*//;s/[[:space:]]*$//')"
        serial="$(read_text_file "$serial_file" 'unknown-serial' | tr -d '\0' | sed 's/^[[:space:]]*//;s/[[:space:]]*$//')"

        printf '%s | %s | SN %s\n' "$controller" "$model" "$serial"

        # Пробуем SMART сначала без sudo, затем с non-interactive sudo (-n)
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

        # Фильтруем температурные и критические поля SMART.
        # Поле temperature обычно является Composite Temperature; отдельные
        # накопители дополнительно публикуют Temperature Sensor 1, Sensor 2
        # и другие каналы.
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

# ------------------------------------------------------------------------------
# Аптайм и загрузка
# ------------------------------------------------------------------------------

section 'Uptime and load'
run_if_available uptime uptime

# ------------------------------------------------------------------------------
# Доступность опциональных диагностических утилит
# ------------------------------------------------------------------------------

section 'Optional diagnostic tools availability'

# Проверяем наличие основных опциональных инструментов и выводим путь
# к бинарнику либо состояние missing. Базовые команды coreutils, procps,
# iproute2, util-linux и systemd отдельно здесь не перечисляются.
for tool in \
    lspci lsusb ethtool iw rfkill bluetoothctl \
    aplay arecord v4l2-ctl media-ctl \
    gpiodetect i2cdetect nvme sensors wdctl; do
    if command -v "$tool" >/dev/null 2>&1; then
        printf '%-16s available: %s\n' "$tool" "$(command -v "$tool")"
    else
        printf '%-16s missing\n' "$tool"
    fi
done

# ------------------------------------------------------------------------------
# Завершение отчёта
# ------------------------------------------------------------------------------

printf '\nReport complete. This was a read-only inventory; no active interface tests were run.\n'
printf 'Review network addresses and serial numbers before publishing the report.\n'
