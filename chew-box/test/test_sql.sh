#!/bin/bash
# The Chew Box player's database statements on a real MariaDB (the database family the
# box runs): saving a place, clearing one, a TV recording's own mark, the next episodes.
# A server of its own in a temporary folder, with the MythTV tables these use, and a
# stand-in for the box's Mysql wrapper (SQL on stdin, stops at the first error, its
# " v " rewrite). The helper's own functions run against it.
# Run: bash chew-box/test/test_sql.sh   (needs mariadbd, mariadb-install-db; skips without)
set -u
HERE=$(cd "$(dirname "$0")" && pwd)
CTL="$HERE/../scripts/chewbox-ctl.sh"
export PATH=$PATH:/usr/sbin:/usr/local/sbin
for t in mariadbd mariadb-install-db mariadb; do
  command -v "$t" >/dev/null 2>&1 || { echo "test_sql: $t missing, skipped"; exit 0; }
done
T=$(mktemp -d)
SOCK="$T/s.sock"
cleanup() {
  [ -s "$T/m.pid" ] && kill "$(cat "$T/m.pid")" 2>/dev/null
  for _ in $(seq 1 50); do [ -S "$SOCK" ] || break; sleep 0.1; done
  rm -rf "$T"
}
[ -n "${KEEP:-}" ] || trap cleanup EXIT
fail=0; pass=0
check() { if [ "$2" = "$3" ]; then pass=$((pass+1)); else fail=$((fail+1)); echo "FAIL $1: expected [$3] got [$2]"; fi; }

mariadb-install-db --no-defaults --datadir="$T/data" --user="$(id -un)" >"$T/install.log" 2>&1 ||
  { echo "test_sql: mariadb-install-db failed, skipped"; cat "$T/install.log" | tail -3; exit 0; }
mariadbd --no-defaults --datadir="$T/data" --user="$(id -un)" --skip-networking --socket="$SOCK" \
  --pid-file="$T/m.pid" --log-error="$T/err.log" --sql-mode=STRICT_TRANS_TABLES >/dev/null 2>&1 &
for _ in $(seq 1 150); do mariadb --socket="$SOCK" -e 'select 1' >/dev/null 2>&1 && break; sleep 0.2; done
mariadb --socket="$SOCK" -e 'select 1' >/dev/null 2>&1 || { echo "test_sql: server did not start, skipped"; tail -3 "$T/err.log"; exit 0; }
q() { mariadb --socket="$SOCK" -D mythconverg -N -e "$1"; }

# ---- MythTV's tables, as far as the helper uses them
mariadb --socket="$SOCK" <<'SQL'
CREATE DATABASE mythconverg CHARACTER SET utf8mb3;
USE mythconverg;
CREATE TABLE bookmarkdb (type varchar(64) NOT NULL DEFAULT '', signature varchar(128) NOT NULL DEFAULT '', data varchar(16000) NOT NULL DEFAULT '', hostname varchar(64) DEFAULT NULL, KEY signature (signature,hostname)) ENGINE=MyISAM DEFAULT CHARSET=utf8mb3;
CREATE TABLE recordedmarkup (chanid int unsigned NOT NULL DEFAULT 0, starttime datetime NOT NULL, mark mediumint unsigned NOT NULL DEFAULT 0, type tinyint NOT NULL DEFAULT 0, data int unsigned DEFAULT NULL, PRIMARY KEY (chanid,starttime,type,mark)) ENGINE=MyISAM DEFAULT CHARSET=utf8mb3;
CREATE TABLE filemarkup (filename text NOT NULL, mark mediumint unsigned NOT NULL DEFAULT 0, `offset` bigint unsigned DEFAULT NULL, type tinyint NOT NULL DEFAULT 0, KEY filename (filename(255))) ENGINE=MyISAM DEFAULT CHARSET=utf8mb3;
CREATE TABLE recorded (chanid int unsigned NOT NULL DEFAULT 0, starttime datetime NOT NULL, title varchar(128) NOT NULL DEFAULT '', season smallint NOT NULL DEFAULT 0, episode smallint NOT NULL DEFAULT 0, basename varchar(255) NOT NULL DEFAULT '', recordedid int unsigned NOT NULL AUTO_INCREMENT, PRIMARY KEY (chanid,starttime), UNIQUE KEY recordedid (recordedid)) ENGINE=MyISAM DEFAULT CHARSET=utf8mb3;
CREATE TABLE videometadata (intid int unsigned NOT NULL AUTO_INCREMENT, title varchar(128) NOT NULL, subtitle text NOT NULL, season smallint unsigned NOT NULL DEFAULT 0, episode smallint unsigned NOT NULL DEFAULT 0, inetref varchar(255) NOT NULL DEFAULT '', category int unsigned NOT NULL DEFAULT 0, filename text NOT NULL, hash varchar(128) NOT NULL, PRIMARY KEY (intid)) ENGINE=MyISAM DEFAULT CHARSET=utf8mb3;
INSERT INTO videometadata (intid,title,subtitle,season,episode,inetref,filename,hash) VALUES
 (10,'Love Hard','',0,0,'','Movies/Love Hard.mkv','h10'),
 (11,'Elf','',0,0,'','Movies/Elf.mkv','h11'),
 (22,'The Show','',1,2,'tvdb_1','Series/DVR/1051_20261101200000.ts','h22'),
 (23,'The Show','',1,3,'tvdb_1','Series/DVR/1051_20261108200000.ts','h23'),
 (24,'The Show','',1,4,'','Series/The Show/s1e4.mkv','h24'),
 (25,'The Show','',2,1,'tvdb_1','Series/The Show/s2e1.mkv','h25'),
 (26,'The Show','',1,5,'00000000','Series/The Show/s1e5.mkv','h26'),
 (27,'The Show','',1,6,'ttvdb4.py_1','Series/The Show/s1e6.mkv','h27'),
 (31,'The Show','',1,3,'tvdb_2','Series/Other Show/s1e3.mkv','h31'),
 (40,'The Show','',0,1,'tvdb_1','Series/The Show/special.mkv','h40'),
 (41,'The Show','',0,2,'tvdb_1','Series/The Show/special2.mkv','h41'),
 (50,'Tonight','',0,0,'','Series/DVR/1051_20261203.ts','h50'),
 (60,'No Hash','',0,0,'','Movies/nh.mkv','');
