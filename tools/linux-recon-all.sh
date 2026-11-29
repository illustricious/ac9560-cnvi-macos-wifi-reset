#!/bin/bash
# linux-recon-all.sh  --  SCRIPT VERSION 3  (one boot, everything)
# Run on Linux as root:   sudo bash linux-recon-all.sh 2>&1 | tee ~/recon-run.log
# Outputs (in your home dir):
#   cnvi-info.tar.gz     ACPI tables, PCI config (hex + decoded), power/PM state, driver params, dmesg
#   cnvi-private.tar.gz  host-command + register-write traces, station/link info (has SSID/MAC: keep PRIVATE)
# Everything is read-only except: iwlmvm is unloaded/reloaded once (Wi-Fi drops ~30 s).
set -u
echo "=== linux-recon-all.sh v3 ==="
[ "$(id -u)" = 0 ] || { echo "Run with sudo."; exit 1; }
USERN=${SUDO_USER:-root}
H=$(getent passwd "$USERN" | cut -d: -f6)
BDF=0000:00:14.3
W=$(mktemp -d /tmp/recon.XXXXXX)
I="$W/info"; P="$W/private"; mkdir -p "$I/acpi" "$P"
step() { echo; echo "--- $*"; }

########## 1. ACPI ##########
step "ACPI tables"
cp /sys/firmware/acpi/tables/DSDT "$I/acpi/DSDT.aml" 2>&1
n=1; for f in /sys/firmware/acpi/tables/SSDT*; do cp "$f" "$I/acpi/SSDT$n.aml" 2>/dev/null; n=$((n+1)); done
ls /sys/firmware/acpi/tables > "$I/acpi/table-list.txt"

########## 2. PCI ##########
step "PCI config"
lspci -nnvvv -s 00:14.3  > "$I/lspci-14.3.txt" 2>&1
lspci -xxxx  -s 00:14.3  > "$I/lspci-14.3-hex4096.txt" 2>&1     # full config space incl. extended caps
lspci -nnvvv -s 00:14.0  > "$I/lspci-14.0.txt" 2>&1
lspci -tv                > "$I/lspci-tree.txt" 2>&1
lspci -nn                > "$I/lspci-all.txt" 2>&1
for k in power/control power/runtime_status power/runtime_enabled power/wakeup d3cold_allowed \
         firmware_node/path firmware_node/power_state firmware_node/power/runtime_status \
         current_link_speed current_link_width enable irq msi_bus msi_irqs; do
  echo "$k = $(cat /sys/bus/pci/devices/$BDF/$k 2>&1 | tr '\n' ' ')"
done > "$I/sysfs-14.3.txt"
{ echo "cmdline: $(cat /proc/cmdline)"
  echo "aspm: $(cat /sys/module/pcie_aspm/parameters/policy 2>&1)"
  echo "mem_sleep: $(cat /sys/power/mem_sleep 2>&1)"
  echo "kernel: $(uname -r)"
  echo "dmi: $(cat /sys/class/dmi/id/product_name 2>&1) BIOS $(cat /sys/class/dmi/id/bios_version 2>&1)"
  echo "cpu: $(grep -m1 'model name' /proc/cpuinfo)"
  echo "governor/epp: $(cat /sys/devices/system/cpu/cpu0/cpufreq/scaling_driver 2>&1) / $(cat /sys/devices/system/cpu/cpu0/cpufreq/energy_performance_preference 2>&1)"
} > "$I/system.txt"
grep -E 'iwlwifi|0000:00:14.3' /proc/interrupts > "$I/interrupts.txt" 2>&1

########## 3. driver state (before restart) ##########
step "driver state"
dmesg | grep -i -E 'iwlwifi|cnvi|cnvr|0000:00:14\.3|ACPI.*(CNVW|PRW)' \
  | grep -v -i -E 'ssid|[0-9a-f]{2}(:[0-9a-f]{2}){5}' > "$I/dmesg-iwlwifi.txt"
