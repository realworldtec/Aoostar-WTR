#!/usr/bin/env bash
# set-sata-lpm.sh - make SATA link power management (LPM) policy persistent, and optionally cap a port's link speed.
#                   TrueNAS SCALE, Proxmox VE, or Debian with GRUB.
#
# Run as root on the host that owns the SATA ports (on Proxmox that is the HOST, also when the disks are passed
# through to a VM by disk: the host's libata still runs the link).
#   ./set-sata-lpm.sh                       report: per port - ata port, PCI controller, disk, serial, LPM policy,
#                                           link speed and limit; what is stored for the next boot; diagnosis
#   ./set-sata-lpm.sh --apply               store BOTH persistence layers (below); every other kernel option is kept
#   ./set-sata-lpm.sh --apply --now         ... and switch the running ports' LPM now (no reboot needed)
#   ./set-sata-lpm.sh --apply --force-speed 3:3.0Gbps
#                                           ... and cap ata3's link at 3.0 Gb/s from boot (libata.force). Several
#                                           ports: 3:3.0Gbps,5:1.5Gbps. 'none' removes the speed caps this option
#                                           manages; other libata.force entries are always kept. A speed cap needs a
#                                           reboot: the kernel refuses to raise a lowered limit at runtime.
#   ./set-sata-lpm.sh --remove              remove both LPM layers (reboot to return the ports to their defaults)
#   POLICY=1 (default)  0 keep_firmware_settings  1 max_performance  2 medium_power  3 med_power_with_dipm
#                       4 min_power_with_partial  5 min_power
#
# Two layers, because the kernel option alone does not reach every port:
#  1. kernel command line += ahci.mobile_lpm_policy=POLICY (the real parameter; ahci.lpm_policy does not exist and
#     is removed if found). Applied by the AHCI driver at probe time. Stored in:
#       TrueNAS   kernel_extra_options (middleware; survives updates, in config backups)
#       Proxmox   systemd-boot (UEFI + ZFS root): /etc/kernel/cmdline, then proxmox-boot-tool refresh
#                 GRUB: /etc/default/grub.d/set-sata-lpm.cfg, then proxmox-boot-tool refresh (or update-grub)
#  2. a boot-time write of the policy name into /sys/class/scsi_host/host*/link_power_management_policy:
#       TrueNAS   Init/Shutdown task (COMMAND, POSTINIT, comment "set-sata-lpm")
#       Proxmox   udev rule /etc/udev/rules.d/90-set-sata-lpm.rules (every scsi_host as it appears)
# Why layer 2: kernel 6.12's ahci_update_initial_lpm_policy() returns early - without applying the module parameter
# - for ports that advertise hot-plug or eSATA (PxCMD.HPCP / ESP). Those ports stay at keep_firmware_settings. Seen
# on wtr-max2 2026-12-01. The kernel does accept a sysfs write on those ports (ata_scsi_lpm_store).
set -euo pipefail
VERSION="1.2.0"   # 1.2.0 2026-12-13: Proxmox VE / Debian (systemd-boot or GRUB, udev rule); --force-speed; ata port,
                  # PCI controller, serial and link speed in the report. 1.1.0: TrueNAS, two layers.
POLICY="${POLICY:-1}"
KEY="ahci.mobile_lpm_policy"
TAG="set-sata-lpm"
SYS="${SYS:-/sys/class/scsi_host}"    # overridable for testing
LINKS="${LINKS:-/sys/class/ata_link}" # overridable for testing
NAMES=(keep_firmware_settings max_performance medium_power med_power_with_dipm min_power_with_partial min_power)
GRUB_DROPIN="/etc/default/grub.d/set-sata-lpm.cfg"
UDEV_RULE="/etc/udev/rules.d/90-set-sata-lpm.rules"

APPLY=0; NOW=0; REMOVE=0; SPEED=""
while (( $# )); do
  case "$1" in
    --apply) APPLY=1 ;;
    --now) NOW=1 ;;
    --remove) REMOVE=1 ;;
    --force-speed) SPEED="${2:-}"; [[ -n "$SPEED" ]] || { echo "--force-speed needs a value, e.g. 3:3.0Gbps or none" >&2; exit 2; }; shift ;;
    -h|--help) sed -n '2,32p' "$0"; exit 0 ;;
    *) echo "unknown option: $1 (--apply --now --remove --force-speed SPEC)" >&2; exit 2 ;;
  esac; shift
