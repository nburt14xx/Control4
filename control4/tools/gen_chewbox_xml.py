#!/usr/bin/env python3
"""Write control4/chewbox/driver.xml.

The Chew Box driver has two dozen key-binding LIST properties that share one
action catalog, so the XML is generated rather than hand-edited. The catalog,
key list and defaults here must match ACTIONS / BOUND_KEYS / the property names
in control4/chewbox/driver.lua; control4/test/chewbox/test_chewbox.lua parses
the generated XML and fails if they drift apart.

Usage:  python3 control4/tools/gen_chewbox_xml.py
"""
import datetime
import os
from xml.sax.saxutils import escape

HERE = os.path.dirname(os.path.abspath(__file__))
OUT = os.path.join(os.path.dirname(HERE), "chewbox", "driver.xml")
NAME = "chewbox"            # folder name == .c4z name == controller://driver/<NAME>/
VERSION = 9   # integer Composer compares on "Update Driver": bump with every release (1.3.0 = 4, 1.4.0 = 5,
              # 1.4.0 without <combo> = 6: a combo driver is its own proxy, so Composer made no media
              # player device and no HDMI connections; seen in Composer Dec 2026; 1.4.1 Mouse Mode = 7;
              # 1.4.2 Mouse Mode glide = 8; 1.5.0 the Chew Box player = 9)

# Everything a configurable key can do. "No action" first.
ACTIONS = [
    "No action", "Stream Record", "Time Save", "Home", "Back", "Menu", "OK",
    "Info", "Guide", "Subtitles", "Page Up", "Page Down", "Skip Ahead",
    "Skip Back", "Play/Pause", "Stop", "Exit App", "Web Browser",
    "MythTV Search", "MythTV Recordings", "Favorites",
    "Delete", "Tab", "Toggle Upscaler", "Mouse Mode",
]

# (key label, default while something plays, default while in menus)
BOUND_KEYS = [
    ("Record",       "Stream Record", "Stream Record"),
    ("Guide",        "Guide",         "Home"),
    ("Info",         "Info",          "Info"),
    ("*",            "Subtitles",     "Menu"),
    ("#",            "Mouse Mode",    "Mouse Mode"),
    ("Red",          "Exit App",      "Exit App"),
    ("Green",        "Home",          "Home"),
    ("Yellow",       "Skip Back",     "Page Up"),
    ("Blue",         "Skip Ahead",    "Page Down"),
    ("Channel Up",   "Skip Ahead",    "Page Up"),
    ("Channel Down", "Skip Back",     "Page Down"),
    ("DVR",          "Home",          "Home"),
]

EVENTS = [
    ("Power On", "When NAME is selected in a room"),
    ("Power Off", "When the room using NAME turns off"),
    ("Playback Started", "When a video on NAME (MythTV or the Chew Box player) starts or resumes"),
    ("Playback Paused", "When a video on NAME (MythTV or the Chew Box player) is paused"),
    ("Playback Stopped", "When playback on NAME stops"),
    ("App Opened", "When a streaming app opens on NAME"),
    ("App Closed", "When the streaming app on NAME closes"),
    ("Recording Started", "When NAME starts a stream recording"),
    ("Recording Stopped", "When NAME finishes a stream recording"),
    ("Chew Box Online", "When NAME answers again after being unreachable"),
    ("Chew Box Offline", "When NAME stops answering"),
    # new events go at the end: Composer programming refers to events by number
    ("Refused While Recording", "When NAME did not open an app or the web browser, play a library item, stop playback or use Mouse Mode, because a stream recording is running"),
    ("Mouse Mode On", "When the remote starts working the NAME pointer (arrows move it, OK clicks, Back ends it)"),
    ("Mouse Mode Off", "When the remote goes back to sending keys to NAME"),
]


def prop(name, ptype, default="", items=None, readonly=False, extra=""):
    out = ["      <property>", "        <name>%s</name>" % escape(name), "        <type>%s</type>" % ptype]
    if items:
        out.append("        <items>")
        out += ["          <item>%s</item>" % escape(i) for i in items]
        out.append("        </items>")
    out.append("        <default>%s</default>" % escape(default))
    out.append("        <readonly>%s</readonly>" % ("true" if readonly else "false"))
    if extra:
        out.append(extra)
    out.append("      </property>")
    return "\n".join(out)


