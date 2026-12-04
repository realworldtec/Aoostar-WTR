# ShredOS burn-in with LPM off

**Files:** [`scripts/shredos/ShredOS_grub_opt.cfg`](../scripts/shredos/ShredOS_grub_opt.cfg) (the template), [`scripts/shredos/patch-shredos-stick.sh`](../scripts/shredos/patch-shredos-stick.sh) (2.0.0), [`scripts/shredos/certify-checks.sh`](../scripts/shredos/certify-checks.sh)

> **ShredOS erases drives.** In nwipe, select only the drives you mean to wipe. Never select a boot NVMe or any device you want to keep. The template's `--nousb` keeps the USB stick itself out of the list.

## Certify every drive before it holds data

> *"Never trust a weapon you haven't test-fired yourself."*

The same goes for a drive. Until every sector has been written and read back, in the box it will live in, a new drive is untested, whatever the box it came in says. We treat the certification as **mandatory**: no drive joins a pool without a clean nwipe certificate.

Our first WTR PRO batch proved why. Four new 28 TB drives were certified together. Three finished in about 74 hours. The fourth took **96 hours**, averaged 22% slower than its siblings and picked up SATA CRC errors. It went back under RMA before it held a single byte. Without the burn-in it would have gone into the pool.

## How long it takes

Plan on **3 to 4 days** for a batch of 24–28 TB drives. The pass writes every byte and reads it all back, so it moves twice the drive's capacity. All drives run in parallel; the batch finishes with the slowest drive.

Actual times, from the nwipe certificates (zero pass + full verify, four drives in parallel in a WTR PRO, 2026-11-25 to 11-29):

| Drive | Capacity | Duration | Average throughput | Result |
|---|---|---|---|---|
| ST24000NM000H (×2) | 24 TB | 58 h 14 m – 59 h 06 m | 225–228 MB/s | erased, 0 errors |
| ST28000NM001C (×2) | 28 TB | 73 h 09 m – 74 h 38 m | 208–212 MB/s | erased, 0 errors |
| ST28000NM000C (×3) | 28 TB | 73 h 53 m – 74 h 53 m | 207–210 MB/s | erased, 0 errors |
| ST28000NM000C (the RMA drive) | 28 TB | **95 h 48 m** | **162 MB/s** | erased, 0 errors, but slow with CRC errors: returned |

**Expected vs actual.** A drive starts on its fast outer tracks at about 270 MB/s and slows toward the inner tracks. An estimate made from the first hour's speed undershoots badly:

| Capacity | Estimate at the starting speed (~270 MB/s) | Actual | Plan for |
|---|---|---|---|
| 24 TB | ~49 h | ~59 h | 2½ days |
| 28 TB | ~58 h | ~74 h | 3+ days; **4 days** with the checks, a slow drive or a restart |

Two lessons from the table:

- **Compare drives of the same model, side by side.** The bad drive's certificate says *erased, 0 errors*. Only its duration and throughput, next to three identical drives, gave it away. Check SMART 199 too ([smart-counters.md](smart-counters.md)).
- **Budget the time up front.** Four days is the price of trusting 28 TB of someone's data. Cutting the pass short, or skipping the verify, removes the part that proves the drive.

## Why with LPM off

