# Inrush current: four large drives on a cold boot

**Applies to:** Seagate SATA drives in every AOOSTAR box (WTR PRO, WTR MAX, R7). **Required** on the 4-bay WTR PRO with 24–28 TB drives; set as the standard everywhere else.
**Script:** [`scripts/truenas/set-lowcurrent-spinup.sh`](../scripts/truenas/set-lowcurrent-spinup.sh) (1.3.0)

## The problem

A hard drive draws its highest current in the first seconds after power-on, while the motor brings the platters up to speed. Large drives have more platters to spin up. When every drive in the box starts at the same moment, those peaks add up.

AOOSTAR rates the WTR PRO for drives up to **22 TB**, and its support team confirmed the cause: four 28 TB drives exceed the power the design allows for a cold start. The symptom:

- With four 28 TB drives installed, a **cold boot** (power applied after being off) **hangs at POST**.
- A **warm reboot** works, because the drives are already spinning.
- With **three** drives the box cold-boots normally.

## What the manufacturer said

We asked AOOSTAR support before changing anything. In summary (their replies, 2026-11):

- The WTR PRO is **labeled for a maximum of 22 TB**. *"Larger capacity hard drives require more power for a cold boot."* Installing four 28 TB drives *"exceeds the designed power"*, so the drives fail POST.
- The three-then-four routine works *"because the three have already completed their cold boots"*, but they could not guarantee operation beyond the design limit.
- On low current spin-up: the drives start more slowly, and *"frequent starts and stops with short hibernation times may negatively impact the hard drive's lifespan"*. Their recommendation: **disable hibernation and let the drives run continuously**.

That set the rules for everything below: stay inside the power design rather than work around it, measure the result, and keep the drives spinning.

## Why not a bigger power adapter

**A power adapter larger than the supplied 120 W is not recommended.** The adapter is not the only limit: the
power for the drives passes through the board's own voltage regulation, which is sized for the 120 W design. A
bigger adapter lets the box *try* to draw more than that circuitry was built for during a cold start, which
risks burning out the internal voltage regulation rather than fixing anything. Lowering the drives' start-up
peak with low current spin-up (`ultra`) keeps every part inside its design, so that is the correct fix.

## Why set it on every box

The WTR MAX and R7 cold-boot with large drives without help. We set `ultra` on them anyway:

- **Longevity.** A lower cold-start peak means less stress on the power supply, the board's voltage regulation and the drive motors, on every power-on.
- **Consistency.** One setting across the fleet; a drive moved between boxes is already right.
- **The cost is small:** a few seconds longer before the drives are ready at power-on.

## The fix: Seagate low current spin-up

Seagate SATA drives have a firmware setting, *low current spin-up*, that starts the motor more gently. The peak is lower and spread over a few more seconds. Seagate's free [openSeaChest](https://github.com/Seagate/openSeaChest) tools set it.

| Property | |
|---|---|
| Where it's stored | in the **drive's own firmware**: it survives reboots and OS reinstalls, and moves with the drive to another box |
| Values | `ultra`, `low`, `disable` (the default). Some models accept `low` but not `ultra` |
| When it applies | only after a **full power cycle**: shut down, pull the cord about 10 s, power on. A reboot does not apply it |
| Cost | the drives take a few seconds longer to become ready at power-on; no effect once they're running |
| Scope | Seagate drives on a SATA connection only |

**Use `ultra`.** On a WTR PRO with four 28 TB drives, `low` still peaked at 117 W on a 120 W adapter. `ultra` peaked at 87 W in our worst-case test. The script does not fall back from `ultra` to `low` by itself; a drive that refuses `ultra` is reported as FAIL.

## The procedure, in stages

### Stage 1: get all four drives detected once

You need a running OS that can see all four drives to change their setting. With the drives still at the default, the box can't cold-boot with all four, so bring the fourth in after the others have spun up:

1. Power on with **three** drives installed and enter the BIOS setup.
2. Choose **Save and Reset**.
3. **As soon as the AMI logo appears**, insert the fourth drive.
4. The box continues booting with all four drives (check in the BIOS, or in TrueNAS under Storage › Disks).

This works because the three drives already finished their cold start, so the fourth starts alone. It's only for this one boot; once the setting is applied you won't need it again.

### Stage 2: set `ultra` on every drive

On TrueNAS SCALE, as root (`sudo -i`):

```sh
mkdir -p /root/seachest && cd /root/seachest
# copy set-lowcurrent-spinup.sh here, then:
chmod +x set-lowcurrent-spinup.sh
./set-lowcurrent-spinup.sh            # report: matching drives and their current state; changes nothing
./set-lowcurrent-spinup.sh --apply    # set 'ultra' on each matching drive
```

