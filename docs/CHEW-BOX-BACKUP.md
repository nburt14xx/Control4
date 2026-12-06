# Chew Box: backing up the Modulus box

`chew-box/scripts/chewbox-backup.sh`, version 1.0.0. One file, no install needed: it runs from
wherever it is copied. It is also in the bundle, installed to `~/chewbox/bin`.

## What is at risk

| Disk | What is on it |
|---|---|
| System disk (`/dev/nvme0n1p3`, 109 GB, 20 GB used) | The box's programs (`/opt/System`), system settings (`/etc`), the home folder: MythTV settings, browser profiles with the streaming sign-ins, Chew Box |
| Storage disk (`/dev/mapper/vg1-lv1`, 17 TB, 130 GB used) | Films, shows, recordings, music, photos; **the MythTV database's files** (`storage/Db`); the box's own database snapshots (`storage/DbBackups`) |

The box makes its own database snapshots (its `dbsnapshot` tool), but onto the storage disk,
beside the database itself. If that disk fails, the films, the database and its snapshots are lost
together. Nothing is copied off the box today.

## The plan: three layers

1. **Settings backup**: the database and every setting. A few minutes; `check` shows the size
   beforehand (mostly the browser profiles). It goes to `storage/ChewBoxBackups`, then a copy goes
   to your PC. Run it now, and after any big
   change.
2. **Media copy** to a USB drive (exFAT or NTFS, 256 GB or more for today's 130 GB). Takes
   the films, recordings and a fresh settings backup. The first copy can take an hour or more; later
   runs copy only what is new. Once a month, or after recording something you want to keep.
3. **System disk** (optional): every file of the system disk plus its partition layout (20 GB
   used today, less once compressed). Puts the box back on a new disk after a disk failure. Run it once now and
   again after a box update.

What the script does and doesn't do:

- It reads the box at idle priority, so a recording or a film playing is not disturbed.
- It writes only its own new folder. It deletes nothing, stops nothing and changes no setting.
- The media copy opens the USB drive and closes it at the end.
- A backup holds the streaming apps' sign-ins and the box's settings, so keep it private.

## First time: settings backup, now (before installing anything else)

On the PC:

```bash
pscp chewbox-backup.sh mythtv@192.168.1.72:
```

```bash
plink -ssh mythtv@192.168.1.72
```

On the box:

```bash
bash ~/chewbox-backup.sh check
```

`check` writes nothing. It shows:

- the storage folder and the free space on it;
- whether the box's database tool is there;
- the size of each part;
- whether sudo asks for a password;
- the USB drives plugged in;
- the backups made so far.

```bash
bash ~/chewbox-backup.sh settings
```

- **Pass:** each part ends in `ok` and the last lines are `Done: <size> in
  /home/mythtv/storage/ChewBoxBackups/chewbox-backup-<date>-settings`, followed by the `pscp`
  line to copy it.
- **If it says `STOP`** (nothing was written) **or `NOT COMPLETE`:** send back the output. The
  folder ends in `-incomplete` and its `notes.txt` says what is missing. The database part fails
  if the database is not answering. A restart of the box (`/opt/System/bin/boot r`), then a second
  run, usually clears that.
- **Lines that say `unreadable left out, see notes.txt`** are expected for `/etc` (files only root
  may read). The system backup has those.

Copy it to the PC: the line the script prints, run on the PC, for example:

```bash
pscp -r mythtv@192.168.1.72:/home/mythtv/storage/ChewBoxBackups/chewbox-backup-2026-12-06-2130-settings .
```

Check it, on the box (or on any Linux machine, inside the folder: `sha256sum -c SHA256SUMS`):

```bash
bash ~/chewbox-backup.sh verify /home/mythtv/storage/ChewBoxBackups/chewbox-backup-2026-12-06-2130-settings
```

- **Pass:** `OK: every file matches its checksum.`

## Media copy to a USB drive

1. Plug the drive into the box. If the TV asks what to do with the drive, choose nothing
   (Cancel). The script opens the drive itself.
2. On the box: `bash ~/chewbox-backup.sh check`. It should list the drive (`USB drive: /dev/sdX1
   (exfat, 1.8T)`). A FAT32 drive cannot hold a file of 4 GB or more; the script refuses one if any
   film is that big.
3. `bash ~/chewbox-backup.sh media`. It does the following:
   - finds the drive and opens it for writing (sudo). A drive with a small EFI partition beside its
     data counts as one drive (its data partition). NTFS works with or without ntfs-3g;
   - makes a settings backup, unless one is less than 12 hours old;
   - checks there is room;
   - copies into `chewbox-media/` on the drive, and closes the drive at the end.

   If the PuTTY window may close before it ends (the first copy is long), start it like this
   instead:
   ```bash
   nohup bash ~/chewbox-backup.sh media > ~/backup-media.log 2>&1 &
   ```
   Then watch with `tail -f ~/backup-media.log` (Ctrl+C stops the watching, not the copy).
- **Pass:** `Done: the media copy on the drive is up to date` and `The USB drive can be
  unplugged.`
- **`Done, but N files could not be copied`:** usually names the drive cannot hold (exFAT refuses
  `: ? " * < > |`). The list is in `chewbox-media/last-copy-problems.txt` on the drive; send it back.
- **Stopped part way** (window closed, Ctrl+C): run the same command again. Files already copied
  are not copied again; a file cut off part way is thrown away, never left in place of a good copy.
  The drive is closed either way.
- **`Films copied, but the settings backup did not complete`:** the films are on the drive but not a
  new database backup. Send back the output; once the database answers, run `media` again.
- **Check a copy against the box any time:** `bash ~/chewbox-backup.sh verify /media/chewbox-usb/chewbox-media`
  (with the drive opened), or simply run `media` again.

What the copy holds:

- `storage/`: the storage folder. It leaves out the database's live files (the settings backup has
  the database), the live-TV buffer and the trash.