done
[[ "$POLICY" =~ ^[0-5]$ ]] || { echo "POLICY must be 0-5" >&2; exit 2; }
SPEC_RE='^[0-9]+(\.[0-9]+)?:(1\.5|3\.0)Gbps(,[0-9]+(\.[0-9]+)?:(1\.5|3\.0)Gbps)*$'
[[ -z "$SPEED" || "$SPEED" == none || "$SPEED" =~ $SPEC_RE ]] || { echo "--force-speed: '$SPEED' - expected PORT:1.5Gbps|3.0Gbps[,...] or none" >&2; exit 2; }
((EUID == 0)) || { echo "run as root (sudo -i)" >&2; exit 1; }
WANT="${NAMES[$POLICY]}"

# --- platform ----------------------------------------------------------------------------------------------------
if command -v midclt >/dev/null; then PLAT=truenas; BOOT=middleware
elif [[ -d /etc/pve ]] || command -v proxmox-boot-tool >/dev/null; then PLAT=proxmox
elif command -v update-grub >/dev/null; then PLAT=debian
else echo "not TrueNAS, Proxmox VE or Debian with GRUB - nothing here knows how to store a kernel option" >&2; exit 1; fi
if [[ "$PLAT" != truenas ]]; then if [[ -f /etc/kernel/cmdline ]]; then BOOT=systemd-boot; else BOOT=grub; fi; fi
# TrueNAS boot-time command (runs under sh at POSTINIT). Ports without LPM support refuse the write; ignored.
CMD="sh -c 'for p in /sys/class/scsi_host/host*/link_power_management_policy; do echo $WANT > \"\$p\" 2>/dev/null || true; done'"
RULE="# set-sata-lpm.sh $VERSION - SATA link power management policy at boot (layer 2). Remove with: set-sata-lpm.sh --remove
ACTION==\"add\", SUBSYSTEM==\"scsi_host\", KERNEL==\"host*\", TEST==\"link_power_management_policy\", ATTR{link_power_management_policy}=\"$WANT\""

MODE=REPORT
if ((APPLY)); then MODE="APPLY $WANT"; ((NOW)) && MODE+=" + now"; [[ -n "$SPEED" ]] && MODE+=" + speed $SPEED"; fi
((REMOVE)) && MODE=REMOVE
echo "set-sata-lpm.sh $VERSION  $(date '+%F %T')  host: $(hostname)  kernel: $(uname -r)  platform: $PLAT ($BOOT)  mode: $MODE"

# --- stored kernel options (layer 1) -----------------------------------------------------------------------------
get_opts() {
  case "$BOOT" in
    middleware)   midclt call system.advanced.config | python3 -c 'import json,sys; print(json.load(sys.stdin).get("kernel_extra_options") or "")' ;;
    systemd-boot) tr -s ' \t\n' ' ' </etc/kernel/cmdline | sed 's/^ //; s/ $//' ;;
    grub)         [[ -f "$GRUB_DROPIN" ]] && sed -n 's/^GRUB_CMDLINE_LINUX_DEFAULT="\$GRUB_CMDLINE_LINUX_DEFAULT \(.*\)"$/\1/p' "$GRUB_DROPIN" || true ;;
  esac
}
set_opts() {
  case "$BOOT" in
    middleware)   midclt call system.advanced.update "$(python3 -c 'import json,sys; print(json.dumps({"kernel_extra_options": sys.argv[1]}))' "$1")" >/dev/null ;;
    systemd-boot) printf '%s\n' "$1" > /etc/kernel/cmdline ;;
    grub)         if [[ -z "$1" ]]; then rm -f "$GRUB_DROPIN"
                  else mkdir -p "${GRUB_DROPIN%/*}"
                       printf '# set-sata-lpm.sh - managed; remove with set-sata-lpm.sh --remove\nGRUB_CMDLINE_LINUX_DEFAULT="$GRUB_CMDLINE_LINUX_DEFAULT %s"\n' "$1" > "$GRUB_DROPIN"; fi ;;
  esac
}
refresh_boot() {  # make the stored command line the one the next boot uses
  case "$BOOT" in
    middleware) return 0 ;;
    *) if command -v proxmox-boot-tool >/dev/null && proxmox-boot-tool status >/dev/null 2>&1; then
         proxmox-boot-tool refresh >/dev/null && echo "DONE  proxmox-boot-tool refresh (boot entries rewritten)"
       elif [[ "$BOOT" == grub ]]; then update-grub >/dev/null 2>&1 && echo "DONE  update-grub"
       else echo "WARN  /etc/kernel/cmdline changed but no proxmox-boot-tool to apply it - run your boot loader's update"; fi ;;
  esac
}
# new option string from the current one: LPM key replaced (or removed), speed caps replaced if --force-speed given
compose() {
  local cur="$1" t out=() v e keep
  for t in $cur; do
    case "$t" in
      "$KEY"=*|ahci.lpm_policy=*) ;;
      libata.force=*)
        if [[ -n "$SPEED" ]]; then
          keep=""; v="${t#libata.force=}"
          IFS=',' read -r -a parts <<<"$v"
          for e in "${parts[@]}"; do [[ "$e" == *Gbps ]] || keep+="${keep:+,}$e"; done
          [[ -n "$keep" ]] && out+=("libata.force=$keep")
        else out+=("$t"); fi ;;
      *) out+=("$t") ;;
    esac
  done
  ((REMOVE)) || out+=("$KEY=$POLICY")
  if [[ -n "$SPEED" && "$SPEED" != none ]]; then
    # merge with a kept non-speed libata.force entry, if any
    local i merged=0
    for i in "${!out[@]}"; do
      if [[ "${out[$i]}" == libata.force=* ]]; then out[$i]="${out[$i]},$SPEED"; merged=1; fi
    done
    ((merged)) || out+=("libata.force=$SPEED")
  fi
  echo "${out[*]-}"
}

