#!/bin/sh
# certify-checks.sh - the ShredOS certify checks, run from the USB stick on the ShredOS console.
#
# Copy this file to the ROOT of each ShredOS stick as  tools/certify-checks.sh  (Finder is fine).
# On the box, press ALT-F2 and type ONE line (the box name is just a label for the saved file):
#
#     mkdir -p /m && mount $(cat /boot_device.txt)1 /m && sh /m/tools/certify-checks.sh wtr-pro-b
#
# What it does, every time:
#   1. kernel command line      - expects ahci.mobile_lpm_policy=1
#   2. SATA link power, per port - expects max_performance everywhere
#   3. every SATA drive except the stick: serial, model, 188 (decoded on Seagate), 199 and the
#      temperature (194; WARN above TEMP_WARN, default 40 C - the Seagate in-service target),
#      compared with the FIRST time this stick saw that serial (checks/baseline.tsv)
#   4. lists the nwipe PDFs and logs already on the stick (they sit at its root)
#   5. saves all of it to  checks/<box>-<date>.txt  on the stick, then UNMOUNTS the stick
#
# Why it unmounts: when nwipe finishes, ShredOS mounts the stick itself to copy the PDFs.
# If the stick were still mounted at /m that mount fails and the PDFs never reach the stick.
# Why not /etc on the stick: ShredOS only copies three files from <stick>/etc/nwipe/
# (nwipe.conf, nwipe_customers.csv, logo.jpg) into RAM. Nothing there is run.
# Why /boot_device.txt: ShredOS writes the stick's device there at boot. Its own finder,
# find_shredos_boot_disc.sh, also rewrites /exclude_disc.txt, so this script never calls it.
#
# Plain POSIX sh (ShredOS's shell is bash 5.2 in sh mode). Read-only on the drives.
VERSION="2026-12-03.1"
MNT="${MNT:-/m}"
SYSH="${SYSH:-/sys/class/scsi_host}"     # test hooks
SYSB="${SYSB:-/sys/block}"
TEMP_WARN="${TEMP_WARN:-40}"
CMDLINE="${CMDLINE:-/proc/cmdline}"
BOOTFILE="${BOOTFILE:-/boot_device.txt}"

# Run from a copy in RAM, so the stick can be unmounted at the end.
if [ "${CC_RAM:-}" != 1 ]; then
  cp "$0" /tmp/certify-checks.sh 2>/dev/null || { echo "cannot copy myself to /tmp" >&2; exit 2; }
  CC_RAM=1 MNT="$MNT" exec sh /tmp/certify-checks.sh "$@"   # env (test hooks) carries over
fi

BOX="${1:-box}"
STAMP="$(date +%Y%m%d-%H%M%S)"
grep -q " $MNT " /proc/mounts 2>/dev/null || [ -n "${CC_TEST:-}" ] || {
  echo "the stick is not mounted at $MNT. Use:  mkdir -p /m && mount \$(cat /boot_device.txt)1 /m" >&2; exit 2; }
BOOTDEV="$(cat "$BOOTFILE" 2>/dev/null)"; BOOTDEV="${BOOTDEV##*/}"
mkdir -p "$MNT/checks"
OUT="$MNT/checks/$BOX-$STAMP.txt"; BASE="$MNT/checks/baseline.tsv"
[ -f "$BASE" ] || printf 'serial\tmodel\tr188\tr199\tfirst_seen\tbox\n' > "$BASE"
TMP="/tmp/cc.$$"; : > "$TMP.flags"

