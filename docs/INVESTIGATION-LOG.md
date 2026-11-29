# Investigation log (macOS session, 2026-11-28)

Each iteration changed one thing in the instrumented itlwm build (upstream commit `53c51c2` + `patches/itlwm-diagnostics.patch`, built with Xcode 16.4). Dumps referenced below are in `logs/dbg-dumps/`.

## Before the macOS session (Windows/Linux side, 17-28 Nov)
- Windows and Linux are stable on the same AP; 5 GHz 802.11ac is flaky on Windows, 5 GHz 802.11n is fine on both.
- On macOS itlwm 2.3.0 dies 5-60 s after connect on every band/AP/firmware tried; Bluetooth on/off, HT/VHT off, no aggregation, power save off, LTR skipped: no change. Three binary OpenCore patches (CAM, skip LTR_CONFIG, TX watchdog 4 s) made recovery possible but did not stop the failure.
- Firmware difference found and fixed (stock 46.4e1ceb39 vs Linux 46.7e3e4b69): no effect.

## Iteration 0 - build and audit
- Baseline build succeeded. Source audit: firmware paging, DMA masks (36-bit, correct for gen1 9000), RX buffer addressing looked fine. **MSI-X is not used** (`if (0)` in `iwm_attach`).
- The old error-log dump runs only after `device timeout` and needs `nic_lock`, which is exactly what fails, so earlier logs never showed any register values.

## Iteration 1 - CSR dump without nic_lock
- New `iwm_dbg_dump()` (CSRs, PCI config, interrupt counters, RX/TX state, all DMA addresses). The OpenCore patches [5]/[6]/[7] were ported to source because their binary patterns do not match a Debug build.
- Result: first dump was lost; `dmesg` (128 KB ring) is overwritten in seconds.

## Iteration 1b/1c - IORegistry persistence
- Dumps are now published as IORegistry properties (`DBG-*`), readable without sudo. A "live" snapshot every 2 s was added.
- Two iterations were wasted because the writes went to a different FAT volume with the same label (a USB EFI stick). Fixed by verifying the device node and the kext UUID after boot.
- Result: registers at failure are at **power-on defaults** and PCIe/CSR access still works.

## Iteration 2 - register history
- Ring of 64 samples (INT_MASK, GP_CNTRL, DRAM_INT_TBL, HW_IF, RESET) per 500 ms tick and per host command.
- Result: healthy baseline captured (`INT_MASK=ba00008b`, `GP_CNTRL=0c040005`, `DRAM_INT_TBL` set, `HW_IF=b0089008`, `RESET=0`). The last host command before the first death is always `SCAN_REQ_UMAC` (a passive scan).

## Iteration 3+4 - interrupt ring, freeze on anomaly, 2.4 GHz-only scan
- 128-entry interrupt ring, automatic freeze of the history when `DRAM_INT_TBL` reads 0 while ICT mode is on, first bytes of every host command, scan restricted to 2.4 GHz.
- Result: card still dies, about 0.8 s after the scan starts, with only 2.4 GHz channels. The 5 GHz hypothesis is rejected.

## Iteration 5 - NVRAM test switches
- Switches read from NVRAM variable `itlwm-test`. `0x3f` was an invalid test: bit 0x08 (single antenna) made the **firmware assert** on `PHY_CONFIGURATION` (`ADVANCED_SYSASSERT`, `NMI_INTERRUPT_LMAC_FATAL`). Side benefit: shows that a real firmware crash is reported and readable, unlike the real failure.
- `0x37` (scan ch 6 only, no `BT_CONFIG`, 3 s scan delay, 2.4 GHz only, no `PHY_DB`): still dies, and the registers are already at defaults **before the delayed scan is sent**. The scan is not the trigger.

## Iteration 6 - 100 ms sampler and init-command switches
- 100 ms register sampler for 40 s after the regular firmware starts; switches to skip `POWER_TABLE`, `TEMP_REPORTING`, `SF_CFG`, `BEACON_FILTERING`.
- `0xf04`: still dies. Precise timing: one life healthy until 9.73 s, last interrupt (RX burst) 10.19 s, defaults at 10.73 s; another life died between 21.99 and 22.09 s, 0.3 s after an RX burst.

## Linux recon (v4 script) and ACPI review
- Collected DSDT/SSDTs, full PCI config hex, runtime-PM state and iwlwifi tracepoints (`tools/linux-recon-all.sh`). First attempts produced empty traces because tracepoints exist only while the module is loaded; fixed by loading `iwlwifi` first, enabling the events, then restarting only `iwlmvm`.
- `CNVW` ACPI device: `WRST` power resource always on, `_RST` = FLR. Checked against failure dumps: Bus Master/Memory Space still enabled and FLR bit clear, so no FLR. LTR already enabled on macOS. PCI config matches Linux.

## Iteration 7 - register-write tracer
- Every CSR write (32-bit and 8-bit) recorded: first 12000 writes plus a 8192-entry tail that freezes at reset detection; published as binary IORegistry properties; `tools/regdiff.py` compares with the Linux trace.
- Init sequence matches Linux except the initial RX write index (504 vs 8) and cosmetic `HW_IF_CONFIG`/`CSR_RESET` details.

## Iteration 8 - initial RX write index 504
- Same as Linux. Card still dies. Timeline: scan at about 8.8 s, about 160 RX interrupts, interrupts stop at about 10.8 s with healthy registers, CSRs at defaults at about 12.1 s: the firmware goes silent first.

## Runtime diff against Linux
- Host command order before the first scan is the same; Linux-only commands are debug logging, `SHARED_MEM_CFG`, `LARI_CONFIG_CHANGE`. Interrupt ack/mask writes identical. No actionable difference.

## Conclusion so far
The device is reset to its default state 0.3-1 s after an RX interrupt burst, with no firmware assert. Ruled out: DMA addresses/alignment, paging, MSI-X, 5 GHz, the scan itself, `BT_CONFIG`, `PHY_DB`, power-table/thermal/smart-FIFO/beacon-filter commands, firmware version, power save/LTR. Also ruled out: PCI config differences, ACPI/FLR, LTR, initial RX write index, host command order. Open, in order of likelihood: a degraded module / RF-power path (second-hand unit with liquid exposure; 11ac fails on Windows and Linux too), platform clocking not visible from software, host-command payload differences. See `HANDOVER.md` section 8.