# --- layer 2 status ----------------------------------------------------------------------------------------------
task_query() { # TrueNAS: id<TAB>when<TAB>enabled<TAB>command for each task tagged $TAG
  midclt call initshutdownscript.query "[[\"comment\", \"=\", \"$TAG\"]]" |
    python3 -c 'import json,sys
for t in json.load(sys.stdin): print("%s\t%s\t%s\t%s" % (t["id"], t["when"], t["enabled"], t.get("command") or ""))'
}
task_payload() {
  python3 -c 'import json,sys; print(json.dumps({"type": "COMMAND", "command": sys.argv[1], "when": "POSTINIT",
  "enabled": True, "timeout": 10, "comment": sys.argv[2]}))' "$CMD" "$TAG"
}
layer2_line() {
  if [[ "$PLAT" == truenas ]]; then
    local tq; tq="$(task_query)"
    if [[ -n "$tq" ]]; then while IFS=$'\t' read -r id when en _; do echo "boot task:              id $id, $when, enabled=$en"; done <<<"$tq"
    else echo "boot task:              none"; fi
  else
    if [[ -f "$UDEV_RULE" ]]; then
      if [[ "$(cat "$UDEV_RULE")" == "$RULE" ]]; then echo "udev rule:              $UDEV_RULE ($WANT)"
      else echo "udev rule:              $UDEV_RULE (different content - --apply rewrites it)"; fi
    else echo "udev rule:              none"; fi
  fi
}

