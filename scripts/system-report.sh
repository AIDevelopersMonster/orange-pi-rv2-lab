#!/usr/bin/env bash
# ==============================================================================
# Orange Pi RV2 Laboratory - system-report.sh
# ==============================================================================
# Read-only hardware and operating-system inventory for Orange Pi RV2.
#
# The script detects interfaces and drivers without changing configuration,
# playing sound, recording audio, enabling GPIO, scanning I2C addresses,
# transmitting CAN frames, starting cameras, or writing to storage devices.
#
# Run from the repository root:
#
#     cd ~/orange-pi-rv2-lab
#     chmod +x scripts/system-report.sh
#     ./scripts/system-report.sh
#
# Save a report outside the repository:
#
#     ./scripts/system-report.sh | tee "$HOME/system-report-$(date +%F-%H%M%S).txt"
#
# Some optional details require packages such as:
# pciutils, usbutils, ethtool, iw, rfkill, bluez, alsa-utils,
# v4l-utils, media-ctl, i2c-tools, gpiod, nvme-cli and watchdog.
#
# NVMe SMART is read with current permissions first, then with non-interactive
# sudo. The script never asks for a password. Run it with sudo when a complete
# SMART section is required.
#
# Review network addresses, device serial numbers and other sensitive details
# before publishing the generated report.
#
# This file must use Unix LF line endings.
# ==============================================================================

set -Eeuo pipefail
export LC_ALL=C
shopt -s nullglob

section() {
    printf '\n%s\n' "--- $1 ---"
}

command_missing() {
    printf '%s: command not found\n' "$1"
}

run_if_available() {
    local command_name="$1"
    shift

    if command -v "$command_name" >/dev/null 2>&1; then
        "$@" || true
    else
        command_missing "$command_name"
    fi
}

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

read_text_file() {
    local path="$1"
    local fallback="${2:-unavailable}"

    if [[ -r "$path" ]]; then
        cat "$path" 2>/dev/null || printf '%s' "$fallback"
    else
        printf '%s' "$fallback"
    fi
}

printf '=== Orange Pi RV2 system report ===\n'
printf 'Generated: %s\n' "$(date --iso-8601=seconds)"
printf 'Host: %s\n' "$(hostname 2>/dev/null || printf 'unknown')"

section 'Board identity and device tree'
if [[ -r /proc/device-tree/model ]]; then
    printf 'Model: '
    tr -d '\0' < /proc/device-tree/model
    printf '\n'
else
    printf 'Model: unavailable\n'
fi

if [[ -r /proc/device-tree/compatible ]]; then
    printf 'Compatible strings:\n'
    tr '\0' '\n' < /proc/device-tree/compatible | sed 's/^/  /'
else
    printf 'Compatible strings: unavailable\n'
fi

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
run_if_available lsblk lsblk -o NAME,MODEL,SERIAL,SIZE,FSTYPE,MOUNTPOINTS,TRAN

section 'Filesystems'
run_if_available df df -hT

section 'PCIe devices and drivers'
if command -v lspci >/dev/null 2>&1; then
    lspci -nnk || true
