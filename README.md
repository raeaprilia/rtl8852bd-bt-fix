# rtl8852bd-bt-fix

If Bluetooth will not turn on or no controller appears on Linux with this Realtek chip, this repository fixes it.

This repository installs the eco 4 Bluetooth firmware and a patched `btrtl` DKMS module for the Realtek RTL8852BD controller, USB ID `0bda:b853` with `rom_version=3`, on Linux.

## Why

The `0bda:b853` controller reports `lmp_subver=8852` and `rom_version=3`. Realtek `RTBTCore` v2 firmware matches `eco` to `rom_version + 1`, so this chip requires an `eco=4` patch.

Stock `linux-firmware` ships `/lib/firmware/rtl_bt/rtl8852bu_fw.bin` with only `eco=1` and `eco=2` patches. Stock `btrtl` finds no match and uploads no firmware, so `hci0` stays `DOWN` with MAC address `00:00:00:00:00:00` and BlueZ registers no controller.

Realtek ships the `eco=4` firmware inside its Windows driver as `rtl8852bd_mp_chip_new.dat` in a `BTNIC003` container. `extract-firmware.py` repacks it into `/lib/firmware/rtl_bt/rtl8852bd_eco4.bin`, and the patched `btrtl` module loads each record through HCI commands `0xfc62` and `0xfc20`.

## Usage

Confirm your hardware matches:

```bash
lsusb | grep -i 0bda:b853
journalctl -k -b | grep -i "RTL: rom_version"
```

Secure Boot must be disabled unless you sign the DKMS module with a MOK.

Download this repository and open its folder in your terminal:

```bash
git clone https://github.com/raeaprilia/rtl8852bd-bt-fix.git
cd rtl8852bd-bt-fix
```

Download Lenovo's Windows Bluetooth driver `53lo030fqufmvnj0.exe` with SHA-256 verification and install:

```bash
sudo ./install.sh
```

Or pass a local driver `.exe` or extracted `rtl8852bd_mp_chip_new.dat`:

```bash
sudo ./install.sh /path/to/53lo030fqufmvnj0.exe
sudo ./install.sh /path/to/rtl8852bd_mp_chip_new.dat
```

Verify the controller, DKMS module, firmware, and `rfkill` state:

```bash
./verify.sh
```

Remove the firmware, DKMS module, and kernel hook to restore stock `btrtl`:

```bash
sudo ./uninstall.sh
```
