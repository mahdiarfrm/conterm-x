#!/usr/bin/env python3
"""How busy this machine is and how full its disk.

A block in Python: it reads a line of JSON for each thing it is asked and
writes one for each answer. Nothing but the standard library is needed.
"""
import json
import os
import shutil
import sys
import threading

CONTRACT = {
    "api": 1,
    "about": "How busy the machine is and how full its disk",
    "state": [
        {"name": "load", "kind": "number", "about": "Programs that want to run, for each core"},
        {"name": "disk", "kind": "number", "about": "How full the disk is, from 0 to 1"},
    ],
    "events": [{"name": "full", "about": "Less than a twentieth of the disk is free"}],
    "methods": [
        {"name": "refresh", "about": "Look now rather than in a while"},
        {"name": "view", "about": "What is shown"},
    ],
}
lock = threading.Lock()
stop = threading.Event()
state = {}


def say(message):
    # From two threads, a line at a time.
    with lock:
        print(json.dumps(message), flush=True)


def look():
    disk = shutil.disk_usage(os.path.expanduser("~"))
    new = {"load": round(os.getloadavg()[0] / (os.cpu_count() or 1), 2), "disk": round(disk.used / disk.total, 3)}
    if new["disk"] > 0.95 and state.get("disk", 0) <= 0.95:
        say({"event": "full"})
    if new != state:
        state.update(new)
        say({"state": new})


def keep_looking():
    while not stop.wait(10):
        look()


def view():
    return {
        "title": "Usage", "icon": "server",
        "actions": [{"title": "Refresh", "icon": "refresh", "call": {"method": "refresh"}}],
        "parts": [
            {"kind": "meter", "title": "Processor", "value": min(1, state["load"]), "detail": "%d%%" % (state["load"] * 100)},
            {"kind": "meter", "title": "Disk", "value": state["disk"], "detail": "%d%%" % (state["disk"] * 100)},
        ],
    }


say({"contract": CONTRACT})
for line in sys.stdin:
    asked = json.loads(line)
    if "open" in asked:
        look()
        say({"opened": True})
        threading.Thread(target=keep_looking, daemon=True).start()
    elif "call" in asked:
        if asked["method"] == "refresh":
            look()
        say({"answer": asked["call"], "result": view() if asked["method"] == "view" else {}})
    elif asked.get("close"):
        break
stop.set()