else
    command_missing lspci
    pci_devices=(/sys/bus/pci/devices/*)
    if (( ${#pci_devices[@]} == 0 )); then
        printf 'No PCI devices found in sysfs.\n'
    else
        for device in "${pci_devices[@]}"; do
            printf '%s' "$(basename "$device")"
            if [[ -L "$device/driver" ]]; then
                printf ' driver=%s' "$(basename "$(readlink -f "$device/driver")")"
            fi
            printf '\n'
        done
    fi
fi

section 'USB devices and topology'
if command -v lsusb >/dev/null 2>&1; then
    lsusb || true
    printf '\nUSB topology:\n'
    lsusb -t || true
else
    command_missing lsusb
fi

section 'Network interfaces'
run_if_available ip ip -brief address

section 'Network drivers and link state'
network_found=0
for interface_path in /sys/class/net/*; do
    [[ -d "$interface_path" ]] || continue
    interface="$(basename "$interface_path")"
    [[ "$interface" == "lo" ]] && continue
    network_found=1

    printf '\n[%s]\n' "$interface"
    printf 'operstate: %s\n' "$(read_text_file "$interface_path/operstate")"
    printf 'carrier:   %s\n' "$(read_text_file "$interface_path/carrier")"
    printf 'speed:     %s Mb/s\n' "$(read_text_file "$interface_path/speed")"

    if command -v ethtool >/dev/null 2>&1; then
        ethtool -i "$interface" 2>/dev/null || true
        ethtool "$interface" 2>/dev/null |
            grep -E '^[[:space:]]*(Speed|Duplex|Auto-negotiation|Link detected):' || true
    fi
done

if (( network_found == 0 )); then
    printf 'No non-loopback network interfaces found.\n'
fi

section 'Wi-Fi and radio state'
run_if_available rfkill rfkill list
if command -v iw >/dev/null 2>&1; then
    iw dev || true
else
    command_missing iw
fi

section 'Bluetooth controller'
if command -v bluetoothctl >/dev/null 2>&1; then
    if command -v timeout >/dev/null 2>&1; then
        timeout 5 bluetoothctl show 2>/dev/null || true
    else
        bluetoothctl show 2>/dev/null || true
    fi
else
    command_missing bluetoothctl
fi

section 'Audio devices (ALSA)'
if [[ -r /proc/asound/cards ]]; then
    cat /proc/asound/cards
else
    printf '/proc/asound/cards is unavailable.\n'
fi

printf '\nPlayback hardware:\n'
run_if_available aplay aplay -l

printf '\nCapture hardware:\n'
run_if_available arecord arecord -l

printf '\nSound device nodes:\n'
sound_nodes=(/dev/snd/*)
if (( ${#sound_nodes[@]} == 0 )); then
    printf 'No /dev/snd device nodes found.\n'
else
    ls -l "${sound_nodes[@]}" 2>/dev/null || true
fi

section 'Display and DRM/KMS connectors'
drm_nodes=(/dev/dri/*)
if (( ${#drm_nodes[@]} == 0 )); then
    printf 'No /dev/dri device nodes found.\n'
else
    ls -l "${drm_nodes[@]}" 2>/dev/null || true
fi

connector_found=0
for status_file in /sys/class/drm/card*-*/status; do
    [[ -r "$status_file" ]] || continue
    connector_found=1
    connector_dir="$(dirname "$status_file")"
    connector_name="$(basename "$connector_dir")"
    connector_status="$(cat "$status_file" 2>/dev/null || printf 'unknown')"
    printf '\n%s: %s\n' "$connector_name" "$connector_status"

    if [[ -r "$connector_dir/modes" ]]; then
        sed 's/^/  mode: /' "$connector_dir/modes" || true
    fi

done

if (( connector_found == 0 )); then
    printf 'No DRM connector status files found.\n'
fi

section 'Video capture, camera and media-controller nodes'
video_nodes=(/dev/video* /dev/media* /dev/v4l-subdev*)
if (( ${#video_nodes[@]} == 0 )); then
    printf 'No V4L2 or media-controller device nodes found.\n'
else
    ls -l "${video_nodes[@]}" 2>/dev/null || true
fi

if command -v v4l2-ctl >/dev/null 2>&1; then
    printf '\nV4L2 devices:\n'
    v4l2-ctl --list-devices 2>/dev/null || true
else
    command_missing v4l2-ctl
fi

if command -v media-ctl >/dev/null 2>&1; then
    for media_node in /dev/media*; do
        [[ -e "$media_node" ]] || continue
        printf '\nMedia topology for %s:\n' "$media_node"
        media-ctl -d "$media_node" -p 2>/dev/null || true
    done
else
    command_missing media-ctl
fi

section 'Graphics, video and accelerator-related device nodes'
accelerator_nodes=(/dev/dri/* /dev/*npu* /dev/*NPU* /dev/*vpu* /dev/*VPU* /dev/*dsp* /dev/*DSP*)
if (( ${#accelerator_nodes[@]} == 0 )); then
    printf 'No matching accelerator device nodes found.\n'
else
    ls -l "${accelerator_nodes[@]}" 2>/dev/null || true
fi

section 'GPIO controllers'
gpio_nodes=(/dev/gpiochip*)
if (( ${#gpio_nodes[@]} == 0 )); then
    printf 'No GPIO character devices found.\n'
else
    ls -l "${gpio_nodes[@]}" 2>/dev/null || true
fi
run_if_available gpiodetect gpiodetect

section 'I2C buses (list only; no address scan)'
i2c_nodes=(/dev/i2c-*)
if (( ${#i2c_nodes[@]} == 0 )); then
    printf 'No I2C device nodes found.\n'
else
    ls -l "${i2c_nodes[@]}" 2>/dev/null || true
fi
run_if_available i2cdetect i2cdetect -l

section 'SPI device nodes'
spi_nodes=(/dev/spidev*)
if (( ${#spi_nodes[@]} == 0 )); then
    printf 'No spidev device nodes found. Interfaces may be disabled in Device Tree.\n'
else
    ls -l "${spi_nodes[@]}" 2>/dev/null || true
fi

section 'UART and serial device nodes'
serial_nodes=(/dev/ttyS* /dev/ttyUSB* /dev/ttyACM*)
if (( ${#serial_nodes[@]} == 0 )); then
    printf 'No matching UART or USB serial device nodes found.\n'
else
    ls -l "${serial_nodes[@]}" 2>/dev/null || true
fi

section 'CAN interfaces'
if command -v ip >/dev/null 2>&1; then
    ip -details link show type can 2>/dev/null || printf 'No CAN network interfaces found.\n'
else
    command_missing ip
fi

section 'PWM controllers'
pwm_chips=(/sys/class/pwm/pwmchip*)
if (( ${#pwm_chips[@]} == 0 )); then
    printf 'No PWM controllers exported through sysfs.\n'
else
    for chip in "${pwm_chips[@]}"; do
        printf '%s npwm=%s device=%s\n' \
            "$(basename "$chip")" \
            "$(read_text_file "$chip/npwm")" \
            "$(readlink -f "$chip/device" 2>/dev/null || printf 'unavailable')"
    done
fi

section 'RTC and system clock'
rtc_nodes=(/dev/rtc*)
if (( ${#rtc_nodes[@]} == 0 )); then
    printf 'No RTC device nodes found.\n'
else
    ls -l "${rtc_nodes[@]}" 2>/dev/null || true
fi

if [[ -r /proc/driver/rtc ]]; then
    cat /proc/driver/rtc
fi
run_if_available timedatectl timedatectl status

section 'Watchdog devices'
watchdog_nodes=(/dev/watchdog*)
if (( ${#watchdog_nodes[@]} == 0 )); then
    printf 'No watchdog device nodes found.\n'
else
    ls -l "${watchdog_nodes[@]}" 2>/dev/null || true
    if command -v wdctl >/dev/null 2>&1; then
        for watchdog_node in "${watchdog_nodes[@]}"; do
            [[ "$watchdog_node" =~ /dev/watchdog[0-9]+$ ]] || continue
            wdctl "$watchdog_node" 2>/dev/null || true
        done
    else
        command_missing wdctl
    fi
fi

section 'LED devices'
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

section 'Power-supply class devices'
power_devices=(/sys/class/power_supply/*)
if (( ${#power_devices[@]} == 0 )); then
    printf 'No power_supply class devices found.\n'
else
    for supply in "${power_devices[@]}"; do
        printf '\n[%s]\n' "$(basename "$supply")"
        for property in type status online voltage_now current_now capacity; do
            [[ -r "$supply/$property" ]] || continue
            printf '%-16s %s\n' "$property:" "$(cat "$supply/$property" 2>/dev/null || true)"
        done
    done
fi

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

section 'HWMON sensors, fan and PWM channels'
hwmon_devices=(/sys/class/hwmon/hwmon*)
if (( ${#hwmon_devices[@]} == 0 )); then
    printf 'No hwmon devices found.\n'
else
    for hwmon in "${hwmon_devices[@]}"; do
        hwmon_name="$(read_text_file "$hwmon/name" "$(basename "$hwmon")")"
        printf '\n[%s] %s\n' "$(basename "$hwmon")" "$hwmon_name"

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

section 'lm-sensors formatted output'
if command -v sensors >/dev/null 2>&1; then
    sensors || true
else
    command_missing sensors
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

        model="$(read_text_file "$model_file" 'unknown-model' | tr -d '\0' | sed 's/^[[:space:]]*//;s/[[:space:]]*$//')"
        serial="$(read_text_file "$serial_file" 'unknown-serial' | tr -d '\0' | sed 's/^[[:space:]]*//;s/[[:space:]]*$//')"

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

section 'Optional diagnostic tools availability'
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

printf '\nReport complete. This was a read-only inventory; no active interface tests were run.\n'
printf 'Review network addresses and serial numbers before publishing the report.\n'
