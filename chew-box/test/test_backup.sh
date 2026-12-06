#!/bin/bash
# Tests for chew-box/scripts/chewbox-backup.sh on a fake box: a home folder, a storage folder
# with films, links and the database's live files, the box's programs with a stand-in for its
# database dump tool, and stand-ins for sudo, df, findmnt, lsblk, mount, umount and dd, so the
# system disk and the USB drives are pretend ones. Run: bash chew-box/test/test_backup.sh
set -u
HERE=$(cd "$(dirname "$0")" && pwd)
REPO=$(cd "$HERE/../.." && pwd)
T=$(mktemp -d)
chmod 755 "$T"
cleanup() { rm -rf "$T"; }
trap cleanup EXIT
fail=0; pass=0
check() { if [ "$2" = "$3" ]; then pass=$((pass+1)); else fail=$((fail+1)); echo "FAIL $1: expected [$3] got [$2]"; fi; }
has() { if printf '%s' "$2" | grep -q -- "$3"; then pass=$((pass+1)); else fail=$((fail+1)); echo "FAIL $1: no [$3] in:"; printf '%s\n' "$2" | head -30 | sed 's/^/    /'; fi; }
show() { [ -n "${SHOW:-}" ] && printf '\n----- %s\n%s\n' "$1" "$2"; }   # SHOW=1 prints what the box would show
hasnt() { if printf '%s' "$2" | grep -q -- "$3"; then fail=$((fail+1)); echo "FAIL $1: [$3] should not be in:"; printf '%s\n' "$2" | grep -- "$3" | head -5 | sed 's/^/    /'; else pass=$((pass+1)); fi; }

S="$T/pkg/chewbox-backup.sh"
mkdir -p "$T/pkg"; cp "$REPO/chew-box/scripts/chewbox-backup.sh" "$S"
H="$T/home"; ST="$T/storage"; OPTD="$T/opt/System"; ETCD="$T/etc"; RT="$T/rootfs"
mkdir -p "$H" "$ST" "$OPTD/bin" "$ETCD" "$RT" "$T/fake" "$T/byid" "$T/dev" "$T/media"
: >"$T/mounts"; : >"$T/calls.log"

# ---- the fake box
# home: settings, browser profile with caches, media in Downloads, a pipe and a socket in Chew Box's folder
printf 'storagef="%s"   # the storage disk\nsysmodel="M2"\n' "$ST" >"$H/.scripts.cfg"
mkdir -p "$H/.mythtv/Cache-mythfrontend-mythtv" "$H/.config/google-chrome/Default/Cache/Cache_Data" \
  "$H/.config/google-chrome/Default/Code Cache/js" "$H/.cache/thing" "$H/Downloads/My Torrents" "$H/chewbox/bin" \
  "$H/.chewbox/player" "$H/chewbox-pkg"
echo '<Configuration/>' >"$H/.mythtv/config.xml"
echo theme >"$H/.mythtv/Cache-mythfrontend-mythtv/f"
echo cookies >"$H/.config/google-chrome/Default/Cookies"
echo cached >"$H/.config/google-chrome/Default/Cache/Cache_Data/x"
echo cached >"$H/.config/google-chrome/Default/Code Cache/js/y"
echo junk >"$H/.cache/thing/z"
echo film >"$H/Downloads/My Torrents/torrent film.mkv"
printf 'VERSION=1.5.0\n' >"$H/chewbox/bin/chewbox-ctl.sh"
mkfifo "$H/.chewbox/player/ctl"
python3 -I -c "import socket,sys; socket.socket(socket.AF_UNIX).bind(sys.argv[1])" "$H/.chewbox/player/mpv.sock"
ln -s "$ST" "$H/storage-link"
# storage: films, a recording, the box's Movies links, the database's live files and its own backups
mkdir -p "$ST/Videos" "$ST/Movies" "$ST/Stream Recordings" "$ST/Db/mythconverg" "$ST/DbBackups" "$ST/lost+found" "$ST/.Trash-1000"
head -c 20000 /dev/urandom >"$ST/Videos/Ocean.mkv"
head -c 5000 /dev/urandom >"$ST/Stream Recordings/Show 2026-12-01.ts"
ln -s ../Videos/Ocean.mkv "$ST/Movies/Ocean.mkv"
echo live >"$ST/Db/mythconverg/recorded.ibd"
echo old >"$ST/DbBackups/db-bkup0.gz"
echo lost >"$ST/lost+found/x"; echo trash >"$ST/.Trash-1000/y"
mkdir -p "$ST/LiveTV"; echo buffer >"$ST/LiveTV/1001_20261206.ts"
# the box's programs and system settings
cat >"$OPTD/bin/Mysqldump" <<EOF
#!/bin/bash
echo "Mysqldump \$*" >>"$T/calls.log"
[ -n "\${FAKE_DUMP_SLOW:-}" ] && sleep 3
echo "-- MariaDB dump 10.19"
echo "CREATE TABLE recorded (id int);"
echo "INSERT INTO recorded VALUES (1);"
[ -n "\${FAKE_DUMP_FAIL:-}" ] && { echo "mariadb-dump: Got error: 2002: Can't connect" >&2; exit 2; }
[ -n "\${FAKE_DUMP_NOEND:-}" ] && exit 0
echo "-- Dump completed on 2026-12-06 21:30:00"
EOF
chmod +x "$OPTD/bin/Mysqldump"
echo 'echo menu' >"$OPTD/bin/mainmenu.sh"
printf 'storagef="/home/mythtv/storage"\nMBE="m1server"\n' >"$ETCD/scripts.cfg"
printf 'PRETTY_NAME="Ubuntu 22.04.4 LTS"\nNAME=$(echo should-not-run >%s/ran)\n' "$T" >"$ETCD/os-release"
echo 'UUID=1111 / ext4 defaults 0 1' >"$ETCD/fstab"
# the system disk's files
mkdir -p "$RT/bin" "$RT/etc" "$RT/tmp" "$RT/var/tmp" "$RT/var/log/journal/abc" "$RT/home/mythtv/.cache" "$RT/home/mythtv/storage/Videos"
echo prog >"$RT/bin/prog"; echo cfg >"$RT/etc/hosts"; echo junk >"$RT/tmp/junk"; echo junk >"$RT/var/tmp/x"
echo log >"$RT/var/log/journal/abc/system.journal"; echo cache >"$RT/home/mythtv/.cache/c"; echo swap >"$RT/swapfile"
echo media >"$RT/home/mythtv/storage/Videos/inside.mkv"
mkdir -p "$T/bootfs"; echo kernel >"$T/bootfs/vmlinuz"
printf 'Filename\tType\tSize\tUsed\tPriority\n%s/swapfile\tfile\t1000\t0\t-2\n/dev/nvme0n1p2\tpartition\t8000\t0\t-3\n' "$RT" >"$T/swaps"

