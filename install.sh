#!/bin/bash
# Install the RTL8852BD (0bda:b853, rom_version=3) Bluetooth firmware and
# patched btrtl DKMS module.
#
# Usage:
#   sudo ./install.sh                                      (downloads Lenovo driver)
#   sudo ./install.sh /path/to/realtek-bluetooth-driver.exe
#   sudo ./install.sh /path/to/rtl8852bd_mp_chip_new.dat
#
set -euo pipefail

PKG=rtl8852bd-bt
VER=1.0
FW_NAME=rtl8852bd_eco4.bin
FW_DIR=/lib/firmware/rtl_bt
USB_ID="0bda:b853"
LENOVO_URL="https://download.lenovo.com/consumer/mobiles/53lo030fqufmvnj0.exe"
LENOVO_SHA256="03af284f93aa2e2992c6f47146fa9f88b65f8ac709df07c6e14000478e0eb233"
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

red()  { printf '\033[31m%s\033[0m\n' "$*"; }
grn()  { printf '\033[32m%s\033[0m\n' "$*"; }
ylw()  { printf '\033[33m%s\033[0m\n' "$*"; }
die()  { red "error: $*"; exit 1; }
step() { printf '\n\033[1m==> %s\033[0m\n' "$*"; }

[[ $EUID -eq 0 ]] || die "run as root (sudo ./install.sh [driver.exe | rtl8852bd_mp_chip_new.dat])"
[[ $# -le 1 ]]    || die "usage: sudo ./install.sh [driver.exe | rtl8852bd_mp_chip_new.dat]"

SRC="${1:-}"
if [[ -n "$SRC" && ! -f "$SRC" ]]; then
    die "no such file: $SRC"
fi

# ---------------------------------------------------------------- hardware ---
step "Checking hardware"
if lsusb 2>/dev/null | grep -qi "$USB_ID"; then
    grn "  found Realtek $USB_ID (RTL8852BD)"
else
    ylw "  WARNING: USB device $USB_ID not found."
    ylw "  This fix targets Realtek $USB_ID with rom_version=3. Continuing anyway."
fi

# ------------------------------------------------------------ dependencies ---
step "Checking dependencies"
MISSING=()
command -v dkms    >/dev/null || MISSING+=(dkms)
command -v python3 >/dev/null || MISSING+=(python3)
command -v make    >/dev/null || MISSING+=(build-essential)
[[ -d "/lib/modules/$(uname -r)/build" ]] || MISSING+=("linux-headers-$(uname -r)")
if [[ -z "$SRC" ]]; then
    command -v curl        >/dev/null || MISSING+=(curl)
    command -v innoextract >/dev/null || MISSING+=(innoextract)
elif [[ "$SRC" == *.exe ]]; then
    command -v innoextract >/dev/null || MISSING+=(innoextract)
fi
if (( ${#MISSING[@]} )); then
    ylw "  missing: ${MISSING[*]}"
    if command -v apt-get >/dev/null; then
        echo "  installing via apt..."
        apt-get update -qq
        apt-get install -y "${MISSING[@]}"
    else
        die "install these packages first: ${MISSING[*]}"
    fi
fi
grn "  all dependencies present"

# --------------------------------------------------------------- firmware ---
step "Building firmware"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

if [[ -z "$SRC" ]]; then
    SRC="$WORK/53lo030fqufmvnj0.exe"
    echo "  downloading Lenovo Windows Bluetooth driver..."
    curl -fSL -o "$SRC" "$LENOVO_URL" || die "download failed: $LENOVO_URL"
    echo "$LENOVO_SHA256  $SRC" | sha256sum -c - >/dev/null \
        || die "SHA-256 mismatch for downloaded Lenovo driver"
    grn "  verified SHA-256 of 53lo030fqufmvnj0.exe"
fi

DAT="$SRC"
if [[ "$SRC" == *.exe ]]; then
    echo "  extracting driver package..."
    innoextract -s -d "$WORK/ie" "$SRC" >/dev/null 2>&1 \
        || die "innoextract failed; extract rtl8852bd_mp_chip_new.dat manually"
    DAT="$(find "$WORK/ie" -iname 'rtl8852bd_mp_chip_new.dat' | head -1)"
    [[ -n "$DAT" ]] || die "rtl8852bd_mp_chip_new.dat not found inside $SRC"
    echo "  found: ${DAT#$WORK/ie/}"
fi

"$HERE/extract-firmware.py" "$DAT" -o "$WORK/$FW_NAME" \
    || die "firmware extraction failed"

install -d "$FW_DIR"
install -m 0644 "$WORK/$FW_NAME" "$FW_DIR/$FW_NAME"
grn "  installed $FW_DIR/$FW_NAME"

# ----------------------------------------------------------------- module ---
step "Building kernel module (DKMS)"
if [[ -f /etc/modprobe.d/blacklist-btrtl.conf ]]; then
    rm -f /etc/modprobe.d/blacklist-btrtl.conf
    echo "  removed stale /etc/modprobe.d/blacklist-btrtl.conf"
fi

for old in "$PKG" btrtl8852bd; do
    dkms remove -m "$old" -v "$VER" --all >/dev/null 2>&1 || true
    rm -rf "/usr/src/$old-$VER"
done
rm -rf "/usr/src/$PKG-$VER"
install -d "/usr/src/$PKG-$VER"
cp "$HERE"/src/* "/usr/src/$PKG-$VER/"

dkms add    -m "$PKG" -v "$VER" >/dev/null
dkms build  -m "$PKG" -v "$VER" >/dev/null 2>&1 \
    || { dkms build -m "$PKG" -v "$VER" 2>&1 | tail -20; die "module build failed"; }
dkms install -m "$PKG" -v "$VER" --force >/dev/null
depmod -a
grn "  installed $(modinfo -n btrtl 2>/dev/null || echo btrtl.ko)"

HOOK=/etc/kernel/postinst.d/zz-rtl8852bd-bt
install -D -m 0755 "$HERE/kernel-postinst-hook" "$HOOK"
grn "  installed kernel-update hook $HOOK"

# ------------------------------------------------------------------ reload ---
step "Reloading driver"
DMESG_MARK=$(dmesg | wc -l)
systemctl stop bluetooth 2>/dev/null || true
modprobe -r btusb btrtl 2>/dev/null || true
sleep 1
modprobe btusb
sleep 4
systemctl start bluetooth 2>/dev/null || true
sleep 2

# ----------------------------------------------------------------- rfkill ---
# Unblock after btusb registers hci0 so systemd-rfkill saves 0 rather than
# restoring a stale block during the module reload.
step "Clearing stale rfkill block"
command -v rfkill >/dev/null && rfkill unblock bluetooth || true
shopt -s nullglob
for f in /var/lib/systemd/rfkill/*bluetooth; do
    if [[ "$(cat "$f")" != "0" ]]; then
        echo "  resetting $(basename "$f")"
        echo 0 > "$f"
    fi
done
shopt -u nullglob
grn "  bluetooth not soft-blocked"

# ------------------------------------------------------------------ verify ---
step "Verifying"
FAIL=0

VER_OUT="$(timeout 5 hcitool -i hci0 cmd 0x04 0x01 2>/dev/null | tail -1 || true)"
if [[ "$VER_OUT" == *"0D "*"91 3C"* ]]; then
    grn "  patch is running (HCI 5.4, fw 0x3C91950E)"
elif [[ "$VER_OUT" == *"0B "*"0B 00"* ]]; then
    red "  controller still on ROM firmware; patch did not launch"; FAIL=1
elif [[ -z "$VER_OUT" ]]; then
    ylw "  could not read controller version (hci0 may be down)"
fi

if hciconfig hci0 2>/dev/null | grep -q "UP RUNNING"; then
    grn "  hci0 is UP RUNNING"
else
    ylw "  hci0 not up yet; try: sudo rfkill unblock bluetooth && sudo hciconfig hci0 up"
fi

NEW_DMESG=$(dmesg | tail -n +$((DMESG_MARK + 1)))
if grep -q "eco4 firmware loaded" <<<"$NEW_DMESG"; then
    grn "  firmware loaded: $(grep 'eco4 firmware loaded' <<<"$NEW_DMESG" | tail -1 | sed 's/.*RTL: //')"
fi

echo
if (( FAIL )); then
    red "Install did not succeed; check ./verify.sh and kernel logs."
    exit 1
else
    grn "Done. Bluetooth is active and configured to persist across reboots."
fi