INSERT INTO recorded (chanid,starttime,title,season,episode,basename,recordedid) VALUES
 (1051,'2026-11-01 20:00:00','The Show',1,2,'1051_20261101200000.ts',5),
 (1051,'2026-11-08 20:00:00','The Show',1,3,'1051_20261108200000.ts',6),
 (1051,'2026-11-01 23:00:00','Tonight',0,0,'1051_20261101.ts',7),
 (1051,'2026-12-03 23:00:00','Tonight',0,0,'1051_20261203.ts',8);
INSERT INTO recordedmarkup VALUES (1051,'2026-11-01 20:00:00',600,2,NULL),(1051,'2026-11-01 20:00:00',12345,9,NULL),
 (1051,'2026-11-01 23:00:00',53946,2,NULL),(1051,'2026-11-08 20:00:00',700,2,NULL),(1051,'2026-11-08 20:00:00',5,9,NULL);
INSERT INTO bookmarkdb VALUES ('Video','h11','1@@@123@@@3@@@/myth/Elf.mkv@@@devhostname@@@x@@@24@@@/p@@@','devhostname'),
 ('Blu-Ray','h10','olddisc','devhostname'),
 ('Video','h22','8@@@NULL@@@2@@@Series/DVR/1051_20261101200000.ts@@@devhostname@@@x@@@29.97@@@/p@@@','devhostname'),
 ('Video','h50','1@@@NULL@@@2@@@Movies/Other Name.mkv@@@devhostname@@@x@@@24@@@p@@@','devhostname');
INSERT INTO filemarkup VALUES ('Movies/Love Hard.mkv',1200,NULL,2),('Movies/Love Hard.mkv',99,NULL,9),
 ('Series/DVR/1051_20261101200000.ts',900,NULL,2),('Series/DVR/1051_20261101200000.ts',901,NULL,4),('Movies/Other Name.mkv',50,NULL,2);
SQL

# ---- the box's Mysql wrapper, as far as it matters here
mkdir -p "$T/bin" "$T/state"
cat >"$T/bin/Mysql" <<EOF
#!/bin/bash
opts=(); sql=""
for a in "\$@"; do case "\$a" in -f) ;; -*) opts+=("\$a") ;; *) sql="\$a" ;; esac; done
case "\$sql" in select*|delete*|insert*|update*|replace*) ;; *) echo "not a query" >&2; exit 1 ;; esac
sql=\$(printf '%s' "\$sql" | sed 's/ v / videometadata /g')
printf '%s\n' "\$sql" >>"$T/sql.log"
printf '%s\n' "\$sql" | mariadb --socket="$SOCK" -D mythconverg "\${opts[@]}"
EOF
chmod +x "$T/bin/Mysql"
n=$(grep -n '^case "\$1 \$2" in' "$CTL" | cut -d: -f1)
head -n $((n - 1)) "$CTL" >"$T/fns.sh"
run() {  # bash using the helper's functions
  CHEWBOX_STATE="$T/state" CHEWBOX_STORAGE="$T/storage" PATH="$T/bin:$PATH" \
    bash -c 'source "$1"; export PATH="$2:$PATH"; plog() { :; }; probe_video() { echo "59.940 progressive"; }; eval "$3"' _ "$T/fns.sh" "$T/bin" "$1"
}
hex() { printf '%s' "$1" | od -An -v -tx1 | tr -d ' \n'; }
video() { q "select data from bookmarkdb where signature='$1' and type='Video'"; }
marks() { q "select concat_ws(' ', date_format(starttime,'%d%H'), type, mark) from recordedmarkup order by starttime, type, mark" | tr '\n' ','; }