# ---- stand-ins
cat >"$T/fake/sudo" <<EOF
#!/bin/bash
echo "sudo \$*" >>"$T/calls.log"
[ -n "\${FAKE_NOSUDO:-}" ] && exit 1
case " \$* " in *" tar "*) [ -n "\${FAKE_NOSUDO_TAR:-}" ] && { echo "sudo: a password is required" >&2; exit 1; };; esac
case "\$1" in -n) shift; [ "\$1" = true ] && exit 0;; -v) exit 0;; esac
exec "\$@"
EOF
# df: the folders map to pretend disks: storage, USB (usb*, media/*), everything else the system disk
cat >"$T/fake/df" <<EOF
#!/bin/bash
p="\${@: -1}"
mnt=/; dev=/dev/nvme0n1p3; avail=\${FAKE_FREE_KB:-50000000}
case "\$p" in
  "$ST"|"$ST"/*|"$RT"/home/mythtv/storage|"$RT"/home/mythtv/storage/*) mnt=/home/mythtv/storage; dev=/dev/mapper/vg1-lv1;;
  "$T"/usb*|"$T"/media/*) mnt=/media/usb; dev=/dev/sdb1; avail=\${FAKE_USB_FREE_KB:-\$avail};;
esac
echo "Filesystem 1024-blocks Used Available Capacity Mounted on"
echo "\$dev 999999999 \${FAKE_USED_KB:-2000} \$avail 1% \$mnt"
EOF
# findmnt: the system disk; the USB file system type; mounts from the pretend mount table
cat >"$T/fake/findmnt" <<EOF
#!/bin/bash
src=""; tgt=""; out=""
while [ \$# -gt 0 ]; do case "\$1" in -S) src=\$2; shift;; --target|-T) tgt=\$2; shift;; -o|-no|-rno|-nro) out=\$2; shift;; esac; shift; done
if [ -n "\$src" ]; then
  while read -r d m t o; do [ "\$d" = "\$src" ] || continue
    case "\$out" in TARGET) echo "\$m";; OPTIONS) echo "\$o";; FSTYPE) echo "\$t";; esac; done <"$T/mounts"
  exit 0
fi
if [ -n "\$tgt" ]; then
  case "\$tgt" in "$T"/usb*|"$T"/media/*) fs=\${FAKE_USB_FS:-ext4}; s=/dev/sdb1;; *) fs=ext4; s=/dev/nvme0n1p3;; esac
  case "\$out" in FSTYPE) echo "\$fs";; SOURCE) echo "\$s";; esac
  exit 0
fi
cat "$T/mounts"
EOF
# lsblk: the system disk nvme0n1 (EFI, swap, root, a big /boot) and the pretend USB partitions in $T/devs
cat >"$T/fake/lsblk" <<EOF
#!/bin/bash
out=""; dev=""
while [ \$# -gt 0 ]; do case "\$1" in -o|-no|-dno|-bdno|-rno) out=\$2; shift;; -*) ;; *) dev=\$1;; esac; shift; done
if [ "\$out" = PKNAME ]; then
  case "\$dev" in /dev/nvme0n1p3) echo nvme0n1;; */sd[a-z][0-9]*) b=\${dev##*/}; echo "\${b%%[0-9]*}";; esac; exit 0
fi
if [ "\$out" = NAME,TYPE ]; then printf 'nvme0n1 disk\nnvme0n1p1 part\nnvme0n1p2 part\nnvme0n1p3 part\nnvme0n1p4 part\n'; exit 0; fi
while read -r d f s u; do [ "\$d" = "\$dev" ] || continue
  case "\$out" in FSTYPE) [ "\$f" = - ] || echo "\$f";; SIZE) echo "\$s";; UUID) echo "\$u";; esac; done <"$T/devs"
