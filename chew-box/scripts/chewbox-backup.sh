#!/bin/bash
# =====================================================================
# Chew Box: backup of the Modulus box
#
#   bash chewbox-backup.sh check           what would be saved, how big, where; writes nothing
#   bash chewbox-backup.sh settings        the database, the settings and the box's own programs
#   bash chewbox-backup.sh system          the same, plus every file of the system disk (uses sudo)
#   bash chewbox-backup.sh media           films, shows, recordings, music and photos, copied to a
#                                          USB drive; run it again later and it copies only what is new
#   bash chewbox-backup.sh verify FOLDER   checks a backup: checksums, or the USB copy against the box
#
# settings and system write a new folder in /home/mythtv/storage/ChewBoxBackups (the storage disk,
# not the system disk), or in the folder named after the word. media finds the USB drive itself
# (or takes a folder), makes a settings backup first and copies that too.
#
# It reads the box at idle priority and writes only inside the backup folder: it deletes nothing,
# stops nothing and changes no setting (media opens the USB drive and closes it after). The backup
# holds the streaming apps' sign-ins and the box's settings: keep it private.
# =====================================================================
BKVERSION=1.0.0
umask 077
H=${CHEWBOX_BK_HOME:-/home/mythtv}
OPT=${CHEWBOX_BK_OPT:-/opt/System}
ETC=${CHEWBOX_BK_ETC:-/etc}
ROOT=${CHEWBOX_BK_ROOT:-/}
BYID=${CHEWBOX_BK_BYID:-/dev/disk/by-id}
USBMNT=${CHEWBOX_BK_USBMNT:-/media/chewbox-usb}
SWAPS=${CHEWBOX_BK_SWAPS:-/proc/swaps}
LOCK=${CHEWBOX_BK_LOCK:-/tmp/chewbox-backup.$(id -u).lock}
SELF="$(cd "$(dirname "$0")" && pwd)/$(basename "$0")"

say(){ printf '%s\n' "$*"; }
# a value from the box's settings files, read (never run): storagef="/home/mythtv/storage"
cfgval(){
  sed -n "s/^$1=//p" "$H/.scripts.cfg" "$ETC/scripts.cfg" 2>/dev/null | head -1 |
    sed -e 's/^"\([^"]*\)".*/\1/' -e "s/^'\([^']*\)'.*/\1/" -e 's/[[:space:]]#.*$//' -e 's/[[:space:]]*$//'
}
STORE=${CHEWBOX_BK_STORAGE:-$(cfgval storagef)}
STORE=${STORE:-$H/storage}
STORE=${STORE%/}
DEFDEST="$STORE/ChewBoxBackups"

GZ=gzip; command -v pigz >/dev/null 2>&1 && GZ=pigz
LOWP=(nice -n 10); command -v ionice >/dev/null 2>&1 && LOWP+=(ionice -c3)
TAROPT=(--one-file-system --ignore-failed-read --warning=no-file-changed --warning=no-file-ignored --warning=no-file-removed)
# browser and app caches: rebuilt by themselves, often large
CACHE_EXC=(--exclude=Cache "--exclude=Code Cache" --exclude=GPUCache --exclude=ShaderCache --exclude=GrShaderCache
  --exclude=GraphiteDawnCache --exclude=DawnCache --exclude=DawnGraphiteCache --exclude=DawnWebGPUCache
  --exclude=component_crx_cache --exclude=CacheStorage --exclude=ScriptCache)
# the home folder without media and caches (the box's own settings save leaves out the same kind of things)
HOME_EXC=(--exclude=./storage --exclude=./.cache --exclude=./.thumbnails --exclude=./.local/share/Trash
  "--exclude=./.xsession-errors*" --exclude=./Downloads --exclude=./Movies --exclude=./Music --exclude=./Videos
  --exclude=./Photos --exclude=./mp4 --exclude=./tmp --exclude=./tmp2 --exclude=./mnt
  --exclude=./.mythtv/tmp "--exclude=./.mythtv/Cache-*" --exclude=./.mythtv/osdcache --exclude=./.mythtv/remotecache
  --exclude=./.mythtv/themecache --exclude=./.mythtv/thumbcache "${CACHE_EXC[@]}")
# the media copy leaves out the database's live files (the settings backup has the database), the
# live-TV buffer (the box clears it by itself) and the trash
MEDIA_EXC=(--exclude=/Db/ --exclude=/LiveTV/ --exclude=/lost+found/ "--exclude=/.Trash-*/")

hk(){ awk -v k="${1:-0}" 'BEGIN{ if (k >= 1048576) printf "%.1f GB", k/1048576; else if (k >= 1024) printf "%.0f MB", k/1024; else printf "%d KB", k }'; }
free_kb(){ df -Pk "$1" 2>/dev/null | awk 'NR==2{print $4}'; }
fs_of(){ df -P "$1" 2>/dev/null | awk 'NR==2{print $NF}'; }          # the mount point a folder is on
fstype_of(){ findmnt -no FSTYPE --target "$1" 2>/dev/null | head -1; }
size_kb(){ local o; o=$(du -sk "$1" 2>/dev/null) || return 0; echo "${o%%[[:space:]]*}"; }   # empty when not all readable
# the KB a folder holds, without what the excludes leave out
dukb(){ local d=$1; shift; (cd "$d" 2>/dev/null && timeout 300 "${LOWP[@]}" du -sk --one-file-system "$@" . 2>/dev/null | tail -1 | cut -f1); }
exists_dir(){ local p=$1; while [ ! -d "$p" ]; do p=$(dirname "$p"); done; echo "$p"; }
boxip(){ hostname -I 2>/dev/null | awk '{print $1}'; }
downloads(){ [ -d "$H/Downloads" ] && [ ! -L "$H/Downloads" ]; }   # a link (into storage) is not copied twice
can_sudo(){ sudo -n true 2>/dev/null; }
get_sudo(){
  can_sudo && return 0
  [ -t 0 ] || return 1
  say "  sudo asks for the mythtv password:"
  sudo -v
}
lock(){
  exec 9>"$LOCK" || { say "STOP: cannot open the lock file $LOCK."; exit 1; }
  flock -n 9 || { say "STOP: another backup is running. Wait for it to finish."; exit 1; }
}