modinfo iwlwifi 2>/dev/null | grep -E '^(filename|version|parm|firmware)' > "$I/modinfo-iwlwifi.txt"
for p in /sys/module/iwlwifi/parameters/* /sys/module/iwlmvm/parameters/*; do
  [ -f "$p" ] && echo "$(basename "$p") = $(cat "$p" 2>/dev/null)"; done > "$I/driver-params.txt"
ls -la /sys/kernel/debug/iwlwifi/ > "$I/debugfs-ls.txt" 2>&1
mount -t debugfs none /sys/kernel/debug 2>/dev/null
D=$(ls -d /sys/kernel/debug/iwlwifi/*14.3* 2>/dev/null | head -1)
if [ -n "$D" ]; then
  find "$D" -maxdepth 2 > "$I/debugfs-iwlwifi-tree.txt" 2>&1
  for f in iwlmvm/fw_ver iwlmvm/fw_rev iwlmvm/fw_info iwlmvm/pm_params iwlmvm/bt_cmd iwlmvm/bt_notif iwlmvm/dbg_pcie_pm iwlmvm/set_nic_temperature; do
    [ -r "$D/$f" ] && { echo "== $f"; head -c 4000 "$D/$f" 2>&1; echo; }
  done > "$I/debugfs-iwlwifi-values.txt"
fi
for f in pmc_core/ltr_show pmc_core/substate_residencies pmc_core/slp_s0_residency_usec; do
  echo "== $f"; head -60 /sys/kernel/debug/$f 2>&1; done > "$I/pmc.txt"
iw phy 2>&1 | grep -v -i -E '^\s*Addresses|MAC' > "$I/iw-phy.txt"
iw reg get > "$I/iw-reg.txt" 2>&1
# link/station (private: contains SSID/BSSID)
IF=$(ls /sys/bus/pci/devices/$BDF/net 2>/dev/null | head -1)
if [ -n "$IF" ]; then
  { iw dev "$IF" link; iw dev "$IF" station dump; ip -br addr show "$IF"; } > "$P/link-before.txt" 2>&1
fi

########## 4. tracing ##########
step "tracing setup"
T=/sys/kernel/tracing; [ -d $T/events ] || T=/sys/kernel/debug/tracing
[ -d $T/events ] || { mount -t tracefs nodev /sys/kernel/tracing 2>/dev/null; T=/sys/kernel/tracing; }
echo "tracefs = $T"
modprobe iwlwifi; sleep 2
ls $T/events 2>&1 | grep -i iwl > "$I/trace-groups.txt"
echo "trace groups:"; cat "$I/trace-groups.txt"
if [ ! -s "$I/trace-groups.txt" ]; then
  echo "!! No iwlwifi trace groups (lockdown / tracefs disabled?). Skipping traces."
else
  echo 0 > $T/tracing_on; echo > $T/trace; echo 131072 > $T/buffer_size_kb
  # group "iwlwifi": hcmd, rx (notifications), tx, ucode_error, ucode_event ...
  [ -e $T/events/iwlwifi/enable ] && echo 1 > $T/events/iwlwifi/enable
  # group "iwlwifi_io": every register read/write  (enabled only for the init window)
  [ -e $T/events/iwlwifi_io/enable ] && echo 1 > $T/events/iwlwifi_io/enable
  echo "enabled: iwlwifi=$(cat $T/events/iwlwifi/enable 2>&1) iwlwifi_io=$(cat $T/events/iwlwifi_io/enable 2>&1)"

  step "restart iwlmvm (Wi-Fi drops ~30 s) - init window (register writes + commands)"
  command -v nmcli >/dev/null && nmcli radio wifi off
  modprobe -r iwlmvm 2>&1
  echo > $T/trace
  echo 1 > $T/tracing_on
  modprobe iwlmvm; sleep 8
  echo 0 > $T/tracing_on
  cp $T/trace "$P/trace-init-with-io.txt"
  echo "init trace lines: $(wc -l < "$P/trace-init-with-io.txt")"
  # now drop the noisy io group, keep commands/notifications
  [ -e $T/events/iwlwifi_io/enable ] && echo 0 > $T/events/iwlwifi_io/enable
  echo > $T/trace; echo 1 > $T/tracing_on
  command -v nmcli >/dev/null && nmcli radio wifi on
  echo ">>> Connect to your usual AP now if it does not auto-connect. Capturing 60 s ..."
  sleep 60
  echo 0 > $T/tracing_on
  cp $T/trace "$P/trace-cmds-connect.txt"
  echo "connect trace lines: $(wc -l < "$P/trace-cmds-connect.txt")"
  [ -e $T/events/iwlwifi/enable ] && echo 0 > $T/events/iwlwifi/enable
fi

########## 5. after-restart state ##########
step "post state"
dmesg | grep -i -E 'iwlwifi' | grep -v -i -E 'ssid|[0-9a-f]{2}(:[0-9a-f]{2}){5}' > "$I/dmesg-iwlwifi-after.txt"
dmesg > "$P/dmesg-full.txt"
IF=$(ls /sys/bus/pci/devices/$BDF/net 2>/dev/null | head -1)
[ -n "$IF" ] && { iw dev "$IF" link; iw dev "$IF" station dump; } > "$P/link-after.txt" 2>&1
# 20 s of throughput sanity (no external host needed): ping the gateway
GW=$(ip route 2>/dev/null | awk '/default/ {print $3; exit}')
[ -n "$GW" ] && ping -c 20 -i 1 "$GW" > "$P/ping-gw.txt" 2>&1
command -v iasl >/dev/null && (cd "$I/acpi" && iasl -d DSDT.aml >/dev/null 2>&1)

########## 6. pack ##########
step "pack"
tar -C "$W" -czf "$H/cnvi-info.tar.gz" info
tar -C "$W" -czf "$H/cnvi-private.tar.gz" private
chown "$USERN" "$H"/cnvi-info.tar.gz "$H"/cnvi-private.tar.gz "$H"/recon-run.log 2>/dev/null
ls -la "$H"/cnvi-info.tar.gz "$H"/cnvi-private.tar.gz
echo "Done. Copy BOTH tarballs (and recon-run.log) to the Mac."