EOF
printf '/dev/nvme0n1p1 vfat 536870912 AAAA-BBBB\n/dev/nvme0n1p2 swap 8589934592 swap-uuid\n/dev/nvme0n1p3 ext4 117000000000 1111-root\n/dev/nvme0n1p4 ext4 3221225472 boot-uuid\n' >"$T/devs"
echo "/dev/nvme0n1p4 $T/bootfs ext4 rw" >>"$T/mounts"
cat >"$T/fake/sfdisk" <<EOF
#!/bin/bash
[ "\$1" = -d ] && printf 'label: gpt\ndevice: %s\n%sp1 : start=2048, size=1048576, type=EFI\n' "\$2" "\$2"
EOF
cat >"$T/fake/dd" <<EOF
#!/bin/bash
for a in "\$@"; do case "\$a" in if=*) echo "IMAGE OF \${a#if=}";; esac; done
EOF
cat >"$T/fake/blkid" <<'EOF'
#!/bin/bash
echo '/dev/nvme0n1p3: UUID="1111-root" TYPE="ext4"'
EOF
cat >"$T/fake/mount" <<EOF
#!/bin/bash
echo "mount \$*" >>"$T/calls.log"
[ -n "\${FAKE_MOUNT_FAIL:-}" ] && { echo "mount: unclean file system" >&2; exit 32; }
ty=""; o=""
while [ \$# -gt 2 ]; do case "\$1" in -t) ty=\$2; shift;; -o) o=\$2; shift;; esac; shift; done
dv=\$1; mp=\$2
[ -n "\${FAKE_MOUNT_NEEDS_NTFS3:-}" ] && [ "\$ty" != ntfs3 ] && { echo "mount: unknown filesystem type 'ntfs'." >&2; exit 32; }
f=\$(awk -v d="\$dv" '\$1==d{print \$2}' "$T/devs")
echo "\$dv \$mp \$f \$o" >>"$T/mounts"
mkdir -p "$T/drives/\$(basename "\$dv")"; (shopt -s dotglob; mv "$T/drives/\$(basename "\$dv")"/* "\$mp"/ 2>/dev/null); true
EOF
cat >"$T/fake/umount" <<EOF
#!/bin/bash
echo "umount \$*" >>"$T/calls.log"
[ -n "\${FAKE_UMOUNT_FAIL:-}" ] && exit 32
d=\$(awk -v m="\$1" '\$2==m{print \$1}' "$T/mounts" | head -1)
grep -v " \$1 " "$T/mounts" >"$T/mounts.n"; cat "$T/mounts.n" >"$T/mounts"
[ -n "\$d" ] && { mkdir -p "$T/drives/\$(basename "\$d")"; (shopt -s dotglob; mv "\$1"/* "$T/drives/\$(basename "\$d")"/ 2>/dev/null); }; true
EOF
printf '#!/bin/bash\necho "Filesystem features:      has_journal ext_attr extent 64bit metadata_csum"\n' >"$T/fake/tune2fs"
for c in crontab systemctl efibootmgr; do printf '#!/bin/bash\necho "(%s)"\n' "$c" >"$T/fake/$c"; done
chmod +x "$T"/fake/*

export PATH="$T/fake:$PATH" CHEWBOX_BK_HOME="$H" CHEWBOX_BK_OPT="$OPTD" CHEWBOX_BK_ETC="$ETCD" CHEWBOX_BK_ROOT="$RT" \
  CHEWBOX_BK_BYID="$T/byid" CHEWBOX_BK_USBMNT="$T/media/chewbox-usb" CHEWBOX_BK_SWAPS="$T/swaps" CHEWBOX_BK_LOCK="$T/bk.lock"
B="$ST/ChewBoxBackups"
run() { bash "$S" "$@" </dev/null 2>&1; }
listing() { (cd "$T" && find . -path ./calls.log -prune -o -print | sort); }
newest() { ls -d "$B"/chewbox-backup-* 2>/dev/null | sort | tail -1; }
members() { tar -tzf "$1" 2>/dev/null; }

# ---- usage
out=$(run); rc=$?
check "usage exit" "$rc" 0
has "usage names the words" "$out" "bash chewbox-backup.sh check"
out=$(run nonsense); check "unknown word exit" "$?" 2

# ---- check writes nothing
before=$(listing)
out=$(run check); rc=$?
show check "$out"
check "check exit" "$rc" 0
check "check wrote nothing" "$(listing)" "$before"
has "check: storage folder from the box's settings" "$out" "storage folder: $ST"
has "check: the box's dump tool" "$out" "the box's own"
has "check: no USB" "$out" "USB drives: none plugged in"
has "check: none made yet" "$out" "no backups made yet"
check "box's os-release was read, not run" "$([ -e "$T/ran" ] && echo ran)" ""

# ---- settings backup
touch "$T/before"; sleep 1
out=$(run settings); rc=$?
show settings "$out"
check "settings exit" "$rc" 0
D=$(newest)
has "settings: folder named" "$D" "chewbox-backup-.*-settings$"
has "settings: done line" "$out" "Done: .* in $D"
has "settings: copy-off advice" "$out" "pscp -r mythtv@"
check "no partial folder left" "$(ls -d "$B"/*.partial 2>/dev/null)" ""
has "dump: the box's way" "$(cat "$T/calls.log")" "Mysqldump mythconverg --single-transaction"
check "dump: complete" "$(gzip -dc "$D/database-mythconverg.sql.gz" | tail -1 | grep -c 'Dump completed')" 1
m=$(members "$D/home-settings.tar.gz")
has "home: settings file" "$m" "^./.scripts.cfg$"
has "home: MythTV settings" "$m" "^./.mythtv/config.xml$"
has "home: browser sign-ins" "$m" "^./.config/google-chrome/Default/Cookies$"
has "home: Chew Box" "$m" "^./chewbox/bin/chewbox-ctl.sh$"
has "home: the pipe as a pipe" "$(tar -tvzf "$D/home-settings.tar.gz")" "^p.* ./.chewbox/player/ctl$"
has "home: links kept as links" "$m" "^./storage-link$"
hasnt "home: no browser cache" "$m" "Cache_Data\|Code Cache"
hasnt "home: no .cache" "$m" "^./.cache/"
hasnt "home: no MythTV cache" "$m" "Cache-mythfrontend"
hasnt "home: no Downloads" "$m" "Downloads"
hasnt "home: no storage" "$m" "^./storage/"
hasnt "home: no socket" "$m" "mpv.sock"
has "box programs" "$(members "$D/box-programs.tar.gz")" "^./bin/mainmenu.sh$"
has "etc" "$(members "$D/etc.tar.gz")" "^./scripts.cfg$"
has "info: versions" "$(cat "$D/info.txt")" "Chew Box: VERSION=1.5.0"
has "info: os read" "$(cat "$D/info.txt")" "Ubuntu 22.04.4 LTS"
check "packages listed" "$([ -s "$D/packages.txt" ] && echo y)" y
ml=$(gzip -dc "$D/media-list.txt.gz")
has "media list: film with size" "$ml" "$(printf 'f\t20000\t.*\tVideos/Ocean.mkv')"
has "media list: link and target" "$ml" "$(printf 'l\t.*\tMovies/Ocean.mkv\t../Videos/Ocean.mkv')"
hasnt "media list: not the live database" "$ml" "recorded.ibd"
has "restore notes: database" "$(cat "$D/RESTORE.txt")" "$OPTD/bin/Mysql -l"
check "script travels with it" "$(cmp -s "$S" "$D/chewbox-backup.sh" && echo y)" y
check "checksums good" "$(cd "$D" && sha256sum -c --quiet SHA256SUMS && echo y)" y
check "checksums cover the parts" "$(grep -c 'database-mythconverg.sql.gz\|home-settings.tar.gz\|box-programs.tar.gz\|etc.tar.gz\|media-list.txt.gz\|RESTORE.txt' "$D/SHA256SUMS")" 6
check "folder private" "$(stat -c %a "$D")" 700
check "files private" "$(find "$D" -type f ! -perm 600 | wc -l)" 0
check "nothing written outside the backup folder" "$(cd "$T" && find . -newer before -type f ! -path './storage/ChewBoxBackups/*' ! -name calls.log ! -name bk.lock | wc -l)" 0

# ---- verify
out=$(run verify "$D"); rc=$?
check "verify good" "$rc" 0
has "verify says OK" "$out" "OK: every file matches"
cp -p "$D/etc.tar.gz" "$T/etc.keep"; printf 'X' | /bin/dd of="$D/etc.tar.gz" bs=1 seek=20 conv=notrunc status=none
out=$(run verify "$D"); rc=$?
check "verify finds damage" "$rc" 1
has "verify names it" "$out" "etc.tar.gz"
cp -p "$T/etc.keep" "$D/etc.tar.gz"

# ---- a second run in the same minute gets its own folder
out=$(run settings); rc=$?
check "second run exit" "$rc" 0
check "two folders" "$(ls -d "$B"/chewbox-backup-*-settings | wc -l)" 2
check "first one untouched" "$(cd "$D" && sha256sum -c --quiet SHA256SUMS && echo y)" y

# ---- the dump fails: the rest is kept, the folder says incomplete
rm -rf "$B"
out=$(FAKE_DUMP_FAIL=1 run settings); rc=$?
show "settings, database down" "$out"
check "failed dump exit" "$rc" 1
has "failed dump said" "$out" "NOT COMPLETE"
has "failed dump reason" "$out" "Can't connect"
D=$(newest)
has "incomplete folder" "$D" "-settings-incomplete$"
has "notes say what failed" "$(cat "$D/notes.txt")" "FAILED database"
check "other parts kept" "$([ -s "$D/home-settings.tar.gz" ] && echo y)" y
out=$(run verify "$D"); check "verify flags incomplete" "$?" 1
rm -rf "$B"
out=$(FAKE_DUMP_NOEND=1 run settings); rc=$?
check "unfinished dump counts as failed" "$rc" 1
has "unfinished dump said" "$out" "did not finish"
rm -rf "$B"

# ---- not enough room: nothing written
out=$(FAKE_FREE_KB=100 run settings); rc=$?
check "no room exit" "$rc" 1
has "no room said" "$out" "Nothing was written"
check "no room: no folder" "$([ -e "$B" ] && echo made)" ""

# ---- another backup running
exec 8>"$T/bk.lock"; flock 8
out=$(run settings); rc=$?
check "locked exit" "$rc" 1
has "locked said" "$out" "another backup is running"
flock -u 8; exec 8>&-

# ---- a folder in the home folder: on the system disk (said), and left out of the home part
out=$(run settings "$H/backups"); rc=$?
check "home folder backup exit" "$rc" 0
has "system disk noted" "$out" "on the system disk"
D=$(ls -d "$H"/backups/chewbox-backup-* | head -1)
hasnt "the backup is not in its own home part" "$(members "$D/home-settings.tar.gz")" "^./backups/chewbox-backup"
rm -rf "$H/backups"
# the home folder itself, named two ways: the home part still holds the settings, not the backups
for how in "$H" .; do
  out=$(cd "$H" && bash "$S" settings "$how" </dev/null 2>&1); rc=$?
  check "backup into the home folder ($how) exit" "$rc" 0
  D=$(ls -d "$H"/chewbox-backup-* | tail -1)
  m=$(members "$D/home-settings.tar.gz")
  has "home folder ($how): settings in the home part" "$m" "^./.scripts.cfg$"
  hasnt "home folder ($how): no backup in the home part" "$m" "^./chewbox-backup-"
  rm -rf "$H"/chewbox-backup-*
done
# a part that comes out empty is a failure, not "ok"
mkdir -p "$T/emptyopt"
out=$(CHEWBOX_BK_OPT="$T/emptyopt" run settings "$T/usbempty"); rc=$?
check "empty part exit" "$rc" 1
has "empty part said" "$out" "box programs.*FAILED: it holds no files"
rm -rf "$T/usbempty" "$T/emptyopt"
# a disk read error is a failure, not a warning
printf '#!/bin/bash\n/usr/bin/tar "$@" || /bin/tar "$@"; rc=$?\n[ -n "${FAKE_READERR:-}" ] && case " $* " in *" -cf "*) echo "tar: ./.mythtv/config.xml: Warning: Read error at byte 0, while reading 512 bytes: Input/output error" >&2;; esac\nexit $rc\n' >"$T/fake/tar"
chmod +x "$T/fake/tar"
out=$(FAKE_READERR=1 run settings "$T/usbreaderr"); rc=$?
check "read error exit" "$rc" 1
has "read error said" "$out" "home settings: FAILED: the disk could not read 1 file"
check "read error: incomplete" "$(ls -d "$T"/usbreaderr/*-incomplete | wc -l)" 1
rm -f "$T/fake/tar"; rm -rf "$T/usbreaderr"

# ---- stopped part way: the folder says incomplete
FAKE_DUMP_SLOW=1 bash "$S" settings </dev/null >"$T/int.out" 2>&1 &
bp=$!
for i in $(seq 50); do ls -d "$B"/*.partial >/dev/null 2>&1 && break; sleep 0.1; done
kill -TERM "$bp"; wait "$bp"; rc=$?
check "stopped exit" "$rc" 130
check "stopped: incomplete folder" "$(ls -d "$B"/*-incomplete 2>/dev/null | wc -l)" 1
check "stopped: no partial left" "$(ls -d "$B"/*.partial 2>/dev/null | wc -l)" 0
has "stopped said" "$(cat "$T/int.out")" "Stopped. The unfinished backup"
rm -rf "$B"

# ---- system backup
out=$(run system "$H/sysbk"); rc=$?
check "system to the system disk refused" "$rc" 1
has "refusal said" "$out" "must go to another disk"
check "refused: nothing made" "$([ -e "$H/sysbk" ] && echo made)" ""
out=$(CHEWBOX_BK_STORAGE="$RT/home/mythtv/storage" FAKE_NOSUDO_TAR=1 run system); rc=$?
check "system tar refused by sudo exit" "$rc" 1
has "system tar refused said" "$out" "system disk files: FAILED: sudo: a password is required"
rm -rf "$RT/home/mythtv/storage/ChewBoxBackups"
out=$(FAKE_NOSUDO=1 run system); rc=$?
check "system without sudo refused" "$rc" 1
has "sudo refusal said" "$out" "sudo did not allow"
check "no sudo: nothing made" "$([ -e "$B" ] && echo made)" ""
: >"$T/calls.log"
out=$(CHEWBOX_BK_STORAGE="$RT/home/mythtv/storage" run system); rc=$?
show system "$out"
check "system exit" "$rc" 0
D=$(ls -d "$RT"/home/mythtv/storage/ChewBoxBackups/chewbox-backup-* | tail -1)
has "system folder named" "$D" "-system$"
m=$(members "$D/system-disk.tar.gz")
has "system: programs" "$m" "^./bin/prog$"
has "system: settings" "$m" "^./etc/hosts$"
has "system: empty tmp kept" "$m" "^./tmp/$"
hasnt "system: no tmp files" "$m" "junk\|var/tmp/x"
hasnt "system: no journal" "$m" "system.journal"
hasnt "system: no swap file" "$m" "swapfile"
hasnt "system: no caches" "$m" "home/mythtv/.cache/c"
has "system: storage mount point kept" "$m" "^./home/mythtv/storage/$"
hasnt "system: storage contents left out" "$m" "inside.mkv"
has "system: read as root" "$(cat "$T/calls.log")" "sudo nice -n 10 ionice -c3 tar .*--numeric-owner"
check "EFI partition imaged" "$(gzip -dc "$D/partition-nvme0n1p1.img.gz")" "IMAGE OF /dev/nvme0n1p1"
check "swap partition not imaged" "$([ -e "$D/partition-nvme0n1p2.img.gz" ] && echo y)" ""
check "root partition not imaged" "$([ -e "$D/partition-nvme0n1p3.img.gz" ] && echo y)" ""
has "big mounted partition as files" "$(members "$D/system-nvme0n1p4.tar.gz")" "^./vmlinuz$"
has "partition table saved" "$(cat "$D/system-disk-partitions.sfdisk")" "label: gpt"
has "layout saved" "$(cat "$D/system-disk-layout.txt")" "1111-root"
has "restore notes: root UUID" "$(cat "$D/RESTORE.txt")" "mkfs.ext4 -U 1111-root"
has "restore notes: same release stick" "$(cat "$D/RESTORE.txt")" "same Ubuntu release"
has "restore notes: big partition" "$(cat "$D/RESTORE.txt")" "system-NAME.tar.gz"
has "layout: filesystem features" "$(cat "$D/system-disk-layout.txt")" "metadata_csum"
check "system checksums" "$(cd "$D" && sha256sum -c --quiet SHA256SUMS && echo y)" y
hasnt "system: its own backup left out" "$m" "ChewBoxBackups/"
rm -rf "$B" "$RT/home/mythtv/storage/ChewBoxBackups"

# ---- media to a named folder on another drive
U="$T/usbdrive"; mkdir -p "$U"
out=$(run media "$ST/elsewhere"); rc=$?
check "media to a missing folder refused" "$rc" 1
mkdir -p "$ST/usbdrive"
out=$(run media "$ST/usbdrive"); rc=$?
check "media into the storage folder refused" "$rc:$(echo "$out" | grep -c 'inside the storage folder')" "1:1"
rmdir "$ST/usbdrive"
out=$(run media "$H"); rc=$?
check "media to the system disk refused" "$rc" 1
has "media refusal said" "$out" "on one of the box's own disks"
out=$(run media "$U"); rc=$?
check "media exit" "$rc" 0
M="$U/chewbox-media"
has "media: settings backup made first" "$out" "Done: .*-settings"
hasnt "media: no copy-off advice midway" "$out" "pscp"
check "media: film copied" "$(cmp -s "$ST/Videos/Ocean.mkv" "$M/storage/Videos/Ocean.mkv" && echo y)" y
check "media: recording copied" "$(cmp -s "$ST/Stream Recordings/Show 2026-12-01.ts" "$M/storage/Stream Recordings/Show 2026-12-01.ts" && echo y)" y
check "media: link kept as a link" "$(readlink "$M/storage/Movies/Ocean.mkv")" "../Videos/Ocean.mkv"
check "media: no live database files" "$([ -e "$M/storage/Db" ] && echo y)" ""
check "media: no lost+found" "$([ -e "$M/storage/lost+found" ] && echo y)" ""
check "media: no trash" "$([ -e "$M/storage/.Trash-1000" ] && echo y)" ""
check "media: no live-TV buffer" "$([ -e "$M/storage/LiveTV" ] && echo y)" ""
check "media: the settings backup came along" "$(ls -d "$M"/storage/ChewBoxBackups/chewbox-backup-*-settings | wc -l)" 1
check "media: Downloads" "$(cat "$M/home-Downloads/My Torrents/torrent film.mkv")" film
has "media: links list" "$(cat "$M/media-links.txt")" "$(printf 'Movies/Ocean.mkv\t../Videos/Ocean.mkv')"
check "media: notes and script" "$([ -s "$M/README.txt" ] && cmp -s "$S" "$M/chewbox-backup.sh" && echo y)" y
has "media: put back never replaces" "$(cat "$M/README.txt")" "rsync -rt -l --ignore-existing"
hasnt "media: no --partial (a stopped copy must not replace a good one)" "$(grep -v '^#' "$S")" "--partial"
has "media: up to date" "$out" "up to date"
out=$(run verify "$M"); rc=$?
check "verify media copy" "$rc" 0
# again: the settings backup is recent, a film removed from the box stays, a new one is added
rm "$ST/Stream Recordings/Show 2026-12-01.ts"; echo new >"$ST/Videos/New.mkv"
out=$(run verify "$M"); rc=$?
check "verify sees the new film" "$rc:$(echo "$out" | grep -c '^1 files on the box')" "1:1"
out=$(run media "$U"); rc=$?
check "media again exit" "$rc" 0
has "media again: recent settings backup reused" "$out" "last 12 hours found"
check "media again: one settings backup" "$(ls -d "$B"/chewbox-backup-* | wc -l)" 1
check "media again: new film" "$(cat "$M/storage/Videos/New.mkv")" new
check "media again: removed recording kept" "$([ -e "$M/storage/Stream Recordings/Show 2026-12-01.ts" ] && echo y)" y
# the database down: the films are copied, the run does not say Done
rm -rf "$B"
out=$(FAKE_DUMP_FAIL=1 run media "$U"); rc=$?
check "media with the dump failing exit" "$rc" 1
has "media with the dump failing said" "$out" "the settings backup did not complete"
hasnt "media with the dump failing: no Done" "$out" "^Done: the media copy"
rm -rf "$B" "$M/storage/ChewBoxBackups"
out=$(run media "$U"); rc=$?
check "media after the dump is back exit" "$rc" 0
# no room
echo more >"$ST/Videos/More.mkv"
out=$(FAKE_USB_FREE_KB=100 run media "$U"); rc=$?
check "media no room exit" "$rc" 1
has "media no room said" "$out" "Nothing was copied"
check "media no room: not copied" "$([ -e "$M/storage/Videos/More.mkv" ] && echo y)" ""
# FAT32 and a film of 4 GB or more
truncate -s 4500M "$ST/Videos/Big.mkv"
out=$(FAKE_USB_FS=vfat run media "$U"); rc=$?
check "FAT32 with a big film refused" "$rc" 1
has "FAT32 said" "$out" "FAT32"
rm "$ST/Videos/Big.mkv"
rm -rf "$U"

# ---- Downloads as a link into the storage folder: not copied twice
mv "$H/Downloads" "$T/Downloads.real"; ln -s "$ST" "$H/Downloads"
U2="$T/usbtwo"; mkdir -p "$U2"
out=$(run media "$U2"); rc=$?
check "Downloads link: exit" "$rc" 0
check "Downloads link: not copied" "$([ -e "$U2/chewbox-media/home-Downloads" ] && echo y)" ""
rm "$H/Downloads"; mv "$T/Downloads.real" "$H/Downloads"; rm -rf "$U2"

# ---- media to the USB drive the script finds itself
: >"$T/calls.log"
out=$(run media); rc=$?
check "no USB exit" "$rc" 1
has "no USB said" "$out" "no USB drive found"
# an LVM disk on USB is not a backup drive
ln -s "$T/dev/sdc1" "$T/byid/usb-Storage_Box-0:0-part1"; echo "$T/dev/sdc1 LVM2_member 9000000000000 x" >>"$T/devs"
out=$(run media); check "LVM member ignored" "$(echo "$out" | grep -c 'no USB drive found')" 1
# one exFAT drive, not mounted: mounted for the copy, writable for mythtv, unmounted after
ln -s "$T/dev/sdb1" "$T/byid/usb-Backup_Drive_123-0:0-part1"; ln -s "$T/dev/sdb" "$T/byid/usb-Backup_Drive_123-0:0"
echo "$T/dev/sdb1 exfat 2000398934016 USB-UUID" >>"$T/devs"; echo "$T/dev/sdb - 2000398934016 -" >>"$T/devs"
out=$(run check)
has "check sees the drive" "$out" "USB drive: $T/dev/sdb1 (exfat"
out=$(FAKE_USB_FS=exfat run media); rc=$?
show "media, USB drive" "$out"
check "USB media exit" "$rc" 0
has "mounted with mythtv as owner" "$(cat "$T/calls.log")" "mount -o rw,uid=$(id -u),gid=$(id -g),umask=077 $T/dev/sdb1 $T/media/chewbox-usb"
has "unmounted after" "$(cat "$T/calls.log")" "umount $T/media/chewbox-usb"
has "unplug said" "$out" "can be unplugged"
check "mount point removed" "$([ -e "$T/media/chewbox-usb" ] && echo y)" ""
# stopped during the copy: the drive is closed all the same
printf '#!/bin/bash\ncase " $* " in *" -rtn "*) exec /usr/bin/rsync "$@";; esac\n[ -n "${FAKE_RSYNC_SLOW:-}" ] && { touch "%s/rsync.started"; sleep 5; }\nexec /usr/bin/rsync "$@"\n' "$T" >"$T/fake/rsync"
chmod +x "$T/fake/rsync"; : >"$T/calls.log"; rm -f "$T/rsync.started"
FAKE_USB_FS=exfat FAKE_RSYNC_SLOW=1 bash "$S" media </dev/null >"$T/stop.out" 2>&1 &
bp=$!
for i in $(seq 100); do [ -e "$T/rsync.started" ] && break; sleep 0.1; done
kill -TERM "$bp"; wait "$bp"; rc=$?
check "copy stopped exit" "$rc" 130
has "copy stopped: drive closed" "$(cat "$T/calls.log")" "umount $T/media/chewbox-usb"
check "copy stopped: mount point removed" "$([ -e "$T/media/chewbox-usb" ] && echo y)" ""
rm -f "$T/fake/rsync"
# mounted read-only by the box: unmounted and opened for writing
mkdir -p "$T/media/usb-USB-UUID/chewbox-media"
echo "$T/dev/sdb1 $T/media/usb-USB-UUID exfat ro,relatime" >>"$T/mounts"; : >"$T/calls.log"
out=$(FAKE_USB_FS=exfat run media); rc=$?
check "read-only drive exit" "$rc" 0
has "box's read-only mount closed" "$(cat "$T/calls.log")" "umount $T/media/usb-USB-UUID"
has "opened for writing" "$(cat "$T/calls.log")" "mount -o rw,uid="
# mounted for writing already: used where it is, nothing mounted
echo "$T/dev/sdb1 $T/media/usb-USB-UUID exfat rw,relatime" >>"$T/mounts"; : >"$T/calls.log"
out=$(FAKE_USB_FS=exfat run media); rc=$?
check "writable drive exit" "$rc" 0
hasnt "writable drive: no mount" "$(cat "$T/calls.log")" "^mount "
has "writable drive: how to close it" "$out" "sudo umount $T/media/usb-USB-UUID"
check "writable drive: copied where it is" "$(cat "$T/media/usb-USB-UUID/chewbox-media/storage/Videos/New.mkv")" new
grep -v "usb-USB-UUID" "$T/mounts" >"$T/m.n"; cat "$T/m.n" >"$T/mounts"
# in use by the box somewhere else: left alone
echo "$T/dev/sdb1 /home/mythtv/storage2 exfat rw" >>"$T/mounts"
out=$(run media); rc=$?
check "drive in use refused" "$rc:$(echo "$out" | grep -c 'in use by the box')" "1:1"
grep -v "storage2" "$T/mounts" >"$T/m.n"; cat "$T/m.n" >"$T/mounts"
# NTFS that will not open: the Windows hint, the mount point removed
sed -i "s#^$T/dev/sdb1 exfat#$T/dev/sdb1 ntfs#" "$T/devs"
out=$(FAKE_MOUNT_FAIL=1 run media); rc=$?
check "drive that will not open exit" "$rc" 1
has "Windows hint" "$out" "Safely Remove"
check "mount point removed after failure" "$([ -e "$T/media/chewbox-usb" ] && echo y)" ""
# NTFS on a box without ntfs-3g: the kernel's ntfs3 driver
: >"$T/calls.log"
out=$(FAKE_MOUNT_NEEDS_NTFS3=1 run media); rc=$?
check "NTFS through ntfs3 exit" "$rc" 0
has "NTFS through ntfs3" "$(cat "$T/calls.log")" "mount -t ntfs3 -o rw,uid="
sed -i "s#^$T/dev/sdb1 ntfs#$T/dev/sdb1 exfat#" "$T/devs"
# a drive formatted with an EFI partition beside the data: one drive, its data partition
rm "$T/byid"/usb-Backup_Drive_123-*
ln -s "$T/dev/sde1" "$T/byid/usb-Mac_Drive-0:0-part1"; ln -s "$T/dev/sde2" "$T/byid/usb-Mac_Drive-0:0-part2"
printf '%s vfat 209715200 EFI\n%s exfat 2000189184000 DATA\n' "$T/dev/sde1" "$T/dev/sde2" >>"$T/devs"
: >"$T/calls.log"
out=$(FAKE_USB_FS=exfat run media); rc=$?
check "EFI plus data drive exit" "$rc" 0
has "EFI plus data drive: the data partition" "$(cat "$T/calls.log")" "mount -o rw,uid=.* $T/dev/sde2 "
rm "$T/byid"/usb-Mac_Drive-*
ln -s "$T/dev/sdb1" "$T/byid/usb-Backup_Drive_123-0:0-part1"
sed -i "s#^$T/dev/sdb1 exfat#$T/dev/sdb1 ntfs#" "$T/devs"
# two drives
ln -s "$T/dev/sdd1" "$T/byid/usb-Other-0:0-part1"; echo "$T/dev/sdd1 vfat 32000000000 OTHER" >>"$T/devs"
out=$(run media); rc=$?
show "media, two drives" "$out"
check "two drives refused" "$rc:$(echo "$out" | grep -c 'more than one USB drive')" "1:1"

# ---- a user who may not read every file: the file is named in notes.txt, the backup completes
rm -rf "$B"; mkdir -p "$B"
echo secret >"$H/.root-only"; chmod 600 "$H/.root-only"
asuser=(); ok=y
if [ "$(id -u)" = 0 ]; then      # root reads everything: run as nobody, the file stays root's
  chown -R nobody "$T"; chown root "$H/.root-only"
  asuser=(setpriv --reuid=65534 --regid=65534 --clear-groups env HOME="$H")
  "${asuser[@]}" test -r "$S" || { ok=""; echo "(skipped the unreadable-file tests: user nobody cannot reach $T; run with TMPDIR=/tmp)"; }
else
  chmod 000 "$H/.root-only"
fi
if [ -n "$ok" ]; then
out=$("${asuser[@]}" bash "$S" settings </dev/null 2>&1); rc=$?
check "unreadable file: backup completes" "$rc" 0
D=$(newest)
has "unreadable file: said" "$out" "home settings: .*unreadable left out, see notes.txt"
has "unreadable file: named in notes" "$(cat "$D/notes.txt")" ".root-only"
hasnt "unreadable file: not in the part" "$(members "$D/home-settings.tar.gz")" ".root-only"
fi
[ "$(id -u)" = 0 ] && chown -R root "$T"
chmod 600 "$H/.root-only" 2>/dev/null

echo "backup: $pass passed, $fail failed"
[ "$fail" = 0 ]