# ---------------------------------------------------------------- settings and system backups
BAD=(); W=""; FINAL=""
note(){ [ -n "$W" ] && printf '%s\n' "$*" >>"$W/notes.txt"; }
bad(){ BAD+=("$1: $2"); note "FAILED $1: $2"; say "  $1: FAILED: $2"; }
good(){ say "  $1: $(hk "$(size_kb "$W/$2")") ok${3:+ ($3)}"; }
label(){ case "$1" in home-settings) echo "home settings";; box-programs) echo "box programs ($OPT)";; etc) echo "system settings ($ETC)";;
  system-disk) echo "system disk files";; system-*) echo "partition ${1#system-} files";; *) echo "$1";; esac; }

# tarpart NAME FOLDER [tar options...]: FOLDER's files into NAME.tar.gz; [sudo] in front runs tar as root
tarpart(){
  local pre=() name=$1 src=$2; shift 2
  [ "$name" = sudo ] && { pre=(sudo); name=$src; src=$1; shift; }
  local f="$W/$name.tar.gz" err="$W/.$name.err" rc lb skip shrank other said=""
  lb=$(label "$name")
  [ -d "$src" ] || { bad "$lb" "$src is not there"; return 1; }
  "${pre[@]}" "${LOWP[@]}" tar -C "$src" "${TAROPT[@]}" -cf - "$@" . 2>"$err" | "${LOWP[@]}" $GZ >"$f"
  rc=("${PIPESTATUS[@]}")
  if [ "${rc[1]}" != 0 ]; then bad "$lb" "could not write $f (is the disk full?)"; return 1; fi
  if grep -q '^sudo:' "$err"; then bad "$lb" "$(grep -m1 '^sudo:' "$err")"; return 1; fi
  case "${rc[0]}" in
    0|1) ;;      # 1: a file changed while it was read (a live box)
    *) bad "$lb" "tar stopped (code ${rc[0]}): $(grep -v 'Warning: Cannot' "$err" | tail -2 | tr '\n' ' ')"; return 1;;
  esac
  # --ignore-failed-read turns a disk read error into a warning and stores zeros: that is a failure
  if grep -q 'Read error' "$err"; then
    note "$name: the disk could not read these (it may be failing):"; grep 'Read error' "$err" | sed 's/^/    /' >>"$W/notes.txt"
    bad "$lb" "the disk could not read $(grep -c 'Read error' "$err") file(s) (it may be failing): $(grep -m1 'Read error' "$err" | sed 's/^tar: //')"
    return 1
  fi
  if [ -z "$($GZ -dc "$f" 2>/dev/null | tar -tf - 2>/dev/null | grep -v '^\./$' | head -1)" ]; then
    bad "$lb" "it holds no files ($src)"; return 1
  fi
  skip=$(grep -c 'Warning: Cannot' "$err"); shrank=$(grep -c 'File shrank' "$err")
  other=$(grep -v 'Warning: Cannot\|File shrank' "$err" | grep -c .)
  if [ "$skip" -gt 0 ]; then
    note "$name: $skip files or folders that this user may not read are not in it:"
    grep 'Warning: Cannot' "$err" | sed 's/^/    /' >>"$W/notes.txt"
    said="$skip unreadable left out"
  fi
  if [ "$shrank" -gt 0 ]; then
    note "$name: $shrank files got shorter while being read (written to at that moment); their copies end in zeros:"
    grep 'File shrank' "$err" | sed 's/^/    /' >>"$W/notes.txt"
    said="${said:+$said, }$shrank changed while read"
  fi
  if [ "$other" -gt 0 ]; then
    note "$name: tar also said:"; grep -v 'Warning: Cannot\|File shrank' "$err" | sed 's/^/    /' >>"$W/notes.txt"
  fi
  good "$lb" "$name.tar.gz" "${said:+$said, see notes.txt}"
  rm -f "$err"
}

part_db(){
  local f="$W/database-mythconverg.sql.gz" err="$W/.db.err" rc last
  if [ ! -x "$OPT/bin/Mysqldump" ]; then bad database "the box's database tool $OPT/bin/Mysqldump is not there"; return 1; fi
  # the box's own way (its dbsnapshot): one consistent snapshot, the database keeps running
  "${LOWP[@]}" "$OPT/bin/Mysqldump" mythconverg --single-transaction 2>"$err" | "${LOWP[@]}" $GZ >"$f"
  rc=("${PIPESTATUS[@]}")
  last=$($GZ -dc "$f" 2>/dev/null | tail -n 1)
  if [ "${rc[0]}" = 0 ] && [ "${rc[1]}" = 0 ] && case "$last" in *"Dump completed"*) true;; *) false;; esac; then
    good database database-mythconverg.sql.gz
    rm -f "$err"; return 0
  fi
  [ "${rc[1]}" != 0 ] && { bad database "could not write $f (is the disk full?)"; return 1; }
  bad database "the dump did not finish: $(grep -iv 'password on the command line' "$err" | tail -2 | tr '\n' ' ')"
  rm -f "$err"; return 1
}