# ---- saving a place (bm_save)
P="/home/mythtv/storage/Stream Recordings/Love Hard.mkv"
check "save: answer" "$(run "bm_save 10 600 23.976 '$P'; echo \$?")" 0
check "save: a new record, MythTV's name in the middle, the path last" "$(video h10 | sed 's/@@@[0-9]*:[0-9]* [A-Za-z]* [0-9]* [0-9]*@@@/@@@T@@@/')" \
  "14385@@@NULL@@@2@@@Movies/Love Hard.mkv@@@devhostname@@@T@@@23.976@@@$P@@@"
check "save: other kinds of record kept" "$(q "select data from bookmarkdb where signature='h10' and type='Blu-Ray'")" olddisc
run "bm_save 10 700 23.976 '$P'"
check "save again: one record, the new place" "$(video h10 | cut -d@ -f1)" 16783
run 'bm_save 10 800 23.976 "$(printf "/x/bad\xff\xfe.mkv")"'
check "save: a path the database can't hold: MythTV's name instead" "$(video h10 | awk -F'@@@' '{ print $1 "|" $8 }')" "19180|Movies/Love Hard.mkv"
run 'bm_save 10 900 23.976 "$(printf "/x/smile\xf0\x9f\x98\x80.mkv")"'
check "save: a 4-byte character: MythTV's name instead" "$(video h10 | awk -F'@@@' '{ print $1 "|" $8 }')" "21578|Movies/Love Hard.mkv"
run 'bm_save 23 130 29.97 "$(printf "/x/caf\xc3\xa9.ts")"'
check "save: an accented name kept as it is" "$(q "select hex(substring_index(substring_index(data,'@@@',-2),'@@@',1)) from bookmarkdb where signature='h23'")" \
  "$(hex "$(printf '/x/caf\xc3\xa9.ts')" | tr a-f A-F)"
run "bm_save 11 100 24 /x/Elf.mkv"
check "save: the box's earlier middle kept" "$(video h11 | awk -F'@@@' '{ print $1 "|" $2 "|" $3 "|" $4 "|" $5 }')" "2400|123|3|/myth/Elf.mkv|devhostname"
check "save: an item with no hash: nothing written" "$(run "bm_save 60 100 24 /x/nh.mkv"; q "select count(*) from bookmarkdb where signature=''")" 0
# the same place saved again within the minute (a save that went partly through, tried
# again): one record, not two the same (the box's own restore reads every one)
run "bm_save 11 200 24 /x/Elf.mkv; bm_save 11 200 24 /x/Elf.mkv"
check "save: the same twice in a minute: one record" "$(q "select count(*) from bookmarkdb where signature='h11' and type='Video'")" 1

# ---- a TV recording's own mark (recordedmarkup type 2), matched by the file's name
D=/home/mythtv/storage/Series/DVR/1051_20261101200000.ts
before="0120 9 12345,0123 2 53946,0820 2 700,0820 9 5,"
check "recording: answer" "$(run "bm_save 22 300 29.97 $D y; echo \$?")" 0
check "recording: its mark replaced; its other marks, other recordings kept" "$(marks)" "0120 2 8991,$before"
run "bm_save 22 300 29.97 $D y"
check "recording: saved twice the same: still one" "$(marks)" "0120 2 8991,$before"
check "recording: a file that is no recording: nothing" "$(run "bm_save 22 310 29.97 /x/none.ts y; echo \$?"; marks)" "0
0120 2 8991,$before"
run "bm_save 22 600000 60 $D y"
check "recording: a mark past MythTV's column: left as it was" "$(marks)" "0120 2 8991,$before"
# the question at the play's start got no answer ("?"): the save asks by the file's name
run "bm_save 22 400 29.97 $D '?'"
check "recording not known: saved as its mark too" "$(marks)" "0120 2 11988,$before"
run "bm_save 22 410 29.97 /x/none.ts '?'"
check "recording not known, and none: nothing" "$(marks)" "0120 2 11988,$before"
run "bm_save 22 300 29.97 $D y"

# ---- the queue: a recording's own mark is where it starts (player_dvr)
mkdir -p "$T/state/player"
printf '0\t22\t0\t29.970\t-\t-/-\t/s/DVR/1051_20261101200000.ts\n1\t23\t0\t-\t-\t-/-\t/s/DVR/1051_20261108200000.ts\n2\t24\t45\t-\t-\t-/-\t/s/The Show/s1e4.mkv\n3\t50\t0\t29.970\t-\t-/-\t/s/DVR/1051_20261101.ts\n' >"$T/state/player/list"
run "player_dvr resume"
check "queue: recordings marked, each from its own mark" "$(cut -f2,3,5 "$T/state/player/list" | tr '\t\n' ' |')" \
  "22 300 y|23 11 y|24 45 -|50 1800 y|"
