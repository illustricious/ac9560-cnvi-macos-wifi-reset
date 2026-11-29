# Handover: itlwm + Intel AC 9560 (CNVi) on a ThinkPad X390 Hackintosh

Status as of 2026-11-29. Read this first, then `docs/INVESTIGATION-LOG.md` for the iteration-by-iteration history.

## 1. Summary

The internal Wi-Fi card (Intel Wireless-AC 9560, CNVi) is **stable on Windows and Linux** with the same access point and band, but on macOS with **itlwm** it stops responding 5-60 seconds after connecting (`device timeout` followed by `acquiring device failed`). It happens on every band and AP tried, with old and new firmware, with Bluetooth on or off, with HT/VHT/aggregation disabled, and with power save / LTR disabled. The CNVi initialisation sequence of itlwm was compared against Linux iwlwifi and matches.

An instrumented build of itlwm (this repo's `patches/itlwm-diagnostics.patch`) showed that **at the moment of failure the card's CSRs return to power-on defaults** (the device is reset behind the driver), PCIe stays in D0, and the firmware reports no assert. The root cause is **not yet found**.

**Important context added on 2026-11-29:** the laptop is a second-hand unit with a reported history of liquid exposure on the keyboard side (the keyboard was replaced). Moreover, the card is **not fully healthy even on Windows and Linux**: 5 GHz 802.11ac does not work there either (Windows stuck near 6 Mbps, Linux only ever uses 11n), while 11n works. A degraded RF/power path in the card or its slot is therefore now the leading hypothesis (see section 8); everything that can be compared in software against Linux has been compared and matches. Day-to-day, a USB Wi-Fi adapter was used instead.

## 2. Hardware and software

| Item | Value |
|---|---|
| Laptop | ThinkPad X390, i5-8365U (Whiskey Lake, 300-series PCH-LP), 16 GB RAM, UHD 620 |
| Wi-Fi | Intel Wireless-AC 9560 160MHz **CNVi**: PCI `8086:9DF0`, subsystem `8086:0030`, rev 0x312, `crf-id 0x2816`, `cnv-id 0x1000100`. MAC/baseband live in the PCH, the M.2 module is only the RF companion (CRF). |
| Bluetooth | Intel `8087:0AAA` on USB |
| macOS | 15.8.2 (24H232), SMBIOS MacBookPro15,2, OpenCore 1.0.8 |
| itlwm | upstream 2.3.0 (commit `53c51c2`, 2024-06-09) |
| Windows | Netwtw08 21.80.2.3 |
| Linux | kernel 7.0, iwlwifi, firmware `iwlwifi-9000-pu-b0-jf-b0-46.ucode` (46.7e3e4b69) |
| Build | Xcode 16.4 on macOS 15.8, MacKernelSDK from acidanthera |

## 3. Evidence per OS (open test AP, 2.4 GHz channel 6 unless noted)

- **Windows:** 802.11n 2.4 GHz works (300/216 Mbps). Forced 5 GHz 802.11ac mode is flaky (stuck near 6 Mbps); 5 GHz 802.11n works (~150 Mbps). The event log showed zero resets/errors over the observation period.
- **Linux:** about 15 minutes of download + video: one association, no disconnect, no firmware error (no "Microcode SW error", no "Timeout waiting for hardware", no queue stuck). It automatically uses 5 GHz 802.11n (150 Mbps); **802.11ac is never used/never works**.
- **macOS/itlwm:** see sections 4 and 8.

## 4. Failure pattern (itlwm, consistent across boots)

1. Firmware loads, scan, auth, assoc, RUN, DHCP BOUND; traffic works briefly; rate rises to HT MCS15 2SS.
2. 5-60 s later TX stops completing, `iwm_watchdog` fires `device timeout`, the error-log dump fails with **`acquiring device failed`** (`MAC_ACCESS_REQ` never gets `MAC_CLOCK_READY`), then `reading errlog failed`.
3. Without extra patches, firmware reload fails (`could not load firmware chunk`) and the card stays dead until reboot. With "power save off + skip LTR_CONFIG + shorter TX watchdog" recovery succeeds and the link cycles (about 16 s up / 5 s down).
4. It has also died during the very first scan with no traffic at all, so the trigger is not traffic or a protocol feature.

## 5. Tried and FAILED (do not repeat)

| Experiment | Result |
|---|---|
| AirportItlwm (Sequoia), ForbiddenItlwm + BTLEAdvFixup | fails (same core driver) |
| `-novht`, `-noht40`, forced 20 MHz on 5 GHz, refuse RX ADDBA, no-HT (11a/g only) | no effect |
| Bluetooth on vs off, all BT kexts disabled | no effect |
| Cold boot, Windows Fast Startup off | no effect |
| 2.4 GHz vs 5 GHz, 3+ BSSIDs | all die |
| Power save off (CAM) + skip LTR_CONFIG | still dies, but recovery now works (kept) |
| TX watchdog 15 s -> 4 s | band-aid, shortens downtime (kept) |
| Firmware 46.4e1ceb39 -> 46.7e3e4b69 (same as Linux) | still dies |
| Scan only 2.4 GHz channels | still dies |
| Scan only channel 6 / scan delayed 3 s after init | still dies (death happens even without a scan) |
| Skip `BT_CONFIG`, `PHY_DB`, `POWER_TABLE`, `TEMP_REPORTING`, `SF_CFG`, `BEACON_FILTERING` | still dies |
| Single-antenna PHY config (`itlwm-test` bit 0x08) | firmware **asserts** immediately (do not use) |

## 6. Verified identical to Linux iwlwifi

- 9DF0 maps to `iwl9560_mac_cfg` (integrated, xtal latency 650); `SOC_CONFIGURATION_CMD` is sent with latency 650 (0x28a).
- `clear_persistence_bit`, `grab_nic_access`, `apm_config`, BT coex init, non-shared antenna = B, MQ RX, RB chunk 64 for integrated devices.
- Firmware TLV structure identical (differences only in version, two unused capabilities, LMAC debug addresses). Firmware 46 asks for `SCAN_REQ_UMAC` version 8, which is what itlwm sends.
- DMA: 36-bit mask is correct for the 9000 family (gen1). RX buffers: 0 of 1341 unaligned/short/above 4 GB. Firmware paging: 59 pages in 8 blocks, consistent addresses.
- itlwm does **not** use MSI-X (`if (0)` in `iwm_attach`); it uses a single MSI with the ICT table.

## 7. Findings of the instrumented build (data in `logs/dbg-dumps/`)

1. **Healthy baseline** (right after the regular firmware starts): `INT_MASK=ba00008b`, `GP_CNTRL=0c040005`, `DRAM_INT_TBL=88xxxxxx` (ICT enabled), `HW_IF=b0089008`, `RESET=0`.
2. **After the failure:** `INT_MASK=0`, `GP_CNTRL=08040000/08`, `DRAM_INT_TBL=0`, `HW_IF=b2080000` (or `b0480000`), `RESET=00000011`, `swerr=0 hwerr=0`. CSRs are still readable (not `0xFFFFFFFF`), PMCSR says D0 (NoSoftReset set). The device was **reset to its default state**.
3. **Timing:** with the 100 ms sampler, one life: last healthy sample at t=9.73 s, last interrupt (RX burst) at 10.19 s, defaults at 10.73 s, i.e. 0.5-1 s after init finished and *before* any scan was sent. Another life: death in the 100 ms window 21.99-22.09 s, about 0.3 s after an RX interrupt burst. The failure is usually 0.3-1 s after a burst of `FH_RX` + `RX_PERIODIC` interrupts.
4. **A real firmware crash looks different:** with the single-antenna switch the firmware raised `SW_ERR`, `nic_lock` kept working and the full error table was readable (`ADVANCED_SYSASSERT`, `NMI_INTERRUPT_LMAC_FATAL`). The real failure is a different class: no assert, `nic_lock` fails, registers are at defaults.
5. After the reset, the driver's recovery sees `INT_MASK=0`, the TX queue stays full (`queued=225`), interrupts stop.

6. **Firmware goes silent first** (iteration 8): scan sent at about 8.8 s, about 160 RX interrupts during the scan, interrupts stop at about 10.8 s while all registers still look healthy, and the CSRs fall back to defaults only about 1.3 s later (12.1 s). So the register reset is the consequence; the first visible event is the firmware no longer answering.

## 7b. Software comparison against Linux (iterations 7-8, all negative)

A register-write tracer (`IWM_WRITE`/`IWM_WRITE_1`, ring buffers published as `DBG-regtrace-head/tail`) was compared with a Linux `iwlwifi` trace (tracepoints `iwlwifi_io` + `iwlwifi`, collected with `tools/linux-recon-all.sh`; reference data in `logs/linux-reference/`). Compare with `tools/regdiff.py`.

| Area | Result |
|---|---|
| PCI config space | Identical where comparable: DevCtl `0x00100c10`, PMCSR `0x0d000008`; LTR already enabled on macOS; ASPM not applicable (root-complex integrated endpoint) |
| ACPI (`\_SB.PCI0.CNVW`) | Power resource `WRST` has `_STA`=1 and empty `_ON`/`_OFF`; `_RST` performs an FLR. FLR ruled out (Bus Master/Memory Space stay enabled, FLR bit clear at failure). Nothing in ACPI cuts power, so an SSDT would add nothing. See `logs/linux-reference/acpi-CNVW-excerpt.dsl` |
| Init register sequence | RFH queue setup, `RFH_GEN_CFG`, scheduler (`SCD_*`), `UREG_CHICK`, `RELEASE_CPU_RESET` all match |
| Initial RX write index | Linux writes `0x1f8` (504) to `RFH_Q0_FRBDCB_WIDX_TRG`; itlwm wrote 8. Changed to 504 (test switch `0x4000` restores 8): **still fails** |
| Host command order before first scan | Same. Linux-only: `LDBG_CONFIG`, `DEBUG_GROUP 0x07` (debug logging), `SHARED_MEM_CFG` (reply only), `LARI_CONFIG_CHANGE` (BIOS band config), `LTR_CONFIG` (disabled in our build; re-enabling does not help) |
| Interrupt ack/mask pattern | Same (ack = `r1 | ~mask`) |
| Cosmetic init differences, not tested | `HW_IF_CONFIG` MAC step/dash `0x9008` vs Linux `0x9002` (legacy `hw_rev` conversion); `CSR_RESET` written as `0x80` instead of read-modify-write `0x91` |

## 8. Open candidates

1. **A degraded module / RF or power path (leading hypothesis).** Second-hand laptop with liquid exposure; 11ac fails on Windows *and* Linux; every software-visible aspect matches Linux. Why would it only break on macOS? Possibly because itlwm drives the card with a different duty pattern (power save off in our build, active scanning, immediate HT MCS15 2SS TX, RX bursts) that exceeds what a marginal supply rail / RF stage tolerates, while Windows/Linux (power save, more conservative rate control) stay below the threshold. This is a hypothesis, not proven. Cheapest discriminators: reseat/clean the M.2 contacts, then try another CNVi module (9560/9462/9461 M.2 2230; AX201 is a different CNVi generation and is not compatible with this PCH).
2. Platform power/clock handling of the CNVi function that cannot be seen from software (ACPI shows no power control for it).
3. A firmware behaviour triggered only by something not yet compared (e.g. payload contents of host commands; the Linux hcmd tracepoint records IDs only).

## 9. How to reproduce / continue

```bash
git clone https://github.com/OpenIntelWireless/itlwm.git && cd itlwm && git checkout 53c51c2
git clone --depth=1 https://github.com/acidanthera/MacKernelSDK.git
git apply /path/to/patches/itlwm-diagnostics.patch
xcodebuild -scheme itlwm -configuration Debug -derivedDataPath build
```

- Use the Debug kext in `Kernel > Add` of OpenCore and **disable the old binary patches [5]/[6]/[7]** (their logic is now in the source, see `itlhdr.h`: `IWM_PATCH_CAM_NO_POWERSAVE`, `IWM_PATCH_SKIP_LTR_CONFIG`, `IWM_PATCH_TX_TIMER_SEC`).
- Read diagnostics without sudo: `tools/dump-dbg.sh` (exports every `DBG-*` IORegistry property: `DBG-NN-dump`, `-hist` (register ring), `-ihist` (interrupt ring), `-cmds` (first bytes of each host command), `-errlog`, `DBG-live`, `DBG-testflags`). Do not rely on `dmesg`: the 128 KB ring is overwritten within seconds.
- Test switches, read at boot from the NVRAM variable `itlwm-test` (`sudo nvram itlwm-test=0x..`, remove with `sudo nvram -d itlwm-test`; default 0 = stock behaviour):

| Bit | Effect |
|---|---|
| 0x01 | scan channel 6 only |
| 0x02 | skip `BT_CONFIG` |
| 0x04 | 3 s delay before the first scan |
| 0x08 | single antenna (**firmware asserts, do not use**) |
| 0x10 | scan 2.4 GHz only |
| 0x20 | skip `PHY_DB` |
| 0x100 / 0x200 / 0x400 / 0x800 | skip `POWER_TABLE` / `TEMP_REPORTING` / `SF_CFG` / `BEACON_FILTERING` |
| 0x2000 | stock power behaviour (power save on, LTR_CONFIG sent) |
| 0x4000 | initial RX write index 8 (stock) instead of 504 (Linux value) |

## 10. Pitfalls met during the investigation

- Two FAT volumes called "NO NAME" (internal ESP and a USB EFI stick): writes silently went to the wrong one for two iterations. Always take the mount point from `mount | grep <esp device>` and compare the loaded kext UUID (`kextstat | grep itlwm` vs `dwarfdump -u`).
- `ioreg -l | grep DBG` only shows the first line of multi-line properties; use the export script.
- zsh has a `log` builtin; use `/usr/bin/log`.
- IORegistry properties vanish on reboot; export before rebooting.
- Never reset NVRAM on this machine class; the test variable above is a normal add/delete.
- AirportItlwm builds for macOS 15 come from a separate fork (laobamac) and do not build from the upstream `AirportItlwm-Sonoma14.4` target: a Debug build of that target did not load on 15.x and removed Wi-Fi entirely. Instrumentation works only with the plain `itlwm` target.
- Logs of a real session contain SSIDs/MACs/serials. The dumps in this repo were checked and contain none.

## 11. Ideas not yet tried

- Swap the module for another CNVi card (best next step).
- Capture host-command payloads on Linux (e.g. with `trace-cmd` + the `iwlwifi_dev_hcmd` raw data or `iwlmvm` debugfs) and diff field by field against `DBG-*-cmds`.
- Cosmetic init differences listed in section 7b.
- Done and negative: initial RX write index 504, register-write ordering trace, ACPI/SSDT review (nothing to emulate).