part_info(){
  local f="$W/info.txt"
  {
    echo "Chew Box backup $BKVERSION, $MODE, made $(date)"
    echo "box: $(hostname 2>/dev/null) $(cfgval sysmodel) $(cfgval swmodel)"
    echo "os: $(sed -n 's/^PRETTY_NAME=//p' "$ETC/os-release" 2>/dev/null | tr -d '"') / kernel $(uname -r)"
    echo "Chew Box: $(grep -m1 '^VERSION=' "$H/chewbox/bin/chewbox-ctl.sh" 2>/dev/null)   storage folder: $STORE"
    echo; echo "== disks"; lsblk -o NAME,SIZE,TYPE,FSTYPE,LABEL,UUID,MOUNTPOINT 2>/dev/null
    echo; df -h 2>/dev/null
    echo; echo "== mythtv crontab"; crontab -l 2>&1
    echo; echo "== services started at boot"; timeout 20 systemctl list-unit-files --state=enabled --no-pager 2>/dev/null
    echo; echo "== network"; ip -br addr 2>/dev/null; ip route 2>/dev/null
    echo; echo "== home folder (sizes; media and caches are not in the settings backup)"
    (cd "$H" && timeout 120 "${LOWP[@]}" du -sh --one-file-system -- * .[!.]* 2>/dev/null | sort -h | tail -40)
    echo; echo "== storage folder (sizes)"
    (cd "$STORE" && timeout 300 "${LOWP[@]}" du -sh --one-file-system -- * 2>/dev/null | sort -h)
    echo; echo "== /opt"; ls -la "$(dirname "$OPT")" 2>/dev/null
  } >"$f" 2>&1
  dpkg-query -W -f '${Package}\t${Version}\n' >"$W/packages.txt" 2>/dev/null || echo "(no dpkg)" >"$W/packages.txt"
  good "box details" info.txt "versions, disks, crontab, programs installed"
}

part_medialist(){
  local f="$W/media-list.txt.gz" n
  { printf 'type\tbytes\tchanged\tpath (in %s)\tlink to\n' "$STORE"
    "${LOWP[@]}" find "$STORE" -xdev \( -path "$STORE/Db" -o -path "$STORE/lost+found" \) -prune -o -mindepth 1 \
      -printf '%y\t%s\t%TY-%Tm-%Td %TH:%TM\t%P\t%l\n' 2>/dev/null
  } | "${LOWP[@]}" $GZ >"$f" || { bad "media list" "could not write $f"; return 1; }
  n=$($GZ -dc "$f" | awk -F'\t' 'NR>1 && $1=="f"' | wc -l)
  good "media list" media-list.txt.gz "$n files listed by name"
}

# the system disk: root as files, its other small partitions as exact images, and its layout
part_system(){
  local rootsrc rootdisk p dev size fst mp rc
  rootsrc=$(findmnt -n -o SOURCE --target "$ROOT" 2>/dev/null | head -1)
  rootdisk=$(lsblk -no PKNAME "$rootsrc" 2>/dev/null | head -1)
  {
    echo "system disk: ${rootdisk:-unknown}   root: $rootsrc ($(findmnt -n -o FSTYPE --target "$ROOT" 2>/dev/null)) UUID $(lsblk -dno UUID "$rootsrc" 2>/dev/null)"
    echo; lsblk -o NAME,SIZE,TYPE,FSTYPE,LABEL,UUID,PARTUUID,MOUNTPOINT ${rootdisk:+"/dev/$rootdisk"} 2>/dev/null
    echo; echo "== blkid"; sudo blkid 2>/dev/null
    echo; echo "== partition table"; [ -n "$rootdisk" ] && sudo sfdisk -d "/dev/$rootdisk" 2>&1
    echo; echo "== mounts"; findmnt -rn -o TARGET,SOURCE,FSTYPE,OPTIONS 2>/dev/null
    echo; echo "== swap"; cat "$SWAPS" 2>/dev/null
    echo; echo "== EFI boot entries"; command -v efibootmgr >/dev/null 2>&1 && efibootmgr -v 2>&1
    echo; echo "== fstab"; cat "$ETC/fstab" 2>/dev/null
    echo; echo "== root filesystem features"; command -v tune2fs >/dev/null 2>&1 && sudo tune2fs -l "$rootsrc" 2>&1 | grep -i 'features\|block size\|inode size'
  } >"$W/system-disk-layout.txt" 2>&1
  if [ -n "$rootdisk" ] && sudo sfdisk -d "/dev/$rootdisk" >"$W/system-disk-partitions.sfdisk" 2>/dev/null && [ -s "$W/system-disk-partitions.sfdisk" ]; then
    good "disk layout" system-disk-layout.txt "partition table in system-disk-partitions.sfdisk"
  else
    rm -f "$W/system-disk-partitions.sfdisk"
    note "system disk: the partition table could not be read (disk: ${rootdisk:-unknown}); the files are saved"
    say "  disk layout: partition table not read (see notes.txt); the files are still saved"
  fi
  # the other partitions of the system disk (EFI, boot): exact images when small
  local extra=()
  if [ -n "$rootdisk" ]; then
    for p in $(lsblk -rno NAME,TYPE "/dev/$rootdisk" 2>/dev/null | awk '$2=="part"{print $1}'); do
      dev=/dev/$p
      [ "$(readlink -f "$dev")" = "$(readlink -f "$rootsrc")" ] && continue
      fst=$(lsblk -dno FSTYPE "$dev" 2>/dev/null); size=$(lsblk -bdno SIZE "$dev" 2>/dev/null)
      [ "$fst" = swap ] && { note "partition $p: swap, not saved (made new with mkswap)"; continue; }
      case "$size" in ''|*[!0-9]*) note "partition $p: size not known, not saved"; say "  partition $p: size not known, not saved"; continue;; esac
      if [ "$size" -le 2147483648 ]; then
        sudo "${LOWP[@]}" dd if="$dev" bs=4M status=none 2>>"$W/notes.txt" | "${LOWP[@]}" $GZ >"$W/partition-$p.img.gz"
        rc=("${PIPESTATUS[@]}")
        if [ "${rc[0]}" = 0 ] && [ "${rc[1]}" = 0 ]; then good "partition $p" "partition-$p.img.gz" "${fst:-no filesystem}, exact image"
        else bad "partition $p" "could not be read or written"; fi
      else
        mp=$(findmnt -rn -S "$dev" -o TARGET 2>/dev/null | head -1)
        if [ -n "$mp" ]; then extra+=("$p:$mp")
        else note "partition $p ($fst, $(hk $((size/1024)))): not mounted, not saved"; say "  partition $p: not mounted, not saved (see notes.txt)"; fi
      fi
    done
  fi
  # every file of the root filesystem, as root, with owners, permissions and extended attributes
  local exc=(--exclude='./tmp/*' --exclude='./var/tmp/*' --exclude='./var/cache/apt/archives/*.deb'
    --exclude='./var/log/journal/*' --exclude=./swapfile --exclude=./swap.img --exclude=./lost+found
    --exclude='./home/*/.cache' --exclude=./root/.cache --exclude=./home/mythtv/.local/share/Trash "${CACHE_EXC[@]}")
  local s r
  while read -r s; do r=${s#"${ROOT%/}"}; exc+=("--exclude=.${r}"); done < <(awk 'NR>1 && $2=="file"{print $1}' "$SWAPS" 2>/dev/null)
  case "$STORE/" in "${ROOT%/}/"*) r=${STORE#"${ROOT%/}"}; exc+=("--exclude=.${r}/*");; esac
  local keep=("${TAROPT[@]}")
  TAROPT+=(--numeric-owner --sparse)
  tar --help 2>/dev/null | grep -q -- '--xattrs' && TAROPT+=(--xattrs "--xattrs-include=*")
  tar --help 2>/dev/null | grep -q -- '--acls' && TAROPT+=(--acls)
  tarpart sudo system-disk "$ROOT" "${exc[@]}"
  local e
  for e in "${extra[@]}"; do tarpart sudo "system-${e%%:*}" "${e#*:}" "${CACHE_EXC[@]}"; done
  TAROPT=("${keep[@]}")
}

