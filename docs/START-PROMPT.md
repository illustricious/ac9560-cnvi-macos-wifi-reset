# Starting prompt for an agent continuing this work (macOS machine with the hardware)

You work directly on a ThinkPad X390 Hackintosh (macOS 15.8, OpenCore 1.0.8). Read `HANDOVER.md` (mandatory) and `docs/INVESTIGATION-LOG.md`. Do not repeat the experiments of section 5. Do not claim the hardware is broken: Windows and Linux are stable with the same AP.

**Goal:** find why itlwm makes the Intel AC 9560 CNVi (8086:9DF0) reset itself a few seconds after the regular firmware starts, while Linux iwlwifi with the same firmware stays stable, and fix it in the itlwm source.

**Method:**
1. Audit the environment without changing anything (`sw_vers`, `xcodebuild -version`, `kextstat | grep -i itlwm`, `diskutil list`).
2. Build upstream itlwm (commit 53c51c2) with `patches/itlwm-diagnostics.patch` using full Xcode.
3. Test one variable per iteration. Use the NVRAM switches (`itlwm-test`) from section 9 of the handover and read the results with `tools/dump-dbg.sh`.
4. Before touching the EFI partition: mount it, **verify the device node**, back up `config.plist` and `Kexts/itlwm.kext`, replace the kext, `plutil -lint` the config, unmount, and after reboot verify the loaded kext UUID.
5. Log every iteration (date, change, backup, result, rollback).

**Rules:** do not change other working kexts or settings (webcam, brightness, Bluetooth, trackpad, HDMI, USB Wi-Fi adapter, CPUFriend). Never reset NVRAM. Do not disable SIP/Gatekeeper globally. Always unmount the ESP after writing. Ask the user to run commands that need `sudo`; never ask for passwords or tokens in chat.
