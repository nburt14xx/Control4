# Chew Box: tonight's investigation (paste sheet)

Read-only: this installs nothing and changes no setting on the box. It writes
one report file per step in the box's home folder. About 25 minutes, most of
it waiting on a 5-minute test recording.

Afterwards you send me the eight report files. I revise the code from them,
then we install (runbook stage 2 onward) with the revised files.

Done on Dec 4 2026; the results are in the runbook's stage 1b. Section E
stays here for the next time MythTV restarts as a recording starts.

Each grey block is one paste. **PC** = a Command Prompt on your PC, in the
folder where you saved `chewbox-bundle.tgz`. **Box** = the session that
`plink` opens on the box.

---

## A. Copy the bundle and log in

**PC** (asks for the box password):
```
pscp chewbox-bundle.tgz mythtv@192.168.1.72:
```

**PC** (asks for it again):
```
plink -ssh mythtv@192.168.1.72
```

## B. Unpack (nothing is installed)

**Box:** keeps any earlier reports in a side folder, then unpacks:
```bash
mkdir -p ~/chewbox-old-investigation && mv ~/chewbox-investigation-*.txt ~/chewbox-old-investigation/ 2>/dev/null; mkdir -p ~/chewbox-pkg && tar xzf ~/chewbox-bundle.tgz -C ~/chewbox-pkg && grep -c CTLNEW ~/chewbox-pkg/bin/chewbox-investigate.sh
```
It should print `2`. That means you have the new version.

## C. The eight steps

Each step: first set up the situation on the TV, then paste the line. Each
paste ends with "Saved: ... Send this file back."

**1. Idle.** Nothing playing, the home screen showing.

**Box:**
```bash
bash ~/chewbox-pkg/bin/chewbox-investigate.sh
```

**2. Movie.** Start a movie from the library, let it play 30 seconds.

**Box:**
```bash
bash ~/chewbox-pkg/bin/chewbox-investigate.sh movie
```

**3. Web browser.** Stop the movie. Open the web browser (the home screen's Web
button, or the box's own menu) and wait 10 seconds.

**Box:**
```bash
bash ~/chewbox-pkg/bin/chewbox-investigate.sh browser
```
Then press Home to close it.

**4. App.** Open Netflix and play something for 30 seconds.

**Box:**
```bash
bash ~/chewbox-pkg/bin/chewbox-investigate.sh app
```

**5. Recording.** Leave Netflix playing, with the TV on and the sound up. Wait about
10 seconds after the app opened (the box ignores Record before then, and while the
app is silent), then press **Record** on the box's remote and answer its prompts:
- "Click OK to start recording Netflix": press **Edit**, never OK. OK fails
  on Netflix, Hulu and Tubi and closes every Chrome window, the home screen
  too. If that happens, restart the box (`/opt/System/bin/boot r`) and redo
  this step.
- Title: "[Enter New Title]" and type a short one, or keep the suggested one.
- Category: "[Movie]".
- Duration: **5** (minutes). In that list "1" means one **hour**.
- "Stream Recording Started" appears and the room should go quiet. Note if it
  doesn't. Then the box brings MythTV to the front at its list of apps; the
  app keeps recording behind it (seen Dec 4).

**Box:**
```bash
bash ~/chewbox-pkg/bin/chewbox-investigate.sh recording
```

**6. After.** Let the 5 minutes finish. On Dec 4 the box then closed the app
and the sound came back. Wait one more minute.

**Box:**
```bash
bash ~/chewbox-pkg/bin/chewbox-investigate.sh after
```

**7. Playing the new recording.** If Netflix is still open, press Home. Play
the recording you just made (home screen library, or the box's own
video list) and let it play 30 seconds.

**Box:**
```bash
bash ~/chewbox-pkg/bin/chewbox-investigate.sh mpv
```
Then stop it with the box's own remote. Note whether it actually stops.

**8. TV off.** Turn the TV and receiver off with their own remotes, wait 1 minute.

**Box:**
```bash
bash ~/chewbox-pkg/bin/chewbox-investigate.sh tvoff
```
Turn them back on.

## D. Send the reports back

**Box:** a check that all eight are there:
```bash
ls -la ~/chewbox-investigation-*.txt
```

Type `exit` to leave the box session. Then, on the **PC**:
```
pscp mythtv@192.168.1.72:chewbox-investigation-*.txt .
```

Drop the eight `.txt` files into the chat, along with your notes:
- did the room go quiet in step 5;
- did the box's remote stop the video in step 7;
- anything that looked odd.

The reports contain no passwords. In the recorder's logs, account names, email
addresses and page addresses are masked. Elsewhere, app web addresses and file
names do show.

If a step went wrong, send what you have and say which step. Every step can be
repeated: it just overwrites its own file.

## E. If MythTV restarts as a recording starts

On Dec 4 MythTV restarted 9 seconds after a recording started. The box's
start-up script then closed every Chrome window, the recording too, and left
an empty file. It has happened before on this box; the cause is not known
yet. If it happens again, paste this on the **Box** right away, before
anything else. It is read-only and saves `chewbox-mfe-restart2.txt` in the
box's home folder (account lines, email addresses and web addresses masked):
```bash
{ date; uptime; echo "--- frontend now (start time) ---"; ps -o pid,lstart,args -C mythfrontend 2>/dev/null | cut -c1-150
echo "--- startup loop: restarts, hang checks ---"; grep -aE 'running modulus-startup|not responding|restarting|HOME|noMFE|corner' /.t/modulus-startup-loop.log 2>/dev/null | tail -15
echo "--- start-up script log ---"; tail -n 40 /.t/modulus-startup.log 2>/dev/null | cut -c1-200
f=$(ls -t /.t/mythfrontend.log.* 2>/dev/null | head -1); echo "--- last lines of the frontend that quit: $f ---"; strings "$f" 2>/dev/null | tail -n 40 | cut -c1-200
echo "--- recorder log ---"; tail -n 60 /.t/modbrowser.log 2>/dev/null | grep -viE 'pass|token|cookie|login|acct|account' | cut -c1-200
echo "--- remote keys ---"; tail -n 20 /.t/.kbdinput.0 2>/dev/null; tail -n 10 /.t/kbdinput.0.log 2>/dev/null
echo "--- system log ---"; journalctl --since "-15min" --no-pager 2>/dev/null | grep -iE 'mythfrontend|killed|core|oom|segfault|chrome' | tail -25 | cut -c1-200
echo "--- kernel ---"; dmesg 2>/dev/null | grep -iE 'segfault|killed|oom|mythfrontend' | tail -10
echo "--- timers ---"; atq
} 2>&1 | sed -E 's/[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}/<email>/g; s#(https?://[^/ ?]+)[^ ]*#\1/...#g' > ~/chewbox-mfe-restart2.txt; wc -l ~/chewbox-mfe-restart2.txt
```
Then:
- `atq` (the last lines of that file) lists the dead recording's stop timer;
  remove it with `atrm <number>` so it can't close a later recording early.
- Send the file (on the PC: `pscp mythtv@192.168.1.72:chewbox-mfe-restart2.txt .`),
  with what you pressed just before.