[ShredOS](https://github.com/PartialVolume/shredos.x86_64) boots from a USB stick straight into [nwipe](https://github.com/martijnvanbrummelen/nwipe), wipes every selected drive in parallel, and writes a PDF certificate per drive back to the stick.

ShredOS's kernel default for SATA link power management is `med_power_with_dipm`. Production TrueNAS runs with LPM off ([truenas-sata-lpm.md](truenas-sata-lpm.md)). If the burn-in runs with LPM on, a CRC error during the burn-in tells you nothing about how the drive will behave in production. So the stick boots with the same policy as production.

## The template: `ShredOS_grub_opt.cfg`

ShredOS's built-in GRUB loads `/boot/grub/grub.cfg` from the first device that has `/boot/shredos.id`, so that file decides the kernel options. The template goes into both `boot/grub/grub.cfg` and `EFI/BOOT/grub.cfg` on the stick, so legacy and UEFI boots behave the same.

The ShredOS entry:

```text
linux /boot/bzImage console=tty3 loglevel=3 ahci.mobile_lpm_policy=1 log_buf_len=64M nwipe_options="--method=zero --verify=last --rounds=1 --noblank --nousb --no-abort-on-block-errors"
```

| Option | Why |
|---|---|
| `ahci.mobile_lpm_policy=1` | SATA LPM `max_performance` on every port, as in production. The real parameter name; `ahci.lpm_policy` doesn't exist |
| `log_buf_len=64M` | a large kernel log buffer, so a long multi-drive run doesn't push the early ATA messages out |
| `console=tty3 loglevel=3` | kernel messages off the nwipe screen |
| `--method=zero --verify=last --rounds=1` | one zero pass plus a full read-back verify: every sector written and read |
| `--noblank` | skip the extra blanking pass after the method |
| `--nousb` | never list USB devices, so the stick can't be selected |
| `--no-abort-on-block-errors` | keep going past a bad block and report it, so the certificate shows the full extent |

The template keeps ShredOS's *nomodeset* entry (same options) and the Memtest86+ entries.

## Put the template on the sticks: `patch-shredos-stick.sh`

Runs on macOS (bash 3.2) or Linux. It copies the template over both `grub.cfg` files on each ShredOS stick, reads them back and compares byte for byte. It never edits the stick's file in place.

```sh
cd scripts/shredos
./patch-shredos-stick.sh --selftest      # proves the script on this machine with a mock stick -> SELFTEST PASS
./patch-shredos-stick.sh                 # dry run: lists ShredOS USB sticks, shows their current kernel lines
./patch-shredos-stick.sh --apply         # copy the template to every ShredOS USB stick found
./patch-shredos-stick.sh --apply /Volumes/SHREDOS     # only this one
diskutil eject /Volumes/SHREDOS          # macOS, per stick, before pulling it
```

- **Which volumes it touches:** only volumes that have `boot/shredos.id` **and** sit on a USB device (`diskutil` on macOS, `lsblk` on Linux). A volume you name is processed even if its transport can't be read; one that isn't USB also needs `--force`.
- **It checks the template first:** plain text (not TextEdit rich text), has `linux /boot/bzImage` lines, every one of them has `ahci.mobile_lpm_policy=`, and none has `ahci.lpm_policy`.
- **Backups and logs:** a one-time `grub.cfg.orig` is kept on the stick, and every run is logged to `~/patch-shredos-stick_<timestamp>.log`.
- Use another template with `REF=/path/to/other.cfg ./patch-shredos-stick.sh --apply`.

## Check every run: the three checks

At the ShredOS console press **ALT-F2** for a shell (ALT-F1 returns to nwipe). Run these before starting nwipe and again during the run:

```sh
cat /proc/cmdline
cat /sys/class/scsi_host/host*/link_power_management_policy
for d in a b c d; do echo sd$d; smartctl -i -A /dev/sd$d | grep -E 'Serial|^188|^194|^199'; done
```

| # | Shows | Expect |
|---|---|---|
| 1 | the kernel command line | `ahci.mobile_lpm_policy=1 log_buf_len=64M` and the `nwipe_options` defaults. If not: wrong stick, or its `grub.cfg` isn't the template |
| 2 | link power management, one line per port | `max_performance` on every port |
| 3 | per drive: serial, 188, 194, 199 | 188/199 raw values unchanged from the start of the run; temperature (194) ideally ≤ 40 °C |

How to read 188 and 199: [smart-counters.md](smart-counters.md).

## The same in one line: `certify-checks.sh`

Copy `scripts/shredos/certify-checks.sh` to each stick as `tools/certify-checks.sh` (any file manager is fine; eject before pulling the stick). On the box, at ALT-F2:

```sh
mkdir -p /m && mount $(cat /boot_device.txt)1 /m && sh /m/tools/certify-checks.sh wtr-pro-1
```

The last word is a label for the saved file (the box's name). The script:

- runs the three checks and judges them OK, WARN or FAIL;
- shows each drive's temperature and flags anything over 40 °C (`TEMP_WARN=42 sh …` to change the limit);
- compares 188 and 199 with the **first time this stick saw that serial**, kept in `checks/baseline.tsv` on the stick, so a rise shows as `+n`;
- decodes Seagate's packed 188 as total / over 5 s / over 7.5 s;
- lists the nwipe PDFs and logs already on the stick;
- saves everything to `checks/<box>-<date>.txt` on the stick, then **unmounts the stick**.

It's plain POSIX `sh` and read-only on the drives.

### Three things about the stick

- **Why the PDFs aren't visible from ALT-F2:** the stick isn't mounted there. ShredOS mounts it only for a moment to copy the PDFs and logs to its root when a wipe finishes. Once you mount it at `/m` they're visible; the script lists them.
- **Always unmount before going back to nwipe.** If the stick is still mounted when nwipe finishes, ShredOS can't mount it to save the PDFs. The script unmounts; if you mount by hand, finish with `umount /m`.
- **Keep your tools out of `etc/` on the stick.** ShredOS copies only `etc/nwipe/nwipe.conf`, `nwipe_customers.csv` and `logo.jpg` from there into RAM, and runs nothing. `tools/` keeps the script out of ShredOS's way. The script finds the stick through `/boot_device.txt`, which ShredOS writes at boot.

## Good to know

- **ShredOS's clock is UTC.** File names and the check output are in UTC.
- **The `system_uuid` in ShredOS's dmesg file names is identical on every AOOSTAR box** (a firmware default), so it can't tell boxes apart. That's what the box label on `certify-checks.sh` is for.
- **`sdX` letters follow the ports, not the bays.** Identify drives by serial. On the WTR PRO, bay 1 is the bottom bay and bay 4 the top.
- **Throughput we saw:** about 270 MB/s per drive at the start of a pass on ST28000NM000C and 257 MB/s on ST28000NM001C, written in parallel on four drives (about 1,080 MB/s total). Averaged over a whole pass it is about 210 MB/s ([How long it takes](#how-long-it-takes)). A different model gives a different speed; compare drives of the same model.

## Sources

- ShredOS boot configuration: `board/shredos/embed/grub.cfg`, `configs/shredos_defconfig`: <https://github.com/PartialVolume/shredos.x86_64>
- nwipe options: <https://github.com/martijnvanbrummelen/nwipe>
