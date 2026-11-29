# ac9560-cnvi-macos-wifi-reset

Debugging notes, an instrumented build and the collected data for a hard problem: an **Intel Wireless-AC 9560 (CNVi, PCI `8086:9DF0`)** in a ThinkPad X390 Hackintosh stops responding a few seconds after connecting when driven by **itlwm 2.x on macOS 15 (OpenCore 1.0.8)**, while the same card is stable on Windows and Linux (iwlwifi) with the same access point.

**Status: root cause not found. Software-visible behaviour matches Linux; leading hypothesis is now a degraded module/RF-power path** (second-hand unit with liquid exposure; 802.11ac also fails on Windows and Linux). Next step: swap the CNVi module.

## Key finding

When the card dies, its CSRs return to power-on defaults (`INT_MASK=0`, `DRAM_INT_TBL=0`, `INIT_DONE=0`, `HW_IF` changes) while PCIe stays in D0 and the firmware reports **no assert**. The device is reset behind the driver, typically 0.3-1 s after an RX interrupt burst, and usually within a few seconds of the regular firmware starting.

It is *not*: RX-buffer alignment or DMA addresses, firmware paging, MSI-X (itlwm doesn't use it), 5 GHz scanning, the scan itself, `BT_CONFIG`, `PHY_DB`, `POWER_TABLE`, `TEMP_REPORTING`, `SF_CFG`, beacon filtering, the firmware version, or a reported firmware assert (a real assert *is* reported and readable; see `logs/dbg-dumps/iter5-0x3f-*`).

## Contents

| Path | What |
|---|---|
| `HANDOVER.md` | Full summary: hardware, evidence per OS, everything tried, findings, how to continue |
| `docs/INVESTIGATION-LOG.md` | Iteration-by-iteration log |
| `docs/START-PROMPT.md` | Prompt to hand this work to another agent/engineer |
| `patches/itlwm-diagnostics.patch` | Patch against `OpenIntelWireless/itlwm` commit `53c51c2`: lock-free CSR dumps, register/interrupt rings, 100 ms sampler, freeze on reset detection, register-write tracer, NVRAM test switches |
| `tools/dump-dbg.sh` | Export the `DBG-*` IORegistry properties, text and binary (no sudo) |
| `tools/linux-recon-all.sh` | One-shot Linux collector: ACPI tables, PCI config hex, PM state, iwlwifi register/command traces |
| `tools/regdiff.py` | Diff the Linux register-write trace against the itlwm `DBG-regtrace-head.bin` |
| `tools/research/` | Small Python helpers (firmware TLV comparison / swapping) |
| `logs/dbg-dumps/` | Sanitised diagnostic dumps (iterations 1-8) |
| `logs/regtrace/` | Binary register-write traces from itlwm (12-byte entries: t_us, offset (bit 31 = 8-bit), value) |
| `logs/linux-reference/` | Linux init writes, host command order, `lspci` of the device, ACPI `CNVW` excerpt |

## Build

```bash
git clone https://github.com/OpenIntelWireless/itlwm.git && cd itlwm
git checkout 53c51c2
git clone --depth=1 https://github.com/acidanthera/MacKernelSDK.git
git apply ../patches/itlwm-diagnostics.patch
xcodebuild -scheme itlwm -configuration Debug -derivedDataPath build
```

Built with Xcode 16.4 on macOS 15.8. Test switches are set with `sudo nvram itlwm-test=0x..` (see `HANDOVER.md` section 9; never use bit `0x08`). The instrumentation only works with the `itlwm` target; AirportItlwm for macOS 15 is a separate fork..

## Privacy

SSIDs, MAC addresses, serial numbers, IP addresses, local paths and OpenCore configs (SMBIOS data) were removed. Firmware blobs and built kexts are intentionally not included.

## License

The patch is a derivative work of itlwm (GPL-2.0) and is distributed under the same terms. Notes, scripts and logs: CC0 / public domain.
