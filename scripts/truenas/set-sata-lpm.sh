#!/usr/bin/env bash
# set-sata-lpm.sh - make SATA link power management (LPM) policy persistent on TrueNAS SCALE.
#
# Run as root on the TrueNAS host (sudo -i first).
#   ./set-sata-lpm.sh                 report: policy per SATA port + disks, kernel option, boot task, diagnosis
#   ./set-sata-lpm.sh --apply         store BOTH persistence layers (below); every other kernel option is kept
#   ./set-sata-lpm.sh --apply --now   ... and switch the running ports now (no reboot needed)
#   ./set-sata-lpm.sh --remove        remove both layers (reboot to return the ports to their defaults)
#   POLICY=1 (default)  0 keep_firmware_settings  1 max_performance  2 medium_power  3 med_power_with_dipm
#                       4 min_power_with_partial  5 min_power
#
# Two layers, because the kernel option alone does not reach every port:
#  1. kernel_extra_options += ahci.mobile_lpm_policy=POLICY (the real parameter; ahci.lpm_policy does not exist and
#     is removed if found). Applied by the AHCI driver at probe time.
#  2. a TrueNAS Init/Shutdown task (COMMAND, POSTINIT, comment "set-sata-lpm") that writes the policy name into
#     /sys/class/scsi_host/host*/link_power_management_policy at every boot.
# Why layer 2: TrueNAS 25.10 runs kernel 6.12, whose ahci_update_initial_lpm_policy() returns early - without
# applying the module parameter - for ports that advertise hot-plug or eSATA (PxCMD.HPCP / ESP: "external port,
# not enabling LPM"). Those ports stay at keep_firmware_settings. Seen on wtr-max2 2026-12-01: option on the
# cmdline after a cold boot, all ports still keep_firmware_settings. The kernel does accept a sysfs write on those
# ports (ata_scsi_lpm_store), which is what layer 2 does.
# Both layers live in the TrueNAS config database: they survive reboots and updates and are in config backups.
set -euo pipefail
VERSION="1.1.0"
POLICY="${POLICY:-1}"
KEY="ahci.mobile_lpm_policy"
TAG="set-sata-lpm"
SYS="${SYS:-/sys/class/scsi_host}"   # overridable for testing
NAMES=(keep_firmware_settings max_performance medium_power med_power_with_dipm min_power_with_partial min_power)

APPLY=0; NOW=0; REMOVE=0
for a in "$@"; do
  case "$a" in
    --apply) APPLY=1 ;;
    --now) NOW=1 ;;
    --remove) REMOVE=1 ;;
    -h|--help) sed -n '2,24p' "$0"; exit 0 ;;
    *) echo "unknown option: $a (options start with two dashes: --apply --now --remove)" >&2; exit 2 ;;
  esac
done
[[ "$POLICY" =~ ^[0-5]$ ]] || { echo "POLICY must be 0-5" >&2; exit 2; }
((EUID == 0)) || { echo "run as root (sudo -i)" >&2; exit 1; }
command -v midclt >/dev/null || { echo "midclt not found - this is for TrueNAS SCALE" >&2; exit 1; }
WANT="${NAMES[$POLICY]}"
# The boot-time command (runs under sh at POSTINIT). Ports without LPM support refuse the write; ignore those.
CMD="sh -c 'for p in /sys/class/scsi_host/host*/link_power_management_policy; do echo $WANT > \"\$p\" 2>/dev/null || true; done'"

MODE=REPORT
if ((APPLY)); then MODE="APPLY $WANT (kernel option + boot task)"; if ((NOW)); then MODE+=" + now"; fi; fi
if ((REMOVE)); then MODE=REMOVE; fi
echo "set-sata-lpm.sh $VERSION  $(date '+%F %T')  host: $(hostname)  kernel: $(uname -r)  mode: $MODE"

# --- middleware helpers (JSON via python3, which TrueNAS ships) ---------------------------------------------
get_opts() { midclt call system.advanced.config | python3 -c 'import json,sys; print(json.load(sys.stdin).get("kernel_extra_options") or "")'; }
set_opts() {
  local js; js="$(python3 -c 'import json,sys; print(json.dumps({"kernel_extra_options": sys.argv[1]}))' "$1")"
  midclt call system.advanced.update "$js" >/dev/null
}
strip_keys() {
  local t out=()
  for t in $1; do case "$t" in "$KEY"=*|ahci.lpm_policy=*) ;; *) out+=("$t") ;; esac; done
  echo "${out[*]-}"
}
task_query() { # prints: id<TAB>when<TAB>enabled<TAB>command for each task tagged $TAG
  midclt call initshutdownscript.query "[[\"comment\", \"=\", \"$TAG\"]]" |
    python3 -c 'import json,sys
for t in json.load(sys.stdin): print("%s\t%s\t%s\t%s" % (t["id"], t["when"], t["enabled"], t.get("command") or ""))'
}
task_payload() {
  python3 -c 'import json,sys; print(json.dumps({"type": "COMMAND", "command": sys.argv[1], "when": "POSTINIT",
  "enabled": True, "timeout": 10, "comment": sys.argv[2]}))' "$CMD" "$TAG"
}