def label(key, text):
    return prop("-" + key, "LABEL", text)


def command(name, desc, params=()):
    out = ["      <command>", "        <name>%s</name>" % escape(name),
           "        <description>%s</description>" % escape(desc)]
    if params:
        out.append("        <params>")
        for pname, ptype, items in params:
            out += ["          <param>", "            <name>%s</name>" % escape(pname),
                    "            <type>%s</type>" % ptype]
            if items:
                out.append("            <items>")
                out += ["              <item>%s</item>" % escape(i) for i in items]
                out.append("            </items>")
            out.append("          </param>")
        out.append("        </params>")
    out.append("      </command>")
    return "\n".join(out)


def icon(path, size):
    return '        <Icon width="%d" height="%d">controller://driver/%s/%s</Icon>' % (size, size, NAME, path)


def main():
    now = datetime.datetime.now().strftime("%Y-%m-%d %H:%M")
    props = [
        prop("Driver Version", "STRING", "", readonly=True),
        prop("Status", "STRING", "Initializing...", readonly=True),
        prop("Chew Box API Version", "STRING", "", readonly=True),
        prop("Installed Apps", "STRING", "", readonly=True),
        prop("Upscaler", "STRING", "", readonly=True),
        prop("Debug", "LIST", "Off", ["Off", "Print", "Log", "Print and log"]),
        label("Connection", "Connection"),
        prop("IP Address", "STRING", ""),
        prop("API Port", "RANGED_INTEGER", "6555",
             extra="        <minimum>1</minimum>\n        <maximum>65535</maximum>"),
        prop("Status Polling", "LIST", "Every 5 seconds",
             ["Off", "Every 2 seconds", "Every 5 seconds", "Every 10 seconds", "Every 30 seconds"]),
        label("Power", "Power"),
        prop("When Selected", "LIST", "Show home screen unless something is playing",
             ["Show home screen unless something is playing", "Always show home screen", "Do nothing"]),
        prop("When Room Turns Off", "LIST", "Stop playback (never interrupts a recording)",
             ["Stop playback (never interrupts a recording)", "Leave Chew Box as is"]),
        label("PlaybackKeys", "Key Bindings While Playing (streaming app or video)"),
    ]
    props += [prop("Playing: %s key" % k, "LIST", play, ACTIONS) for k, play, _menu in BOUND_KEYS]
    props.append(label("MenuKeys", "Key Bindings In Menus"))
    props += [prop("Menus: %s key" % k, "LIST", menu, ACTIONS) for k, _play, menu in BOUND_KEYS]

    commands = [
        command("Launch App", "Open PARAM1 on NAME", [("App", "DYNAMIC_LIST", None)]),
        command("Play Library Item", "Play library item PARAM1 on NAME", [("Item ID", "STRING", None)]),
        command("Run Action", "Do PARAM1 on NAME", [("Action", "LIST", ACTIONS[1:])]),
        command("Go Home", "Show the NAME home screen"),
        command("Stop Playback", "Stop playback and close the app on NAME"),
        command("Stream Record", "Start or stop a stream recording on NAME"),
        command("Set Upscaler", "Turn the NAME upscaler PARAM1", [("Mode", "LIST", ["On", "Off", "Toggle"])]),
        command("Set Mouse Mode", "Turn Mouse Mode on NAME PARAM1", [("Mode", "LIST", ["On", "Off", "Toggle"])]),
        command("Restart MythTV Frontend", "Restart the MythTV frontend on NAME"),
    ]
    actions = [("Test Connection", "TEST_CONNECTION"), ("Refresh App List", "REFRESH_APPS"),
               ("Print Status", "PRINT_STATUS")]

    xml = """<?xml version="1.0" encoding="utf-8"?>
<devicedata>
  <copyright>Chew Box driver. Written for the owner's own Modulus M2.</copyright>
  <creator>Chew Box</creator>
  <manufacturer>Chew Box</manufacturer>
  <name>Chew Box</name>
  <model>Chew Box (Modulus M2)</model>
  <created>2026-12-04 12:00</created>
  <modified>{now}</modified>
  <version>{version}</version>
  <search_type>chewbox:media_player</search_type>
  <identify_text>Enter the Chew Box IP address in Properties</identify_text>
  <small image_source="c4z">icons/device_sm.png</small>
  <large image_source="c4z">icons/device_lg.png</large>
  <proxies qty="1">
    <proxy proxybindingid="5002" name="Chew Box" primary="True" image_source="c4z" small_image="icons/device_sm.png" large_image="icons/device_lg.png">media_player</proxy>
  </proxies>
  <driver>DriverWorks</driver>
  <control>lua_gen</control>
  <controlmethod>ip</controlmethod>
  <composer_categories>
    <category>Audio/Video</category>
  </composer_categories>
  <states />
  <conditionals />

  <events>
{events}
  </events>

  <config>
    <script file="driver.lua" jit="1" />
    <documentation file="www/documentation.html" />
    <properties>
{props}
    </properties>
    <commands>
{commands}
    </commands>
    <actions>
{actions}
    </actions>
  </config>

  <capabilities>
    <navigator_display_option proxybindingid="5002">
      <display_icons>
{icons}
      </display_icons>
    </navigator_display_option>
    <can_switch>True</can_switch>
    <has_menu>True</has_menu>
    <has_search>False</has_search>
    <has_scan_fwd>True</has_scan_fwd>
    <has_scan_rev>True</has_scan_rev>
    <has_skip_fwd>True</has_skip_fwd>
    <has_skip_rev>True</has_skip_rev>
    <has_pause>True</has_pause>
  </capabilities>

  <connections>
    <connection>
      <id>5002</id>
      <type>2</type>
      <facing>6</facing>
      <connectionname>OSD Interface</connectionname>
      <consumer>False</consumer>
      <linelevel>False</linelevel>
      <audiosource>False</audiosource>
      <videosource>False</videosource>
      <classes>
        <class><classname>MEDIA_PLAYER</classname></class>
      </classes>
    </connection>
    <connection proxybindingid="5002">
      <id>2000</id>
      <type>5</type>
      <connectionname>Video - HDMI Out</connectionname>
      <consumer>False</consumer>
      <linelevel>True</linelevel>
      <audiosource>False</audiosource>
      <videosource>True</videosource>
      <classes>
        <class><classname>HDMI</classname></class>
      </classes>
    </connection>
    <connection proxybindingid="5002">
      <id>4000</id>
      <type>6</type>
      <connectionname>Audio - HDMI Out</connectionname>
      <consumer>False</consumer>
      <linelevel>True</linelevel>
      <audiosource>True</audiosource>
      <videosource>False</videosource>
      <classes>
        <class><classname>HDMI</classname></class>
        <class><classname>STEREO</classname></class>
        <class><classname>DIGITAL_COAX</classname></class>
        <class><classname>DIGITAL_OPTICAL</classname></class>
      </classes>
    </connection>
    <connection>
      <id>6001</id>
      <type>4</type>
      <facing>6</facing>
      <connectionname>Chew Box Network</connectionname>
      <consumer>True</consumer>
      <linelevel>True</linelevel>
      <classes>
        <class>
          <classname>TCP</classname>
          <ports>
            <port>
              <number>6555</number>
              <auto_connect>False</auto_connect>
              <monitor_connection>False</monitor_connection>
              <keep_connection>False</keep_connection>
              <suppress_connection_events>True</suppress_connection_events>
            </port>
          </ports>
        </class>
      </classes>
    </connection>
  </connections>
</devicedata>
""".format(
        now=now,
        version=VERSION,
        events="\n".join(
            "    <event>\n      <id>%d</id>\n      <name>%s</name>\n      <description>%s</description>\n    </event>"
            % (i + 1, escape(n), escape(d)) for i, (n, d) in enumerate(EVENTS)),
        props="\n".join(props),
        commands="\n".join(commands),
        actions="\n".join(
            "      <action>\n        <name>%s</name>\n        <command>%s</command>\n      </action>" % a
            for a in actions),
        icons="\n".join([icon("icons/device_70.png", 70), icon("icons/device_90.png", 90),
                         icon("icons/device_300.png", 300), icon("icons/device_512.png", 512)]),
    )
    os.makedirs(os.path.dirname(OUT), exist_ok=True)
    with open(OUT, "w", encoding="utf-8") as f:
        f.write(xml)
    print("wrote", OUT)


if __name__ == "__main__":
    main()