restore_notes(){
  local f="$W/RESTORE.txt" uuid fst
  uuid=$(lsblk -dno UUID "$(findmnt -n -o SOURCE --target "$ROOT" 2>/dev/null | head -1)" 2>/dev/null)
  fst=$(findmnt -n -o FSTYPE --target "$ROOT" 2>/dev/null)
  cat >"$f" <<EOF
Chew Box backup ($MODE), made $(date) on $(hostname 2>/dev/null).
Keep it private: it holds the box's settings and the streaming apps' sign-ins.

WHAT IS IN IT
  database-mythconverg.sql.gz  the MythTV database: recordings list, library, places, settings, channels
  home-settings.tar.gz         $H without media and caches: settings, Chew Box, browser profiles
  box-programs.tar.gz          $OPT: the box's own programs (with the Chew Box changes, if made)
  etc.tar.gz                   $ETC: system settings (files only root may read are in a system backup)
  info.txt, packages.txt       what the box was: versions, disks, crontab, programs installed
  media-list.txt.gz            every file on the storage disk (size, date, name): what a media copy holds
  notes.txt                    anything left out, and why
  system-disk.tar.gz           (system backup) every file of the system disk
  system-disk-partitions.sfdisk, partition-*.img.gz, system-disk-layout.txt   (system backup) the disk's layout
  SHA256SUMS                   checksums
  chewbox-backup.sh            the script that made it

CHECK IT IS WHOLE
  bash chewbox-backup.sh verify <this folder>        (or, in this folder: sha256sum -c SHA256SUMS)

TAKE BACK ONE FILE (example: the box's settings file)
  mkdir -p /tmp/r && tar -xzf home-settings.tar.gz -C /tmp/r ./.scripts.cfg
  then compare /tmp/r/.scripts.cfg with ~/.scripts.cfg and copy it over if it is the one you want.
  To list what is in a part:  tar -tzvf home-settings.tar.gz | less

PUT BACK THE DATABASE (replaces the whole MythTV database with this one; the box's own restore way)
  $OPT/bin/mb0          (stops the MythTV backend)
  (echo "SET autocommit = 0;"; gunzip -c database-mythconverg.sql.gz; echo "COMMIT;") | $OPT/bin/Mysql -l
  $OPT/bin/mb1          (starts it again)
  The box's own database snapshots are in $STORE/DbBackups (on the storage disk).

PUT BACK ALL SETTINGS (a box that was reset or replaced; do the database first)
  tar -xzpf home-settings.tar.gz -C $H
  sudo tar -xzpf box-programs.tar.gz -C $OPT
  /etc: take back single files as above; a system backup puts back all of it.

PUT BACK THE WHOLE SYSTEM DISK (system backup; a new or wiped disk; from a Linux live USB stick)
  The disk was ${fst:-?} with UUID ${uuid:-?}; the details are in system-disk-layout.txt.
  1. sudo sfdisk /dev/NEWDISK < system-disk-partitions.sfdisk        (same partitions as before)
  Use a live stick of the same Ubuntu release as the box ("os:" in info.txt): a newer mkfs can make
  a filesystem the box's boot loader cannot read (the features the old one had are in
  system-disk-layout.txt, "root filesystem features").
  1. sudo sfdisk /dev/NEWDISK < system-disk-partitions.sfdisk        (same partitions as before)
  2. each small partition back as it was:  gunzip -c partition-NAME.img.gz | sudo dd of=/dev/NEWDISKpartN bs=4M
  3. the root partition, same type and UUID:  sudo mkfs.${fst:-ext4} -U ${uuid:-UUID} /dev/NEWDISKpartN
     swap partition, if the layout has one:  sudo mkswap -U <its UUID from system-disk-layout.txt> /dev/NEWDISKpartN
  4. sudo mount /dev/NEWDISKpartN /mnt
     sudo tar -xzpf system-disk.tar.gz -C /mnt --numeric-owner --xattrs --xattrs-include='*' --acls
     a big partition saved as files (system-NAME.tar.gz): make it with its UUID from
     system-disk-layout.txt (sudo mkfs.ext4 -U <UUID> /dev/NEWDISKpartN), mount it where /mnt/etc/fstab
     says, and unpack it there the same way.
     a swap file named in /mnt/etc/fstab (not saved):  sudo fallocate -l 2G /mnt/swapfile;
     sudo chmod 600 /mnt/swapfile; sudo mkswap /mnt/swapfile     (its size: "swap" in system-disk-layout.txt)
  5. sudo umount /mnt (and any partition mounted under it), take out the stick and start the box.
     The storage disk (films, database) is separate and is not touched by any of this.

MEDIA
  The films, shows and recordings themselves are copied by:  bash chewbox-backup.sh media
EOF
}

# settings / system backup into a new folder in DEST
backup(){
  local dest=$1 stamp n need have dfs sfs dkb hkb okb ekb skb=0 hr
  dest=$(realpath -m -- "$dest")
  dfs=$(fs_of "$(exists_dir "$dest")")
  sfs=$(fs_of "$ROOT")
  if [ "$MODE" = system ] && [ "$dfs" = "$sfs" ]; then
    say "STOP: $dest is on the system disk. A copy of the system disk must go to another disk"
    say "      (the default, $DEFDEST, is on the storage disk). Nothing was written."
    return 1
  fi
  if [ "$MODE" = system ] && ! get_sudo; then
    say "STOP: the system backup reads every file as root and sudo did not allow it. Nothing was written."
    say "      Run it from a PuTTY window, so sudo can ask for the password."
    return 1
  fi
  hkb=$(dukb "$H" "${HOME_EXC[@]}"); okb=$(dukb "$OPT"); ekb=$(dukb "$ETC"); dkb=$(size_kb "$STORE/Db/mythconverg")
  [ "$MODE" = system ] && skb=$(df -Pk "$ROOT" | awk 'NR==2{print $3}')
  need=$(( ${hkb:-0} + ${okb:-0} + ${ekb:-0} + ${dkb:-0} + ${skb:-0} + 1048576 ))
  have=$(free_kb "$(exists_dir "$dest")")
  if [ "${have:-0}" -lt "$need" ]; then
    say "STOP: $dest has $(hk "${have:-0}") free and this backup may need up to $(hk "$need"). Nothing was written."
    return 1
  fi
  mkdir -p "$dest" || { say "STOP: cannot make $dest."; return 1; }
  stamp=$(date +%Y-%m-%d-%H%M)
  FINAL="$dest/chewbox-backup-$stamp-$MODE"; n=2
  while [ -e "$FINAL" ] || [ -e "$FINAL.partial" ] || [ -e "$FINAL-incomplete" ]; do FINAL="$dest/chewbox-backup-$stamp-$n-$MODE"; n=$((n+1)); done
  W="$FINAL.partial"
  mkdir "$W" || { say "STOP: cannot make $W."; W=""; return 1; }
  trap 'interrupted' INT TERM HUP
  say "Chew Box backup $BKVERSION: $MODE, into $FINAL"
  [ "$dfs" = "$sfs" ] && say "  (note: this folder is on the system disk; if that disk fails the backup goes with it)"
  : >"$W/notes.txt"
  part_db
  local hx=("${HOME_EXC[@]}") r
  hr=$(realpath -m -- "$H")
  case "$dest/" in "$hr"/*) r=${dest#"$hr"}; hx+=("--exclude=.${r}/chewbox-backup-*");; esac   # this backup, and earlier ones
  tarpart home-settings "$H" "${hx[@]}"
  tarpart box-programs "$OPT"
  tarpart etc "$ETC"
  part_info
  part_medialist
  if [ "$MODE" = system ]; then get_sudo && part_system || bad "system disk" "sudo did not allow reading it"; fi
  restore_notes
  cp "$SELF" "$W/chewbox-backup.sh" 2>/dev/null && chmod 600 "$W/chewbox-backup.sh"
  if (cd "$W" && find . -maxdepth 1 -type f ! -name SHA256SUMS ! -name '.*' -printf '%P\n' | sort | xargs -d '\n' sha256sum >SHA256SUMS); then
    say "  checksums: ok"
  else bad checksums "could not be written"; fi
  finish
}

finish(){
  trap - INT TERM HUP
  local size
  if [ ${#BAD[@]} -eq 0 ]; then
    mv "$W" "$FINAL"; W=""
    size=$(size_kb "$FINAL")
    say "Done: $(hk "$size") in $FINAL"
    [ -n "$IN_MEDIA" ] && return 0
    say "Copy it off the box: it sits on the same disk as the films and the database."
    say "  on your PC:   pscp -r mythtv@$(boxip):$FINAL ."
    say "  or with a USB drive plugged into the box:   bash $SELF media"
    return 0
  fi
  mv "$W" "$FINAL-incomplete"; W=""
  say "NOT COMPLETE: ${#BAD[@]} part(s) failed:"
  printf '  %s\n' "${BAD[@]}"
  say "What was saved is in $FINAL-incomplete (notes.txt says what is missing)."
  say "Fix the cause and run it again; the incomplete folder can then go:  rm -r '$FINAL-incomplete'"
  return 1
}

interrupted(){
  trap - INT TERM HUP
  if [ -n "$W" ] && [ -d "$W" ]; then
    note "stopped before it finished"
    mv "$W" "$FINAL-incomplete" 2>/dev/null && say "Stopped. The unfinished backup is $FINAL-incomplete; it can go:  rm -r '$FINAL-incomplete'"
  fi
  exit 130
}

# ---------------------------------------------------------------- media copy to a USB drive
MOUNTED=""; IN_MEDIA=""; BOXMNT=""
usb_cleanup(){
  if [ -n "$BOXMNT" ]; then
    sync
    say "The box opened this drive at $BOXMNT and it stays open. To unplug it safely:  sudo umount $BOXMNT"
    BOXMNT=""
  fi
  [ -n "$MOUNTED" ] || return 0
  sync
  if sudo umount "$USBMNT" 2>/dev/null; then sudo rmdir "$USBMNT" 2>/dev/null; say "The USB drive can be unplugged."
  else say "The USB drive is still in use; to unplug it safely later:  sudo umount $USBMNT"; fi
  MOUNTED=""
}
usb_devs(){   # USB drives a backup can go on: per drive, its biggest partition with such a filesystem
  local l d t p s
  for l in "$BYID"/usb-*; do [ -L "$l" ] || [ -e "$l" ] || continue; readlink -f "$l"; done | sort -u |
  while read -r d; do
    t=$(lsblk -dno FSTYPE "$d" 2>/dev/null)
    [ -z "$t" ] && can_sudo && t=$(sudo blkid -o value -s TYPE "$d" 2>/dev/null)
    case "$t" in vfat|exfat|ntfs|ntfs3|ext2|ext3|ext4|xfs|btrfs|hfsplus) ;; *) continue;; esac
    p=$(lsblk -no PKNAME "$d" 2>/dev/null | head -1); s=$(lsblk -bdno SIZE "$d" 2>/dev/null)
    echo "${p:-$(basename "$d")} ${s:-0} $d $t"
  done | sort -k1,1 -k2,2nr | awk '!seen[$1]++ {print $3, $4}'
}
try_mount(){   # dev fstype: open the drive at USBMNT for writing
  local o; o=$(mountopts "$2")
  sudo mount -o "$o" "$1" "$USBMNT" 2>>"$MERR" && return 0
  [ "$2" = ntfs ] && sudo mount -t ntfs3 -o "$o" "$1" "$USBMNT" 2>>"$MERR" && return 0   # no ntfs-3g: the kernel's driver
  return 1
}
mountopts(){ case "$1" in vfat|exfat|ntfs|ntfs3) echo "rw,uid=$(id -u),gid=$(id -g),umask=077";; *) echo rw;; esac; }

# sets TGT (the folder on the drive) or says why not
usb_target(){
  local list n dev t mp opts
  list=$(usb_devs); n=$(printf '%s' "$list" | grep -c .)
  if [ "$n" = 0 ]; then
    say "STOP: no USB drive found. Plug one in (exFAT or NTFS, bigger than the media) and run this again."
    say "      If the box asks on the TV what to do with the drive, choose to do nothing (or Cancel)."
    return 1
  fi
  if [ "$n" -gt 1 ]; then
    say "STOP: more than one USB drive is plugged in. Unplug all but the backup drive and run this again."
    printf '%s\n' "$list" | while read -r dev t; do mp=$(findmnt -rn -S "$dev" -o TARGET 2>/dev/null | head -1); say "  $dev ($t, $(lsblk -dno SIZE "$dev" 2>/dev/null))${mp:+, open at $mp}"; done
    return 1
  fi
  read -r dev t <<<"$list"
  mp=$(findmnt -rn -S "$dev" -o TARGET 2>/dev/null | head -1)
  opts=$(findmnt -rn -S "$dev" -o OPTIONS 2>/dev/null | head -1)
  if [ -n "$mp" ]; then
    # the box opens a plugged-in drive in /media; a drive mounted anywhere else is in use (an attached media drive)
    case "$mp" in "$(dirname "$USBMNT")"/*) ;; *) say "STOP: the USB drive $dev is in use by the box at $mp; it is not used for a backup."; return 1;; esac
    if [[ ",$opts," == *,rw,* ]] && { [ -w "$mp" ] || [ -w "$mp/chewbox-media" ]; }; then TGT="$mp/chewbox-media"; BOXMNT=$mp; return 0; fi
    get_sudo || { say "STOP: the drive is mounted read-only at $mp and sudo did not allow opening it for writing."; return 1; }
    sudo umount "$mp" || { say "STOP: the drive at $mp is in use and could not be opened for writing."; return 1; }
  else
    get_sudo || { say "STOP: the drive needs mounting and sudo did not allow it. Run this from a PuTTY window."; return 1; }
  fi
  sudo mkdir -p "$USBMNT" || { say "STOP: cannot make $USBMNT."; return 1; }
  MERR=$(mktemp)
  if ! try_mount "$dev" "$t"; then
    sudo rmdir "$USBMNT" 2>/dev/null
    say "STOP: the drive $dev ($t) could not be opened for writing: $(tail -1 "$MERR")"
    [ "$t" = ntfs ] && grep -qi 'unclean\|dirty\|hibernat' "$MERR" &&
      say "      It was last used on Windows: 'Safely Remove' it there (or turn off Fast Startup) and try again."
    rm -f "$MERR"; return 1
  fi
  rm -f "$MERR"
  MOUNTED=1
  if [ ! -w "$USBMNT" ] && [ ! -w "$USBMNT/chewbox-media" ]; then
    sudo install -d -o "$(id -u)" -g "$(id -g)" -m 700 "$USBMNT/chewbox-media" || { say "STOP: cannot write on the drive."; return 1; }
  fi
  say "USB drive $dev ($t, $(lsblk -dno SIZE "$dev" 2>/dev/null)) opened at $USBMNT"
  TGT="$USBMNT/chewbox-media"
}

media(){
  local folder=$1 tfs tt big bytes have need lk rc r2 errs fails recent setfail="" quiet=() prog=()
  command -v rsync >/dev/null 2>&1 || { say "STOP: rsync is not on this box."; return 1; }
  trap usb_cleanup EXIT
  IN_MEDIA=1
  # 1. where the copy goes
  if [ -n "$folder" ]; then
    [ -d "$folder" ] || { say "STOP: $folder is not a folder."; return 1; }
    TGT="${folder%/}/chewbox-media"
  else
    usb_target || return 1
  fi
  trap 'say "Stopped."; exit 130' INT TERM HUP      # the EXIT trap then closes the drive
  tfs=$(fs_of "$(exists_dir "$TGT")")
  case "$(realpath -m -- "$TGT")/" in "$(realpath -m -- "$STORE")"/*)
    say "STOP: $TGT is inside the storage folder: the copy would copy itself. Use a USB drive's own folder."
    return 1;;
  esac
  if [ "$tfs" = "$(fs_of "$STORE")" ] || [ "$tfs" = "$(fs_of "$ROOT")" ]; then
    say "STOP: $TGT is on one of the box's own disks. The media copy must go to another drive."
    return 1
  fi
  mkdir -p "$TGT" 2>/dev/null && [ -w "$TGT" ] || { say "STOP: cannot write in $TGT."; return 1; }
  tt=$(fstype_of "$TGT")
  # FAT32 cannot hold a file of 4 GB or more
  case "$tt" in vfat|msdos|fat)
    big=$(find "$STORE" -xdev \( -path "$STORE/Db" -o -path "$STORE/lost+found" \) -prune -o -type f -size +4194303k -print 2>/dev/null | wc -l)
    if [ "$big" -gt 0 ]; then
      say "STOP: this drive is FAT32, which cannot hold a file of 4 GB or more, and $big files are that big."
      say "      Use an exFAT or NTFS drive (a PC can reformat this one as exFAT; that erases it)."
      return 1
    fi;;
  esac
  # 2. a fresh settings backup (it lands on the storage disk, so the copy takes it along)
  recent=$(find "$DEFDEST" -maxdepth 1 -type d \( -name 'chewbox-backup-*-settings' -o -name 'chewbox-backup-*-system' \) -mmin -720 2>/dev/null | sort | tail -1)
  if [ -n "$recent" ]; then say "Settings backup from the last 12 hours found: $recent (not made again)"
  else
    MODE=settings; backup "$DEFDEST" || { setfail=1; say "WARNING: the settings backup did not complete (above); the media copy goes on."; }
    MODE=media
    trap 'say "Stopped."; exit 130' INT TERM HUP
  fi
  say ""
  # 3. links (the box's Movies folder is made of them) are kept as links where the drive can hold them
  lk=(-l)
  if ! ln -s x "$TGT/.chewbox-linktest" 2>/dev/null; then lk=(); fi
  rm -f "$TGT/.chewbox-linktest" 2>/dev/null
  if rsync --help 2>/dev/null | grep -q 'info=FLAGS'; then
    [ ${#lk[@]} = 0 ] && quiet=(--info=nonreg0)    # the links are listed in media-links.txt instead
    [ -t 1 ] && prog=(--info=progress2)
  fi
  find "$STORE" -xdev \( -path "$STORE/Db" -o -path "$STORE/lost+found" \) -prune -o -type l -printf '%P\t%l\n' >"$TGT/media-links.txt" 2>/dev/null
  # 4. room for what is new
  bytes=$(rsync -rtxn --stats --modify-window=2 "${lk[@]}" "${MEDIA_EXC[@]}" "$STORE/" "$TGT/storage/" 2>/dev/null |
          sed -n 's/^Total transferred file size: \([0-9,]*\).*/\1/p' | tr -d ,)
  if downloads; then
    bytes=$(( ${bytes:-0} + $(rsync -rtxn --stats --modify-window=2 "${lk[@]}" "$H/Downloads/" "$TGT/home-Downloads/" 2>/dev/null |
          sed -n 's/^Total transferred file size: \([0-9,]*\).*/\1/p' | tr -d , | grep . || echo 0) ))
  fi
  have=$(free_kb "$TGT"); need=$(( ${bytes:-0} / 1024 + 1048576 ))
  if [ "${have:-0}" -lt "$need" ]; then
    say "STOP: the drive has $(hk "${have:-0}") free and the copy needs $(hk "$need") more. Nothing was copied."
    return 1
  fi
  say "Copying $(hk $(( ${bytes:-0} / 1024 ))) of new or changed files to $TGT"
  say "  (nothing on the drive is deleted; a film removed from the box stays on the drive)"
  errs="$TGT/last-copy-problems.txt"
  "${LOWP[@]}" rsync -rtx --modify-window=2 "${lk[@]}" "${quiet[@]}" "${prog[@]}" "${MEDIA_EXC[@]}" "$STORE/" "$TGT/storage/" 2>"$errs"
  rc=$?
  case "$rc" in 0|23|24)
    if downloads; then
      "${LOWP[@]}" rsync -rtx --modify-window=2 "${lk[@]}" "${quiet[@]}" "${prog[@]}" "$H/Downloads/" "$TGT/home-Downloads/" 2>>"$errs"
      r2=$?; [ "$r2" != 0 ] && [ "$rc" = 0 ] && rc=$r2
    fi;;
  esac
  cp -p "$SELF" "$TGT/chewbox-backup.sh" 2>/dev/null
  cat >"$TGT/README.txt" <<EOF
Chew Box media copy of $STORE (and $H/Downloads), last run $(date).
storage/         the box's storage folder without the database's live files (a settings backup,
                 in storage/ChewBoxBackups, holds the database) and without the live-TV buffer
home-Downloads/  $H/Downloads, if it had anything
media-links.txt  the links in the storage folder (the box's Movies folder is links), path and target
Check against the box:  bash chewbox-backup.sh verify $TGT
Put back what is missing on the box (never replaces a file the box has, deletes nothing):
  rsync -rt -l --ignore-existing $TGT/storage/ $STORE/
Links, if this drive could not hold them: recreate from media-links.txt, for example
  cd $STORE && while IFS=\$'\t' read -r p t; do [ -e "\$p" ] || ln -s "\$t" "\$p"; done < $TGT/media-links.txt
EOF
  fails=$(grep -c '^rsync: ' "$errs" 2>/dev/null)
  case "$rc" in
    0) rm -f "$errs"
       if [ -n "$setfail" ]; then
         say "Films copied, but the settings backup did not complete (above): the drive has no new database backup."
         say "  Fix that and run this again; the films are not copied twice."; return 1
       fi
       say "Done: the media copy on the drive is up to date ($(hk "$(free_kb "$TGT")") free left).";;
    23|24)
      say "Done, but ${fails:-some} files could not be copied (names this drive cannot hold, or files that changed meanwhile)."
      say "  The list is in $errs"; return 1;;
    *) say "STOPPED: the copy did not finish (rsync code $rc). Run the same command again: it carries on (files already copied are not copied again)."
       say "  Details: $errs"; return 1;;
  esac
}