{
echo "certify-checks.sh $VERSION   $(date '+%F %T')   box: $BOX   stick: ${BOOTDEV:-?}"
echo

echo "== 1. kernel command line"
cat "$CMDLINE"
if grep -q 'ahci\.mobile_lpm_policy=1' "$CMDLINE"; then echo "   OK   ahci.mobile_lpm_policy=1"
else echo "   FAIL ahci.mobile_lpm_policy=1 missing - wrong stick or grub.cfg"; echo F >> "$TMP.flags"; fi
grep -q 'ahci\.lpm_policy=' "$CMDLINE" && echo "   NOTE ahci.lpm_policy= is not a kernel parameter (ignored)"
echo

echo "== 2. SATA link power management"
n=0; bad=0
for p in "$SYSH"/host*/link_power_management_policy; do
  [ -f "$p" ] || continue
  v="$(cat "$p")"; n=$((n + 1))
  h="${p%/link_power_management_policy}"; h="${h##*/}"
  if [ "$v" = max_performance ]; then echo "   $h  $v"; else echo "   $h  $v   <-- not max_performance"; bad=$((bad + 1)); fi
done
if [ "$bad" -eq 0 ]; then echo "   OK   all $n port(s) at max_performance"
else echo "   FAIL $bad of $n port(s) not at max_performance"; echo F >> "$TMP.flags"; fi
echo

echo "== 3. drives: 188 Command_Timeout and 199 UDMA_CRC against this stick's first sighting; 194 temperature"
printf '   %-6s %-16s %-24s %-22s %-14s %-6s %s\n' dev serial model '188 (tot/5s/7.5s)' 199 temp 'first seen'
for b in "$SYSB"/sd*; do
  d="${b##*/}"
  [ -e "$b" ] || continue
  [ "$d" = "$BOOTDEV" ] && continue
  smartctl -i -A "/dev/$d" > "$TMP.s" 2>/dev/null
  sn="$(awk -F: '/^Serial Number/ {gsub(/^[ \t]+/, "", $2); print $2; exit}' "$TMP.s")"
  [ -n "$sn" ] || continue
  md="$(awk -F: '/^Device Model/ {gsub(/^[ \t]+/, "", $2); print $2; exit}' "$TMP.s")"
  r188="$(awk '$1 == 188 {print $10; exit}' "$TMP.s")"; r188="${r188:-0}"
  r199="$(awk '$1 == 199 {print $10; exit}' "$TMP.s")"; r199="${r199:-0}"
  t194="$(awk '$1 == 194 {print $10; exit}' "$TMP.s")"
  ct="${t194:-?}C"
  case "$t194" in ''|*[!0-9]*) ;; *) [ "$t194" -gt "$TEMP_WARN" ] && { ct="${t194}C!"; echo T >> "$TMP.flags"; } ;; esac
  case "$md" in
    ST*) d188="$((r188 & 65535))/$(((r188 >> 16) & 65535))/$(((r188 >> 32) & 65535))"; t188=$((r188 & 65535)) ;;
    *)   d188="$r188"; t188="$r188" ;;
  esac
  prev="$(awk -F'\t' -v s="$sn" '$1 == s {print; exit}' "$BASE")"
  if [ -z "$prev" ]; then
    printf '%s\t%s\t%s\t%s\t%s\t%s\n' "$sn" "$md" "$r188" "$r199" "$(date '+%F %T')" "$BOX" >> "$BASE"
    first="(baseline now)"; c188="$d188"; c199="$r199"
  else
    p188="$(printf '%s' "$prev" | cut -f3)"; p199="$(printf '%s' "$prev" | cut -f4)"
    first="$(printf '%s' "$prev" | cut -f5 | cut -c1-10)"
    case "$md" in ST*) pt188=$((p188 & 65535)) ;; *) pt188="$p188" ;; esac
    c188="$d188"; [ "$t188" -gt "$pt188" ] && { c188="$d188(+$((t188 - pt188)))"; echo W >> "$TMP.flags"; }
    c199="$r199"; [ "$r199" -gt "$p199" ] && { c199="$r199(+$((r199 - p199)))"; echo W >> "$TMP.flags"; }
  fi
  printf '   %-6s %-16s %-24s %-22s %-14s %-6s %s\n' "$d" "$sn" "$(printf '%s' "$md" | cut -c1-24)" "$c188" "$c199" "$ct" "$first"
done
grep -q T "$TMP.flags" && echo "   WARN temperature above ${TEMP_WARN} C on a drive marked '!' - check the fan / BIOS curve"
grep -q W "$TMP.flags" && echo "   WARN a counter rose since this stick first saw the drive (+n above): link - cable, bay or the drive's interface"
echo

echo "== 4. on the stick"
# shellcheck disable=SC2012  # display only
ls -l "$MNT"/*.pdf "$MNT"/nwipe_log* "$MNT"/dmesg* 2>/dev/null | awk '{print "   " $5 "  " $6 " " $7 " " $8 "  " $NF}' | sed "s|$MNT/||" | tail -20
[ -n "$(ls "$MNT"/*.pdf 2>/dev/null)" ] || echo "   no PDF reports yet (nwipe writes them to the stick when a wipe finishes)"
echo
if grep -q F "$TMP.flags"; then echo "RESULT: FAIL - fix before trusting this run"
elif grep -q W "$TMP.flags"; then echo "RESULT: WARN - counters moved"
elif grep -q T "$TMP.flags"; then echo "RESULT: WARN - temperature above ${TEMP_WARN} C"
else echo "RESULT: OK"; fi
} 2>&1 | tee "$OUT"

rm -f "$TMP.flags" "$TMP.s"
sync
echo "saved: checks/${OUT##*/} on the stick"
if [ -z "${CC_TEST:-}" ]; then
  cd / && umount "$MNT" && echo "stick unmounted - ALT-F1 returns to nwipe"
fi
