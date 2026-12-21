#!/bin/bash
# Read-only verification for the RTL8852BD (0bda:b853) Bluetooth fix.
set -euo pipefail

echo "=== USB device ==="
lsusb | grep -i 0bda:b853 || echo "0bda:b853 not found"

echo "=== Active btrtl module ==="
modinfo -n btrtl || true

echo "=== DKMS status ==="
dkms status | grep -i rtl8852bd-bt || echo "rtl8852bd-bt not registered in DKMS"

echo "=== Firmware and kernel hook ==="
ls -la /lib/firmware/rtl_bt/rtl8852bd_eco4.bin /etc/kernel/postinst.d/zz-rtl8852bd-bt 2>&1 || true

echo "=== rfkill ==="
rfkill list bluetooth || true

echo "=== Saved systemd-rfkill state ==="
for f in /var/lib/systemd/rfkill/*bluetooth; do
    [[ -f "$f" ]] && echo "$f: $(cat "$f")"
done

echo "=== hciconfig hci0 ==="
hciconfig -a hci0 2>&1 || true

echo "=== bluetoothctl show ==="
bluetoothctl show 2>&1 | grep -E 'Controller|Powered|PowerState|Version' || true

echo "=== Recent kernel RTL logs ==="
journalctl -k -b --no-pager 2>&1 | grep -iE 'hci0.*RTL|eco4' | tail -n 15 || true
