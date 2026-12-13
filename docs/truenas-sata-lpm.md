# SATA link power management off on TrueNAS SCALE

**Applies to:** TrueNAS SCALE 25.10 on the WTR PRO, WTR MAX and R7. The kernel details apply to any Linux AHCI host.
**Script:** [`scripts/truenas/set-sata-lpm.sh`](../scripts/truenas/set-sata-lpm.sh) (1.2.0; also runs on Proxmox VE, see [proxmox-sata-lpm.md](proxmox-sata-lpm.md))

## Why

SATA link power management (LPM) lets the controller and the drive put the link into low-power states (Partial, Slumber, DevSleep) when it's idle, and wake it on the next command. Every transition is a chance for a marginal link to fail.

On one WTR PRO, a drive in bay 3 built up **thousands of UDMA CRC errors** (SMART 199) under ShredOS, whose default is `med_power_with_dipm`, and its link fell back from 6.0 to 1.5 Gb/s. The other three drives, in the same box under the same policy, stayed at zero.

Policy `max_performance` keeps the link fully up, with no transitions. On an always-on NAS whose drives never sleep, the extra power is negligible, and it removes one variable when you're judging bays, cables and drives.

## The kernel parameter: get the name right

| | |
|---|---|
| **Correct** | `ahci.mobile_lpm_policy=1` |
| **Wrong** | `ahci.lpm_policy=1`: there is no such parameter. The kernel ignores it silently and the ports stay at their default |

From Linux `drivers/ata/ahci.c`: `module_param(mobile_lpm_policy, int, 0644)`, described as *"Default LPM policy. Despite its name, this parameter applies to all chipsets, including desktop and server chipsets."*

| Value | sysfs name | Meaning |
|---|---|---|
| 0 | `keep_firmware_settings` | leave whatever the BIOS set (TrueNAS's default) |
| **1** | **`max_performance`** | **no power saving: what we want** |
| 2 | `medium_power` | HIPM Partial |
| 3 | `med_power_with_dipm` | HIPM Partial + DIPM; ShredOS's built-in default |
| 4 | `min_power_with_partial` | adds DevSleep |
| 5 | `min_power` | most saving |

The running policy per port is in `/sys/class/scsi_host/host*/link_power_management_policy`.

The BIOS item *Aggressive SATA Device Sleep* covers DevSleep only. It doesn't replace this setting.

## Two layers

**Found on a WTR MAX:** after setting the kernel option and a full power cycle, `ahci.mobile_lpm_policy=1` was on the running command line, yet every port with a disk still read `keep_firmware_settings`.

**The cause is in the kernel.** TrueNAS 25.10 runs kernel 6.12. Its `ahci_update_initial_lpm_policy()` returns early, without applying the option, for any port that advertises hot-plug or eSATA (the PxCMD.HPCP or ESP bits, usually set by the BIOS hot-plug setting). The WTR MAX's ports advertise hot-plug even though AOOSTAR states they are not hot-plug capable. The kernel comment says *"do not enable LPM if the port advertises itself as an external port"*. The kernel does accept a runtime write to `link_power_management_policy` on those ports, so a write at boot works.

So the script stores both layers, and both live in the TrueNAS configuration database (they survive reboots and updates, and are included in config backups):

| Layer | What | Reaches |
|---|---|---|
| 1 | `kernel_extra_options` += `ahci.mobile_lpm_policy=1` | ports that don't advertise hot-plug, from driver probe on |
| 2 | Init/Shutdown task: type COMMAND, **POSTINIT**, comment `set-sata-lpm`; writes `max_performance` to every `link_power_management_policy` at each boot | every port that accepts a policy, including hot-plug ports |

You can see the task in the web UI under **System › Advanced › Init/Shutdown Scripts**.

### About `kernel_extra_options`

TrueNAS rebuilds the GRUB command line itself, so editing GRUB by hand doesn't last. Extra kernel options belong in the middleware setting `kernel_extra_options`:

- It has no field in the web UI; it's set with `midclt call system.advanced.update`.
- A new value takes effect at the next reboot.
- Setting it **replaces the whole string**. The script reads the current value first, removes any old LPM option from it (including the bogus `ahci.lpm_policy`), and adds `ahci.mobile_lpm_policy=1`, so every other option you have is kept.

## Procedure (script)

```sh
sudo -i
cd /root                          # copy set-sata-lpm.sh here
chmod +x set-sata-lpm.sh
./set-sata-lpm.sh                 # report: policy per port with disks, kernel option, boot task, diagnosis
./set-sata-lpm.sh --apply --now   # store the kernel option + boot task, switch the running ports, report again
```

1. **Before:** each port with a disk reads `keep_firmware_settings`.
2. **`--apply`** writes the kernel option and creates (or corrects) the boot task, then reads both back. **`--now`** also switches the live ports, so the change works without a reboot. Switching LPM on a live pool is safe: it only changes the link's idle behaviour.
3. **After the next reboot,** run `./set-sata-lpm.sh`. Expect `OK    all N port(s) with disks are at max_performance`. If you get `WARN … NOT at max_performance although … is on the cmdline`, the boot task is missing or disabled; `--apply` fixes it.
4. Running `--apply` again changes nothing: every line reads `OK … already`.
5. Run a report after each TrueNAS update. The setting should carry over; the report is cheap proof.

**Undo:** `./set-sata-lpm.sh --remove`, then reboot. It removes the kernel option and deletes the boot task; every other kernel option is kept.

| Option | Default | Meaning |
|---|---|---|
| `POLICY` | `1` | 0–5 from the table above |

## Procedure (manual)

```sh
sudo -i
cat /sys/class/scsi_host/host*/link_power_management_policy
midclt call system.advanced.config | jq -r .kernel_extra_options          # note what's there; keep it
midclt call system.advanced.update '{"kernel_extra_options": "<existing options> ahci.mobile_lpm_policy=1"}'
midclt call system.advanced.config | jq -r .kernel_extra_options          # read back
for p in /sys/class/scsi_host/host*/link_power_management_policy; do echo max_performance > "$p"; done   # live
reboot
cat /proc/cmdline                                                          # contains ahci.mobile_lpm_policy=1
cat /sys/class/scsi_host/host*/link_power_management_policy                # max_performance
```

On a box whose ports advertise hot-plug, add the boot task as well: **System › Advanced › Init/Shutdown Scripts › Add**, type *Command*, when *Post Init*, command:

```sh
sh -c 'for p in /sys/class/scsi_host/host*/link_power_management_policy; do echo max_performance > "$p" 2>/dev/null || true; done'
```

## Results

| Box | Ports with disks at `max_performance` after a reboot | Note |
|---|---|---|
| WTR PRO | 4 of 4 | kernel option + boot task |
| WTR MAX | 6 of 6 | needed the boot task: kernel option on the cmdline alone left them at `keep_firmware_settings` |

## Sources

- Linux v6.18 `drivers/ata/ahci.c` (`mobile_lpm_policy`) and `drivers/ata/Kconfig` (`SATA_MOBILE_LPM_POLICY`, values 0–5): <https://github.com/torvalds/linux>
- Linux v6.12 `drivers/ata/ahci.c` (`ahci_mark_external_port`, the early return in `ahci_update_initial_lpm_policy`) and `drivers/ata/libata-sata.c` (`ata_scsi_lpm_store`): <https://github.com/torvalds/linux/tree/v6.12/drivers/ata>
- TrueNAS Init/Shutdown tasks, `initshutdownscript.create` (type COMMAND, when POSTINIT): <https://api.truenas.com/v26.0/api_methods_initshutdownscript.create.html>
