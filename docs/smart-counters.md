# SMART counters worth watching

The overall SMART verdict ("PASSED") reflects only the current normalised values. It can stay PASSED long after a link has gone bad. Read the **raw** values, and judge their **movement**: these are lifetime counters that never reset, so compare against your last reading, not against zero.

```sh
smartctl -i -A /dev/sdX | grep -E 'Serial|^  5|^ 9|^18[78]|^19[4789]'
```

| ID | Name | What it counts | A rise means | Severity |
|---|---|---|---|---|
| 5 | Reallocated_Sector_Ct | sectors remapped to spares | media wearing or damaged | **serious** |
| 187 | Reported_Uncorrect | reads that ECC couldn't fix | media | **serious** |
| 197 | Current_Pending_Sector | sectors waiting to be remapped | media | **serious** |
| 198 | Offline_Uncorrectable | sectors found bad by the offline scan | media | **serious** |
| 199 | UDMA_CRC_Error_Count | corrupted frames on the SATA link | cable, bay/backplane, or the drive's interface. **Move the drive to another bay to tell which** | watch |
| 188 | Command_Timeout | commands that never completed | usually the link (resets) or power | watch |
| 194 | Temperature_Celsius | the first number of the raw value is °C | keep Seagate Exos at or below 40 °C in service | context |
| 9 | Power_On_Hours | | the drive's age | context |

Also watch the **negotiated SATA link speed** (`smartctl -i`: `SATA Version is: … current: 6.0 Gb/s`). A link that fell back to 1.5 Gb/s together with rising 199 is a failing link.

## Seagate's packed 188

On Seagate drives the 188 raw value is three 16-bit counters packed into one number: **total / over 5 s / over 7.5 s**. Example:

```text
4295032833 = 0x0001_0001_0001 = 1 / 1 / 1
```

Decode it with shell arithmetic:

```sh
r=4295032833; echo "$((r & 65535))/$(((r >> 16) & 65535))/$(((r >> 32) & 65535))"
```

A **WORST** value of 253 on 188 means the attribute has never been updated: normal for a new drive.

## What we saw

One drive in bay 3 of a WTR PRO built up thousands of 199 errors under ShredOS with LPM on, and its link fell back from 6.0 to 1.5 Gb/s. The other three drives in the same box stayed at 0. Under TrueNAS, one-hour reads showed no new errors on a known-good drive in bay 3 or on the suspect drive in bay 4. The drive was replaced; its successor and the other three certified at 0/0 with LPM off. That case is why the burn-in now runs with LPM off and why 199 is compared against its starting value, not against zero.