- `home-Downloads/`: `~/Downloads`.
- `media-links.txt`: the box's `Movies` folder is links. They are kept as links where the drive can
  hold them, and listed here either way.
- The script itself and a `README.txt` saying how to put files back.

Nothing on the drive is deleted. A film removed from the box stays on the drive.

## System disk (optional)

```bash
bash ~/chewbox-backup.sh system
```

It makes the same settings backup, plus:

- `system-disk.tar.gz`: every file of the system disk, read as root, with owners, permissions and
  extended attributes. Temporary files, the system journal, the swap file and caches are left out.
- `system-disk-partitions.sfdisk` and `system-disk-layout.txt`: the disk's partition table, UUIDs,
  mounts and the root filesystem's features.
- An exact image of each small partition (EFI); a big partition other than root, as its files.

It refuses to write onto the system disk itself. The storage disk (the default) is fine, and the
next media copy takes it to the USB drive.

## Putting things back

Each backup has a `RESTORE.txt` written for that box. In short:

- **One file**: `tar -xzf home-settings.tar.gz -C /tmp/r ./.scripts.cfg`, compare, copy into place.
- **The database** (replaces it whole, the box's own way):
  1. `/opt/System/bin/mb0`
  2. `(echo "SET autocommit = 0;"; gunzip -c database-mythconverg.sql.gz; echo "COMMIT;") | /opt/System/bin/Mysql -l`
  3. `/opt/System/bin/mb1`
- **All settings** on a reset box: the database first, then `tar -xzpf home-settings.tar.gz -C
  /home/mythtv` and `sudo tar -xzpf box-programs.tar.gz -C /opt/System`.
- **A new system disk**, from a live USB stick of the same Ubuntu release as the box (a newer one
  can make a filesystem the box's boot loader cannot read):
  1. Partition the disk like the old one (`sfdisk`).
  2. Put the small partitions back with `dd`.
  3. Make the root filesystem with the same UUID (`mkfs.ext4 -U`).
  4. Unpack `system-disk.tar.gz` onto it.

  The storage disk is not touched by any of this.
- **Media**: `rsync -rt -l --ignore-existing <drive>/chewbox-media/storage/ /home/mythtv/storage/`
  copies back what is missing. It never replaces a file the box has, and deletes nothing.

## Undo and space

There is nothing to undo: the script only adds folders. Old backups can go with `rm -r
/home/mythtv/storage/ChewBoxBackups/chewbox-backup-<date>-<kind>`; `check` lists them with their
sizes.

## How it was checked

`chew-box/test/test_backup.sh` (186 checks) runs it on a fake box. The fake box has:

- a home folder with browser caches, a pipe and a socket;
- a storage folder with films, links, the database's live files, the live-TV buffer and the trash;
- a stand-in for the box's dump tool;
- stand-ins for sudo, the disks and the USB drives.

The checks cover:

- `check` writes nothing;
- each part's contents and what is left out;
- a part that comes out empty, a disk read error, sudo refusing the system part: each is FAILED,
  never `ok`;
- a backup folder inside the home folder (named as `~` or `.`): the settings stay in, the backups
  stay out;
- checksums and private permissions;
- a database that is down, or a dump that does not finish;
- no room, a second run in the same minute, another run holding the lock, a stop part way;
- the system disk, and the refusal to write it onto itself;
- media to a folder, on a second run, without room, onto FAT32 with a big film, into the storage
  folder itself (refused), and with the database down (not `Done`);
- USB drives: none, an LVM disk, one not open, one the box opened read-only, one already
  writable, one the box uses elsewhere, NTFS that will not open, NTFS without ntfs-3g, an EFI
  partition beside the data, two drives, a stop mid-copy;
- `~/Downloads` as a link into the storage folder (not copied twice);
- a file mythtv may not read.

An independent review of the script found these cases: the empty part, the read error and the sudo
refusal; the backup folder in the home folder; the copy into the storage folder and with the
database down; NTFS without ntfs-3g and the EFI partition. Each has a check that failed before its fix.

Not checked on the box yet:

- the real drive names and mounts;
- the box's `Mysqldump`;
- the sizes.

The first `check` and `settings` runs show these.