# ---------------------------------------------------------------- verify and check
verify(){
  local d=${1%/} bad=0 f n
  [ -d "$d" ] || { say "STOP: $d is not a folder."; return 1; }
  if [ -f "$d/SHA256SUMS" ]; then
    say "Checking $d ..."
    (cd "$d" && sha256sum -c --quiet SHA256SUMS) || bad=1
    for f in "$d"/*.gz; do [ -f "$f" ] && { $GZ -t "$f" 2>/dev/null || { say "  damaged: $(basename "$f")"; bad=1; }; }; done
    case "$(basename "$d")" in *-incomplete|*.partial) say "  note: this backup did not complete (see notes.txt)"; bad=1;; esac
    [ "$bad" = 0 ] && { say "OK: every file matches its checksum."; return 0; }
    say "NOT OK: see the lines above."; return 1
  fi
  if [ -d "$d/storage" ]; then
    say "Comparing $d with the box (this reads names and sizes only) ..."
    n=$(rsync -rxn --size-only --out-format='%i %n' "${MEDIA_EXC[@]}" --exclude=/ChewBoxBackups/ "$STORE/" "$d/storage/" 2>/dev/null | grep -c '^>f')
    [ "$n" = 0 ] && { say "OK: every media file on the box is on the drive, same size."; return 0; }
    say "$n files on the box are missing on the drive or differ in size. To copy them:  bash $SELF media"
    return 1
  fi
  say "STOP: $d is not a Chew Box backup (no SHA256SUMS and no storage folder)."; return 1
}

check(){
  local hkb okb ekb dkb skb mkb have n d t mp
  say "Chew Box backup $BKVERSION: check (nothing is written)"
  say "box: $(hostname 2>/dev/null)   storage folder: $STORE   free on it: $(hk "$(free_kb "$STORE")")"
  [ -x "$OPT/bin/Mysqldump" ] && say "database tool: $OPT/bin/Mysqldump (the box's own)" || say "database tool: MISSING ($OPT/bin/Mysqldump): the database cannot be saved"
  hkb=$(dukb "$H" "${HOME_EXC[@]}"); okb=$(dukb "$OPT"); ekb=$(dukb "$ETC"); dkb=$(size_kb "$STORE/Db/mythconverg")
  say ""
  say "settings backup (to $DEFDEST): before compression about"
  say "  database $( [ -n "$dkb" ] && hk "$dkb" || echo "? (its files are not readable to mythtv)"), home settings $(hk "${hkb:-0}"), box programs $(hk "${okb:-0}"), /etc $(hk "${ekb:-0}")"
  skb=$(df -Pk "$ROOT" | awk 'NR==2{print $3}')
  say "system backup adds the system disk: $(hk "${skb:-0}") used, before compression"
  if can_sudo; then say "  sudo: works without a password"; else say "  sudo: will ask for the mythtv password (needed for system, and to open a USB drive)"; fi
  mkb=$(dukb "$STORE" --exclude=./Db --exclude=./LiveTV --exclude=./lost+found "--exclude=./.Trash-*")
  say ""
  say "media (storage folder without the database's files and the live-TV buffer): $(hk "${mkb:-0}")"
  downloads && say "  plus $H/Downloads: $(hk "$(dukb "$H/Downloads")")"
  n=$(usb_devs | grep -c .)
  if [ "$n" = 0 ]; then say "  USB drives: none plugged in"
  else
    usb_devs | while read -r d t; do
      mp=$(findmnt -rn -S "$d" -o TARGET 2>/dev/null | head -1)
      say "  USB drive: $d ($t, $(lsblk -dno SIZE "$d" 2>/dev/null))${mp:+, open at $mp, $(hk "$(free_kb "$mp")") free}"
      [ "$t" = vfat ] && say "    FAT32: files of 4 GB or more do not fit; exFAT or NTFS is better"
    done
  fi
  say ""
  if [ -d "$DEFDEST" ]; then
    say "backups already made, in $DEFDEST:"
    find "$DEFDEST" -mindepth 1 -maxdepth 1 -type d -name 'chewbox-backup-*' -printf '%f\n' 2>/dev/null | sort | while read -r d; do say "  $d  $(hk "$(size_kb "$DEFDEST/$d")")"; done
  else say "no backups made yet"; fi
  say ""
  say "next:  bash $SELF settings    (then copy the folder it names to your PC)"
}

usage(){ sed -n '3,18p' "$SELF" | sed 's/^# \{0,1\}//'; }

MODE=${1:-}
case "$MODE" in
  check) check;;
  settings|system)
    [ -d "$STORE" ] || [ -n "${2:-}" ] || { say "STOP: the storage folder $STORE is not there; name a folder: bash $SELF $MODE /a/folder"; exit 1; }
    lock; backup "${2:-$DEFDEST}";;
  media) [ -d "$STORE" ] || { say "STOP: the storage folder $STORE is not there."; exit 1; }
    lock; media "${2:-}";;
  verify) [ -n "${2:-}" ] || { say "usage: bash $SELF verify FOLDER"; exit 2; }; verify "$2";;
  ""|-h|--help|help) usage;;
  *) usage; exit 2;;
esac
