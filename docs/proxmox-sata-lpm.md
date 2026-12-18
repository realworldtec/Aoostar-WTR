# SATA link power management and link speed on Proxmox VE

**Applies to:** Proxmox VE 9.3 (kernel 7.0) on the WTR PRO; any Debian-based Linux AHCI host with GRUB or
systemd-boot. The kernel details are the same as on TrueNAS: read [truenas-sata-lpm.md](truenas-sata-lpm.md)
first for *why* LPM matters and why one layer isn't enough.
**Script:** [`scripts/truenas/set-sata-lpm.sh`](../scripts/truenas/set-sata-lpm.sh) (1.2.0). One script for
TrueNAS and Proxmox: it detects the platform and the boot loader.
**Tested on:** a WTR PRO (AMD Ryzen 7 5825U, BIOS 0.33) with 4 × WD Red Pro 6 TB, Proxmox VE 9.3.1,
2026-12-13. Every step below was run on that unit and read back after a reboot.

## Proxmox's default is a power-saving policy

On a fresh Proxmox install every SATA port reported **`med_power_with_dipm`**: link power transitions on.
That is the same default as ShredOS, the setting under which we saw a drive build up thousands of UDMA CRC errors
and fall back to 1.5 Gb/s ([truenas-sata-lpm.md](truenas-sata-lpm.md#why)). TrueNAS, by comparison, leaves the
firmware setting (`keep_firmware_settings`). So a WTR PRO running Proxmox starts with link power saving on unless
you change it.

## Where the settings live on Proxmox

| Layer | What | Proxmox location |
|---|---|---|
| 1 | `ahci.mobile_lpm_policy=1` on the kernel command line | systemd-boot (UEFI with ZFS root): `/etc/kernel/cmdline`, then `proxmox-boot-tool refresh`. GRUB: a drop-in `/etc/default/grub.d/set-sata-lpm.cfg`, then `proxmox-boot-tool refresh` or `update-grub` |
| 2 | `max_performance` written to every `link_power_management_policy` at boot | udev rule `/etc/udev/rules.d/90-set-sata-lpm.rules` (every SATA host as it appears) |
| optional | `libata.force=<port>:3.0Gbps` link speed cap from boot | same place as layer 1 |

The script edits only its own entries: every other kernel option is kept, and so are other `libata.force`
entries (a `1:noncq`, say). Layer 2 covers ports that advertise hot-plug, which the kernel skips at probe time.

## Procedure

```sh
./set-sata-lpm.sh                                   # report: port, controller, disk, serial, policy, link speed, limit
./set-sata-lpm.sh --apply --now                     # store both layers, switch the running ports
reboot
./set-sata-lpm.sh                                   # expect: OK    all N port(s) with disks are at max_performance
```

Our run: `stored for next boot: 'ahci.mobile_lpm_policy=1'`, `DONE update-grub`, `DONE udev rule written`; after
the reboot the option was on the running command line and all four ports read `max_performance`.

**Undo:** `./set-sata-lpm.sh --remove`, then reboot.

## Capping one port's link speed

**Turn LPM off first.** The cap is an extra step for a port that still misbehaves with every port at
`max_performance`; it does not fix LPM-induced errors on its own. In
[issue #1](https://github.com/realworldtec/Aoostar-WTR/issues/1) a 3.0 Gb/s cap alone did nothing while LPM stayed
at Proxmox's default `med_power_with_dipm`; setting `max_performance` on all four ports stopped the `BadCRC`
errors on ata3 and brought every link back to 6.0 Gb/s, with the cap removed.

For a port whose link won't train cleanly at 6.0 Gb/s (CRC errors, `BadCRC`/`10B8B` in `dmesg`, libata lowering
the limit at runtime), cap it from boot. The kernel will not raise a lowered limit at runtime, and the runtime
fallback is lost at every reboot: each boot trains at 6.0 Gb/s again, fails, and adds CRC errors before it falls
back. A boot-time cap avoids that.

```sh
./set-sata-lpm.sh --apply --force-speed 3:3.0Gbps   # ata3 -> 3; several ports: 3:3.0Gbps,4:3.0Gbps
reboot
./set-sata-lpm.sh                                   # ata3: link 3.0 Gbps, limit 3.0 Gbps
dmesg | grep "ata3: SATA link up"                   # ata3: SATA link up 3.0 Gbps (SStatus 123 SControl 320)
./set-sata-lpm.sh --apply --force-speed none        # remove the cap (reboot)
```

On our unit the cap applied to ata3 only, the other three ports stayed at 6.0 Gb/s, and removing it brought ata3
back to 6.0 Gb/s after the reboot.

**Does 3.0 Gb/s cost a hard drive anything?** No, for a single spinning drive: a 3.0 Gb/s link carries roughly
280-300 MB/s of data, more than a 3.5" drive sustains. Measured below.

## Bay order and ports (AMD WTR PRO)

Checked by serial number with the unit open: bay 1 (bottom) = `ata1`, bay 2 = `ata2`, **bay 3 (second from the
top) = `ata3` = the second AHCI controller, port 1**, bay 4 (top) = `ata4`. Details in
[hardware.md](hardware.md#bay-order-and-device-names-wtr-pro). The script's report shows port, controller and
serial side by side, so you can check your own unit the same way.

## Disks passed through to a TrueNAS VM

A common WTR PRO layout is Proxmox on the box and TrueNAS in a VM, with the data disks passed through **by
disk** (`qm set <vmid> -scsi1 /dev/disk/by-id/ata-...`). We built exactly that, with one drive in bay 3, using
[`scripts/proxmox/pve-tn-passthrough-test.sh`](../scripts/proxmox/pve-tn-passthrough-test.sh)
(TrueNAS 25.10.8, q35 + OVMF, virtio-scsi).

| Check | Result |
|---|---|
| The disk inside TrueNAS | `QEMU HARDDISK` on virtio-scsi; the serial is passed through (`serial=`), no SATA transport, no rotation rate |
| SMART inside TrueNAS | *"SMART support is: Unavailable - device lacks SMART capability"*: no attributes, no CRC counter, temperature 0 C |
| LPM inside TrueNAS | the guest's `link_power_management_policy` files belong to QEMU's **emulated** AHCI controller, which carries only the virtual DVD. The passed-through disk has no SATA link in the guest; `set-sata-lpm.sh` run in the guest lists only the DVD |
| Host during the guest's 20 GiB write and read | the host kept the port at `max_performance`; SMART UDMA CRC = 0; nothing new in `dmesg` |
| Guest throughput, link 6.0 Gb/s | write 181 MB/s, read 250 MB/s (`dd bs=1M`, compression off, `primarycache=metadata` so reads come from the disk) |
| Guest throughput, link capped at 3.0 Gb/s on the host | write 171 MB/s, read 262 MB/s: within run-to-run variance |

**What that means:**

- **With disk passthrough, the Proxmox host owns the SATA link.** LPM and `libata.force` must be set on the host;
  setting them inside TrueNAS changes nothing for the passed-through disks.
- **Only the host can see the drive's health.** SMART attributes, CRC counts and link errors are read on the
  Proxmox host (`smartctl` against `/dev/disk/by-id/ata-...`, `dmesg`). TrueNAS's own SMART tests and alerts do
  not work on a passed-through disk; schedule and watch them on the host.
- **LPM off comes first; a 3.0 Gb/s cap is only an extra step** for a bay whose link still misbehaves at
  6.0 Gb/s with LPM off. It costs a hard drive nothing measurable, but it does not replace LPM off.

If you want TrueNAS to own the links (its own LPM, SMART and alerts), pass through the whole AHCI **controller**
(PCI passthrough, IOMMU) instead. Then all drives on that controller move to the VM together, and the guest's
kernel options apply.

## Sources

- Linux `drivers/ata/ahci.c` (`mobile_lpm_policy`), `drivers/ata/libata-core.c` (`libata.force` link speed
  limits), `Documentation/admin-guide/kernel-parameters.txt` (`libata.force`): <https://github.com/torvalds/linux>
- Proxmox VE host boot loader and `proxmox-boot-tool`: <https://pve.proxmox.com/wiki/Host_Bootloader>