The script downloads the latest openSeaChest release from GitHub once (it falls back to the newest copy already downloaded if GitHub can't be reached), finds the drives, and sets the value. It prints `DONE  Successfully Enabled Ultra Low Current Spinup!` for each drive.

Which drives it picks is set by `MATCH`, a regular expression on the model name. The default `ST2[02468]000` selects the Seagate 20, 22, 24, 26 and 28 TB models (for example ST28000NM000C, ST24000NM000H) and skips SSDs, NVMe and smaller drives.

| Variable | Default | Meaning |
|---|---|---|
| `MODE` | `ultra` | `ultra`, `low` or `disable`; `--disable` is the same as `MODE=disable` |
| `MATCH` | `ST2[02468]000` | model regex |
| `OSC_VER` | `latest` | openSeaChest release; pin one with e.g. `OSC_VER=v26.03.2` |
| `WORK` | `/root/seachest` | download folder |
| `QUIET_CONSOLE` | `1` | lower the console log level during the run (see the notes) |

Changing the setting is safe on a live pool: it writes one drive setting, touches no data, and nothing changes until the next cold power-on.

### Stage 3: full power cycle

Shut down from the TrueNAS UI, **pull the power cord for about 10 seconds**, and power on. Watch the box come up with all four drives, without the three-then-four routine.

If you have a smart plug that measures power (we used a TP-Link HS300), watch the reading during the boot. See [measurements.md](measurements.md) for what we saw and for how to read a slow-refreshing app.

### Stage 4: verify

```sh
./set-lowcurrent-spinup.sh            # each drive: "Low Current Spinup: Ultra Low Enabled" (some report "Enabled")
./set-lowcurrent-spinup.sh --cleanup  # remove the downloaded release folders and tarballs; the script stays
```

## The same steps by hand

```sh
sudo -i
mkdir -p /root/seachest && cd /root/seachest
V=$(curl -fsSIL -o /dev/null -w '%{url_effective}' https://github.com/Seagate/openSeaChest/releases/latest); V=${V##*/tag/}; echo "$V"
curl -fLO https://github.com/Seagate/openSeaChest/releases/download/$V/openSeaChest-$V-linux-x86_64-portable.tar.xz
tar xf openSeaChest-$V-linux-x86_64-portable.tar.xz
C=$(find . -name openSeaChest_Configure -type f | head -1); P=$(find . -name openSeaChest_PowerControl -type f | head -1)
chmod +x "$C" "$P"

"$P" --scan                                                          # Vendor  Handle  Model  Serial  FwRev
for d in $("$P" --scan | awk '/ST2[02468]000/ {print $2}'); do       # $2 = handle (/dev/sgN)
  echo "== $d"; "$C" -d "$d" -i | grep -i 'low current spinup'       # before
  "$C" -d "$d" --lowCurrentSpinup ultra                              # "Successfully Enabled Ultra Low Current Spinup!"
done
# full power cycle (unplug), then read back:
for d in $("$P" --scan | awk '/ST2[02468]000/ {print $2}'); do echo "== $d"; "$C" -d "$d" -i | grep -i 'low current spinup'; done
```

## Replacing a drive

A new drive arrives at the Seagate default. In a 4-bay box with large drives, set `ultra` on it before you rely on a cold boot. Its first boot is three drives at `ultra` plus one at the default; if that hangs at POST, use stage 1 once, then stage 2 for the new drive.

## Undo

```sh
./set-lowcurrent-spinup.sh --disable --apply    # back to the Seagate default; needs a full power cycle too
```

Do this before moving a drive into a box where you want normal spin-up.

## Notes

- **Disable drive standby/spin-down.** Slow starts plus frequent spin-down and spin-up could shorten drive life (AOOSTAR's comment, and good advice). Our drives run continuously.
- **Don't use PUIS (power-up in standby) instead.** With PUIS a drive stays stopped until the host explicitly spins it up, and the BIOS on these boxes may never do that, so the drive disappears. Low current spin-up has no such risk.
- **"ataN.00: invalid command format 2" on the console is harmless.** While reading drive info (`-i`), openSeaChest asks whether certain SCSI commands are supported, using REPORT SUPPORTED OPERATION CODES with reporting option 2 (and 0). The Linux SCSI-to-ATA layer (libata) only implements options 1 and 3, so the **kernel** refuses the query and logs that warning; the query never reaches the drive. openSeaChest then retries with option 1. Source: Linux `drivers/ata/libata-scsi.c`, `ata_scsiop_maint_in`. The script lowers the console log level to 4 for the run (restored on exit) so the TrueNAS console menu isn't flooded, then counts those warnings and lists any **other** `ataN` kernel messages from the run, such as a link reset. Those would be real.
- **If a drive says "Setting Ultra Low Current Spinup not supported on this device",** that model can't do `ultra`. Decide whether `low` leaves enough margin for your box and adapter.
- **If the `Low Current Spinup` line is missing from `-i`,** the drive reports the feature another way and the query came back empty. Trust the `Successfully …` message from the set command, and the power-on behaviour.
- The script reads the device handle from column 2 of `openSeaChest_PowerControl --scan` (`Vendor Handle Model Serial FwRev`); SATA drives on AHCI show vendor `ATA`.

## Sources

- openSeaChest source: `openSeaChest_Configure.c` (option values, success and not-supported messages, the power-cycle notice) and `openseachest_util_options.c` (help text: "(SATA Only) (Seagate Only)", "Some products will support low, but not the ultra low").
- Release assets: <https://github.com/Seagate/openSeaChest/releases>
- Linux `drivers/ata/libata-scsi.c` (`ata_scsiop_maint_in`): <https://github.com/torvalds/linux>
