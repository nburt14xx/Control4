#!/bin/bash
# =====================================================================
# Chew Box (Modulus M2) — quality diagnostics  [READ-ONLY]
# Run on the box.  Gathers display / GPU / codec / recording / audio /
# server facts so we know exactly what quality is achievable and where
# anything is being left on the table.  Changes nothing.
# =====================================================================
export DISPLAY=:0
line(){ echo; echo "========== $* =========="; }

line "MACHINE (what hardware this really is)"
echo "model: $(cat /sys/class/dmi/id/sys_vendor 2>/dev/null) $(cat /sys/class/dmi/id/product_name 2>/dev/null) / board $(cat /sys/class/dmi/id/board_name 2>/dev/null)"
echo "box config says: $(grep -hE '^(sysmodel|swmodel)=' /home/mythtv/.scripts.cfg /etc/scripts.cfg 2>/dev/null | tr '\n' ' ')"   # read from the config: the box's hwconfig tool can write files
echo "os: $(. /etc/os-release 2>/dev/null; echo "$PRETTY_NAME") / kernel $(uname -r)"
echo "cpu: $(grep -m1 'model name' /proc/cpuinfo | cut -d: -f2-) / $(nproc) threads / max $(cat /sys/devices/system/cpu/cpu0/cpufreq/cpuinfo_max_freq 2>/dev/null) kHz / governor $(cat /sys/devices/system/cpu/cpu0/cpufreq/scaling_governor 2>/dev/null)"
free -h 2>/dev/null | sed -n 1,3p
echo "--- disks (type, size, spinning=1) and free space ---"
lsblk -d -o NAME,MODEL,SIZE,ROTA,TRAN 2>/dev/null
df -h / /home/mythtv/storage 2>/dev/null | sort -u
echo "--- network link ---"
for n in /sys/class/net/*; do [ -e "$n/device" ] && echo "$(basename "$n"): $(cat "$n/operstate" 2>/dev/null) $(cat "$n/speed" 2>/dev/null) Mb/s"; done
echo "--- temperatures ---"
for z in /sys/class/thermal/thermal_zone*; do [ -r "$z/temp" ] && echo "$(cat "$z/type" 2>/dev/null): $(( $(cat "$z/temp") / 1000 )) C"; done 2>/dev/null | head -8

line "DISPLAY / OUTPUT RESOLUTION"
xrandr --current 2>/dev/null | grep -E '\bconnected|\*' || echo "(xrandr unavailable)"

line "GPU + HARDWARE CODEC SUPPORT"
lspci -nn 2>/dev/null | grep -iE 'vga|display|3d' || echo "(lspci unavailable)"
echo "--- VAAPI decode/encode profiles (what the GPU can do in hardware) ---"
if command -v vainfo >/dev/null 2>&1; then
  vainfo 2>/dev/null | grep -iE 'VAProfile(H264|HEVC|VP9|AV1|MPEG2)' | sort -u || echo "(vainfo returned nothing)"
else echo "(vainfo not installed)"; fi
echo "--- OpenGL renderer ---"
command -v glxinfo >/dev/null 2>&1 && glxinfo -B 2>/dev/null | grep -iE 'renderer|OpenGL version' || echo "(glxinfo not installed)"

echo "--- GPU driver in use ---"
lspci -k 2>/dev/null | grep -iA3 -E 'vga|display|3d' | grep -iE 'vga|display|3d|driver in use'
echo "--- hardware ENCODE (what recording can use) and DECODE entry points ---"
command -v vainfo >/dev/null 2>&1 && vainfo 2>/dev/null | grep -E 'VAEntrypoint(EncSlice|EncSliceLP|VLD)' | sort | uniq -c | sort -rn | head -40
command -v nvidia-smi >/dev/null 2>&1 && nvidia-smi --query-gpu=name,memory.total,driver_version --format=csv 2>/dev/null

line "WHICH RECORDER THIS BOX USES"
echo "gpu-screen-recorder: $(command -v gpu-screen-recorder gsr 2>/dev/null | head -1 || true)"
echo "simplescreenrecorder: $(command -v simplescreenrecorder 2>/dev/null || true)"
grep -nE '^(vcodec|acodec|cfmt|crange|maxrecnum)=|srecqual' /opt/System/bin/modbrowser 2>/dev/null | head -8
grep -n 'srecqual' /home/mythtv/.scripts.cfg /etc/scripts.cfg 2>/dev/null
echo "recording right now: $(pgrep -af 'gsr-record|gpu-screen-recorder|simplescreenrecorder' 2>/dev/null | head -3)"
echo "(run this script again DURING a recording: the load line below then shows what one recording costs)"

line "CPU / MEMORY / LOAD (UI snappiness context)"
echo "cores: $(nproc 2>/dev/null)"; free -h 2>/dev/null | head -2; echo "loadavg: $(cat /proc/loadavg 2>/dev/null)"

line "GROUND TRUTH: what a real recording actually contains"
STF=$(grep -h '^storagef=' /home/mythtv/.scripts.cfg /etc/scripts.cfg 2>/dev/null | head -1 | cut -d'"' -f2)
STF=${STF:-/home/mythtv/storage}
# bounded and low priority: never walk the whole disk (this also runs during a recording)
REC=$(timeout 20 nice ionice -c3 find "$STF/Stream Recordings" "$STF/Top/Stream Recordings" -xdev -type f \( -iname '*.mkv' -o -iname '*.mp4' \) -printf '%T@ %p\n' 2>/dev/null | sort -rn | head -1 | cut -d' ' -f2-)
if [ -n "$REC" ]; then
  echo "file: $REC"
  if command -v ffprobe >/dev/null 2>&1; then
    ffprobe -v error -show_entries stream=codec_type,codec_name,width,height,r_frame_rate,channels,channel_layout,bit_rate -of default=noprint_wrappers=1 "$REC"
  elif command -v mediainfo >/dev/null 2>&1; then
    mediainfo "$REC" | grep -iE 'Format|Width|Height|Frame rate|Channel|Bit rate' | head -20
  else echo "(no ffprobe/mediainfo)"; fi
else echo "(no Stream Recordings file found to probe)"; fi

line "STREAMING-RECORD CAPTURE SETTINGS"
echo "--- M2: gpu-screen-recorder (quality setting 0-8, last command the box ran) ---"
grep -h '^srecqual=' /home/mythtv/.scripts.cfg /etc/scripts.cfg 2>/dev/null | head -2
grep -h 'gsr-record' /.t/modbrowser.log 2>/dev/null | grep -E 'timeout|cmd' | tail -2 | cut -c1-300
G=$(ls -t /tmp/gsr.*.log 2>/dev/null | head -1); [ -n "$G" ] && { echo "### $G"; tail -5 "$G" | cut -c1-200; }
echo "--- recording leftovers (a recording that ended badly leaves these; the room stays silent while"
echo "    an SRecord sink holds an app's sound) ---"
echo "recorders running now: $(pgrep -fc '/tmp/gsr-record' 2>/dev/null)"
pactl list modules short 2>/dev/null | grep SRecord
atq 2>/dev/null | head -5
for v in /tmp/.srecvars.*; do [ -f "$v" ] && grep -q 'recstart="[0-9]' "$v" && echo "$v says recording (recstart set)"; done
echo "--- older models: SimpleScreenRecorder config / profile ---"
for f in /home/mythtv/.ssr/settings.conf /home/mythtv/.config/simplescreenrecorder/* ; do
  [ -f "$f" ] && { echo "### $f"; grep -iE 'width|height|frame_rate|video_bit|video_codec|audio_codec|audio_channels|scaling|video_scaled' "$f"; }
done 2>/dev/null
echo "--- quality vars referenced by srecord.sh ---"
grep -nE 'HBpreset=|quality|fast1080|fast720|HQ |video_scaled_w|video_scaled_h|framerate|SSR|simplescreenrecorder' /opt/System/bin/srecord.sh 2>/dev/null | head -20

line "AUDIO: sink + capture channel count"
if command -v pactl >/dev/null 2>&1; then
  pactl list sinks short 2>/dev/null
  pactl list sinks 2>/dev/null | grep -iE 'Name:|Sample Specification:|Channel Map:' | head -12
elif command -v wpctl >/dev/null 2>&1; then wpctl status 2>/dev/null | head -30
else echo "(no pactl/wpctl)"; fi

line ":6555 API SERVER — threading + how it's launched"
grep -nE 'ThreadingHTTPServer|HTTPServer\(|Thread\(|range\(' /opt/System/bin/SimpleHTTPServerMMS.py 2>/dev/null | head
echo "(expect 20 listener threads sharing one socket = requests run in parallel)"

line "EPISODE-BROWSER SPEEDUP CHECK: can the list query return season/episode?"
grep -nE 'season|episode|subtitle|fieldlist|SELECT|select ' /opt/System/bin/vm-export-json.sh 2>/dev/null | grep -iE 'season|episode|subtitle|fieldlist' | head

echo; echo "========== END — paste all output back =========="