# --- report ------------------------------------------------------------------------------------------------------
report() {
  echo; echo "SATA ports with a disk (runtime):"
  printf '  %-7s %-6s %-16s %-5s %-24s %-24s %-10s %s\n' host ata "controller:port" disk serial "LPM policy" "link" "limit"
  local h n ata pci pno d disks ser pol spd lim real
  PORTS_WITH_DISKS=0; PORTS_OFF_TARGET=0
  for h in "$SYS"/host*; do
    [[ -f "$h/link_power_management_policy" ]] || continue
    n="${h##*/}"; disks=""
    for d in "$h"/device/target*/*/block/*; do [[ -e "$d" ]] && disks+="${d##*/} "; done
    [[ -n "$disks" ]] || continue
    real="$(readlink -f "$h/device" 2>/dev/null || true)"            # .../0000:05:00.1/ata3/host2
    ata="$(basename "$(dirname "$real")")"; [[ "$ata" == ata* ]] || ata="?"
    pci="$(basename "$(dirname "$(dirname "$real")")")"
    pno="$(cat "/sys/class/ata_port/$ata/port_no" 2>/dev/null || echo '?')"
    d="${disks%% *}"; ser="$(lsblk -dno SERIAL "/dev/$d" 2>/dev/null | head -1 || true)"
    pol="$(cat "$h/link_power_management_policy")"
    spd="$(cat "$LINKS/link${ata#ata}/sata_spd" 2>/dev/null || echo '?')"
    lim="$(cat "$LINKS/link${ata#ata}/sata_spd_limit" 2>/dev/null || echo '?')"
    PORTS_WITH_DISKS=$((PORTS_WITH_DISKS + 1))
    [[ "$pol" == "$WANT" ]] || PORTS_OFF_TARGET=$((PORTS_OFF_TARGET + 1))
    printf '  %-7s %-6s %-16s %-5s %-24s %-24s %-10s %s\n' "$n" "$ata" "${pci#0000:}:$pno" "${disks% }" "${ser:-?}" "$pol" "$spd" "$lim"
  done
  echo "  libata.force wants the number after 'ata' (ata3 -> 3:3.0Gbps). Bays: match the serials to the bays by hand."
  echo "stored for next boot:   '$(get_opts)'"
  echo "running cmdline:        $(tr ' ' '\n' </proc/cmdline | grep -E '^(ahci\.(mobile_)?lpm_policy|libata\.force)=' | tr '\n' ' ' || true)"
  layer2_line
  echo
  if ((PORTS_WITH_DISKS == 0)); then
    echo "NOTE  no SATA port with a disk found"
  elif ((PORTS_OFF_TARGET == 0)); then
    echo "OK    all $PORTS_WITH_DISKS port(s) with disks are at $WANT"
  elif grep -qE "(^| )$KEY=$POLICY( |$)" /proc/cmdline; then
    echo "WARN  $PORTS_OFF_TARGET of $PORTS_WITH_DISKS port(s) with disks are NOT at $WANT although $KEY=$POLICY is on the"
    echo "      cmdline: those ports advertise hot-plug/eSATA and the kernel skips them at probe time."
    echo "      Layer 2 covers them: --apply creates it, --now fixes the running system without a reboot."
  else
    echo "INFO  $PORTS_OFF_TARGET of $PORTS_WITH_DISKS port(s) with disks are not at $WANT"
  fi
}

report
((APPLY || REMOVE)) || { echo; echo "Report only. --apply stores $WANT (kernel option + layer 2); --now switches the running ports too; --force-speed caps a port."; exit 0; }

# --- layer 1 -----------------------------------------------------------------------------------------------------
echo
cur="$(get_opts)"; new="$(compose "$cur")"
if [[ "$new" == "$cur" ]]; then
  echo "OK    stored kernel options already '$cur'"
else
  echo "set stored kernel options: '$cur'"
  echo "                       ->  '$new'"
  set_opts "$new"
  [[ "$(get_opts)" == "$new" ]] || { echo "FAIL  stored kernel options read back differ"; exit 1; }
  echo "DONE  read back OK"
  refresh_boot
  CHANGED_BOOT=1
fi

# --- layer 2 -----------------------------------------------------------------------------------------------------
if [[ "$PLAT" == truenas ]]; then
  tq="$(task_query)"
  if ((REMOVE)); then
    if [[ -z "$tq" ]]; then echo "OK    no boot task to remove"; else
      while IFS=$'\t' read -r id _; do midclt call initshutdownscript.delete "$id" >/dev/null; echo "DONE  boot task id $id deleted"; done <<<"$tq"
    fi
  else
    if [[ -z "$tq" ]]; then
      midclt call initshutdownscript.create "$(task_payload)" >/dev/null; echo "DONE  boot task created (POSTINIT, comment '$TAG')"
    else
      first=1
      while IFS=$'\t' read -r id when en cmd; do
        if ((first == 0)); then midclt call initshutdownscript.delete "$id" >/dev/null; echo "DONE  duplicate boot task id $id deleted"; continue; fi
        first=0
        if [[ "$when" == POSTINIT && "$en" == True && "$cmd" == "$CMD" ]]; then echo "OK    boot task id $id already correct"
        else midclt call initshutdownscript.update "$id" "$(task_payload)" >/dev/null; echo "DONE  boot task id $id updated"; fi
      done <<<"$tq"
    fi
    [[ "$(task_query | cut -f4 | head -1)" == "$CMD" ]] || { echo "FAIL  boot task read back differs"; exit 1; }
  fi
else
  if ((REMOVE)); then
    if [[ -f "$UDEV_RULE" ]]; then rm -f "$UDEV_RULE"; udevadm control --reload-rules 2>/dev/null || true; echo "DONE  udev rule removed"
    else echo "OK    no udev rule to remove"; fi
  elif [[ -f "$UDEV_RULE" && "$(cat "$UDEV_RULE")" == "$RULE" ]]; then echo "OK    udev rule already correct ($UDEV_RULE)"
  else
    printf '%s\n' "$RULE" > "$UDEV_RULE"; udevadm control --reload-rules 2>/dev/null || true
    [[ "$(cat "$UDEV_RULE")" == "$RULE" ]] || { echo "FAIL  udev rule read back differs"; exit 1; }
    echo "DONE  udev rule written: $UDEV_RULE"
  fi
fi

# --- running system ----------------------------------------------------------------------------------------------
if ((APPLY && NOW)); then
  echo; echo "switching running ports to $WANT:"
  for h in "$SYS"/host*; do
    [[ -f "$h/link_power_management_policy" ]] || continue
    echo "$WANT" > "$h/link_power_management_policy" 2>/dev/null ||
      echo "  ${h##*/}: not changeable (port without LPM support) - left as $(cat "$h/link_power_management_policy")"
  done
  sleep 1; report
fi

echo
if ((REMOVE)); then
  echo "Removed. Reboot to return the ports to their defaults."
else
  echo "Stored.${CHANGED_BOOT:+ The kernel options take effect at the next boot.} After a reboot run this script again:"
  echo "expect 'OK    all N port(s) with disks are at $WANT'${SPEED:+, and the capped port(s) showing the new link limit}."
fi