report() {
  echo; echo "SATA ports (runtime):"
  local h n disks d pol
  PORTS_WITH_DISKS=0; PORTS_OFF_TARGET=0
  for h in "$SYS"/host*; do
    [[ -f "$h/link_power_management_policy" ]] || continue
    n="${h##*/}"; disks=""
    for d in "$h"/device/target*/*/block/*; do [[ -e "$d" ]] && disks+="${d##*/} "; done
    pol="$(cat "$h/link_power_management_policy")"
    if [[ -n "$disks" ]]; then
      PORTS_WITH_DISKS=$((PORTS_WITH_DISKS + 1))
      [[ "$pol" == "$WANT" ]] || PORTS_OFF_TARGET=$((PORTS_OFF_TARGET + 1))
      printf '  %-7s %-24s %s\n' "$n" "$pol" "$disks"
    fi
  done
  echo "  (ports without disks not listed)"
  echo "kernel_extra_options: '$(get_opts)'"
  echo "running cmdline LPM:  $(tr ' ' '\n' </proc/cmdline | grep -E '^ahci\.(mobile_)?lpm_policy=' | tr '\n' ' ' || true)"
  local tq; tq="$(task_query)"
  if [[ -n "$tq" ]]; then
    while IFS=$'\t' read -r id when en _; do echo "boot task:            id $id, $when, enabled=$en"; done <<<"$tq"
  else
    echo "boot task:            none"
  fi
  echo
  if ((PORTS_WITH_DISKS == 0)); then
    echo "NOTE  no SATA port with a disk found"
  elif ((PORTS_OFF_TARGET == 0)); then
    echo "OK    all $PORTS_WITH_DISKS port(s) with disks are at $WANT"
  elif grep -qE "(^| )$KEY=$POLICY( |$)" /proc/cmdline; then
    echo "WARN  $PORTS_OFF_TARGET of $PORTS_WITH_DISKS port(s) with disks are NOT at $WANT although $KEY=$POLICY is on the"
    echo "      cmdline: those ports advertise hot-plug/eSATA and kernel $(uname -r | cut -d. -f1-2) skips them at probe time."
    echo "      The boot task covers them: --apply creates it, --now fixes the running system without a reboot."
  else
    echo "INFO  $PORTS_OFF_TARGET of $PORTS_WITH_DISKS port(s) with disks are not at $WANT"
  fi
}

report
((APPLY || REMOVE)) || { echo; echo "Report only. --apply stores $WANT (kernel option + boot task); add --now to switch the running ports too."; exit 0; }

# --- layer 1: kernel option ---------------------------------------------------------------------------------
echo
cur="$(get_opts)"
if ((REMOVE)); then new="$(strip_keys "$cur")"; else base="$(strip_keys "$cur")"; new="${base:+$base }$KEY=$POLICY"; fi
if [[ "$new" == "$cur" ]]; then
  echo "OK    kernel_extra_options already '$cur'"
else
  echo "set kernel_extra_options: '$cur'  ->  '$new'"
  set_opts "$new"
  [[ "$(get_opts)" == "$new" ]] || { echo "FAIL  kernel_extra_options read back differs"; exit 1; }
  echo "DONE  kernel option read back OK"
fi

# --- layer 2: boot task -------------------------------------------------------------------------------------
tq="$(task_query)"
if ((REMOVE)); then
  if [[ -z "$tq" ]]; then echo "OK    no boot task to remove"; else
    while IFS=$'\t' read -r id _; do midclt call initshutdownscript.delete "$id" >/dev/null; echo "DONE  boot task id $id deleted"; done <<<"$tq"
  fi
else
  if [[ -z "$tq" ]]; then
    midclt call initshutdownscript.create "$(task_payload)" >/dev/null
    echo "DONE  boot task created (POSTINIT, comment '$TAG')"
  else
    first=1
    while IFS=$'\t' read -r id when en cmd; do
      if ((first == 0)); then midclt call initshutdownscript.delete "$id" >/dev/null; echo "DONE  duplicate boot task id $id deleted"; continue; fi
      first=0
      if [[ "$when" == POSTINIT && "$en" == True && "$cmd" == "$CMD" ]]; then echo "OK    boot task id $id already correct"
      else midclt call initshutdownscript.update "$id" "$(task_payload)" >/dev/null; echo "DONE  boot task id $id updated"; fi
    done <<<"$tq"
  fi
  tq="$(task_query)"
  [[ "$(cut -f4 <<<"$tq" | head -1)" == "$CMD" ]] || { echo "FAIL  boot task read back differs"; exit 1; }
  echo "      runs at boot: $CMD"
fi

# --- running system ---------------------------------------------------------------------------------------
if ((APPLY && NOW)); then
  echo; echo "switching running ports to $WANT:"
  for h in "$SYS"/host*; do
    [[ -f "$h/link_power_management_policy" ]] || continue
    if echo "$WANT" > "$h/link_power_management_policy" 2>/dev/null; then :; else
      echo "  ${h##*/}: not changeable (port without LPM support) - left as $(cat "$h/link_power_management_policy")"; fi
  done
  sleep 1; report
fi

echo
if ((REMOVE)); then
  echo "Removed. Reboot to return the ports to their defaults."
else
  echo "Stored. After the next boot run this script again: expect 'OK    all N port(s) with disks are at $WANT'."
fi