check "queue: the recordings' own marks kept with the list" "$(cut -f2,6 "$T/state/player/list" | tr '\t\n' ' |')" \
  "22 -/8991|23 -/700|24 -/-|50 -/53946|"
# the marks of an item now, as a kept place is checked against them (item_marks)
check "marks now: a recording (the box's record, its own mark)" "$(run "item_marks 22 /s/DVR/1051_20261101200000.ts y")" "8991/8991"
check "marks now: no record, not a recording" "$(run "item_marks 24 '/s/The Show/s1e4.mkv' -")" "-/-"
check "marks now: not known a recording, and not one" "$(run "item_marks 11 /x/Elf.mkv '?'")" "4800/-"
check "marks now: an item gone" "$(run "item_marks 999 /x/none.mkv y")" "-/-"
printf '0\t22\t0\t29.970\t-\t-/-\t/s/DVR/1051_20261101200000.ts\n' >"$T/state/player/list"
run "player_dvr start"
check "queue: start over: the first from the start" "$(cut -f2,3,5 "$T/state/player/list" | tr '\t\n' ' |')" "22 0 y|"

# ---- clearing a place (forget_position)
run "forget_position 22 $D"
check "clear: the recording's mark gone, its other marks kept" "$(marks)" "$before"
check "clear: MythTV's own file mark gone, its other kinds kept" "$(q "select concat(mark,'/',type) from filemarkup where filename like 'Series/DVR/1051_20261101200000.ts'")" "901/4"
check "clear: the box's record gone" "$(q "select count(*) from bookmarkdb where signature='h22'")" 0
run "forget_position 23"
check "clear: no file: the one recording of that episode" "$(marks)" "0120 9 12345,0123 2 53946,0820 9 5,"
q "insert into recorded (chanid,starttime,title,season,episode,basename,recordedid) values (1052,'2026-11-09 20:00:00','The Show',1,3,'1052_20261109200000.ts',9); insert into recordedmarkup values (1051,'2026-11-08 20:00:00',700,2,NULL),(1052,'2026-11-09 20:00:00',800,2,NULL)"
run "forget_position 23"
check "clear: two recordings of the episode: neither touched" "$(q "select count(*) from recordedmarkup where type=2")" 3
run "forget_position 50"
check "clear: an unnumbered show: no recording found by title" "$(q "select count(*) from recordedmarkup where type=2")" 3
check "clear: by the name in the box's record too" "$(q "select count(*) from filemarkup where filename='Movies/Other Name.mkv'")" 0
run "forget_position 10"
check "clear: a film's file marks, not other kinds" "$(q "select concat(mark,'/',type) from filemarkup where filename='Movies/Love Hard.mkv'")" "99/9"
check "clear: every record of the item" "$(q "select count(*) from bookmarkdb where signature='h10'")" 0
check "clear: answer" "$(run "forget_position 11; echo \$?")" 0

# ---- the next episodes (player_session's queue question) and the item itself
qq=$(sed -n 's/^ *rows=\$(db -N "\(select .*from videometadata vm, videometadata cur where .*\)" 2>\/dev\/null)$/\1/p' "$CTL")
queue() { q "$(sed "s/\$id/$1/g; s/\$PLAYER_QUEUE/20/g" <<<"$qq")" | cut -d $'\037' -f1 | tr '\n' ' '; }
check "next: found in the helper" "$([ -n "$qq" ] && echo yes)" yes
check "next: the show's later episodes, not another show's of that name" "$(queue 22)" "23 24 26 27 25 "
check "next: no id of its own: all of that name" "$(queue 24)" "26 27 25 "
check "next: another show of that name: its own and unnamed ones" "$(queue 31)" "24 26 "
check "next: specials: the next special only" "$(queue 40)" "41 "
check "next: a film: none" "$(queue 10)" ""
rq=$(sed -n 's/^ *q="\(select concat_ws(char(31), vm.intid, .* from videometadata vm where vm.intid=\$id\)"$/\1/p' "$CTL")
check "item: found" "$(q "${rq//\$id/22}" | tr '\037' '|')" "22|Series/DVR/1051_20261101200000.ts|1|2|"
check "item: none" "$(q "${rq//\$id/999}")" ""

check "no alias ' v ' (the box's wrapper rewrites it)" "$(grep -c 'videometadata videometadata' "$T/sql.log")" 0

echo "test_sql: $pass passed, $fail failed"
[ "$fail" = 0 ]
