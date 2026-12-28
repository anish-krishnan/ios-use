"""Paired Mac helper for the Debug drawer. No listener, network or model access."""
import fcntl
import json
import os
from pathlib import Path
import signal
import subprocess
import sys
import tempfile
import time
import uuid

ROOT = "Library/Application Support/ios-use-demo-"
BUNDLE = os.environ.get("IOS_USE_BUNDLE_ID", "com.anishkrishnan.CaliperLab")
MINUTES = 10


class Helper:
    def __init__(self, device, directory, work):
        self.device = device
        self.work = work
        self.file = directory / "state.json"
        self.state = json.loads(self.file.read_text()) if self.file.exists() else {}
        self.dirty = bool(self.state)
        self.stopping = False

    def run(self, command, *args):
        try:
            result = subprocess.run(
                ["xcrun", "devicectl", "device", *command.split(), "--device", self.device,
                 *args, "--quiet", "--timeout", "6"], timeout=10, capture_output=True)
            return result.returncode == 0
        except (OSError, subprocess.TimeoutExpired):
            return False

    def copy(self, direction, source, destination):
        return self.run("copy " + direction, "--domain-type", "appDataContainer",
                        "--domain-identifier", BUNDLE, "--source", str(source),
                        "--destination", str(destination))

    def request(self):
        path = self.work / "request.json"
        path.unlink(missing_ok=True)
        if not self.copy("from", ROOT + "request.json", path):
            return None
        try:
            data = json.loads(path.read_text())
            if (type(data["enabled"]) is bool and type(data["created"]) in (float, int)
                    and str(uuid.UUID(data["id"])).upper() == data["id"]):
                return data
        except (ValueError, OSError, KeyError, TypeError, AttributeError):
            pass
        return None

    def save(self, token, status, until=0):
        # Journal before dispatch so a crash never replays an enable request.
        state = {"id": token, "status": status, "until": until}
        temp = self.file.with_suffix(".tmp")
        temp.write_text(json.dumps(state))
        temp.replace(self.file)
        self.state = state
        self.dirty = True

    def publish(self):
        if self.dirty and self.copy("to", self.file, ROOT + "receipt.json"):
            self.dirty = False

    def clear(self, token, final="off"):
        self.save(token, "clearing")
        if self.run("simulate location clear"):
            self.save(token, final)
            print("Location simulation cleared.", flush=True)
        else:
            print("Reset unconfirmed. Reconnect the iPhone. Retrying…", flush=True)

    def update(self, request, now):
        state = self.state
        if state and (state["status"] in ("starting", "clearing") or
                      (state["status"] == "on" and now >= state["until"])):
            self.clear(state["id"])
            return
        if not request or request["id"] == state.get("id"):
            return
        token = request["id"]
        if not request["enabled"]:
            if state.get("status") == "on":
                self.clear(token)
            else:
                self.save(token, "off")
        elif state.get("status") == "on":
            self.save(token, "on", state["until"])
        elif not 0 <= now - request["created"] <= 12:
            self.save(token, "failed")
        else:
            self.save(token, "starting")
            if self.run("simulate location coordinate", "--latitude", "37.7954423",
                        "--longitude=-122.3936241"):
                self.save(token, "on", now + MINUTES * 60)
                print("Ferry Building active for up to 10 minutes. All apps are affected.", flush=True)
            else:
                # A timeout may follow dispatch. Clear even if setting failed.
                self.clear(token, "failed")

    def stop(self, *_):
        self.stopping = True

    def serve(self):
        for sig in (signal.SIGINT, signal.SIGTERM, signal.SIGHUP):
            signal.signal(sig, self.stop)
        print("Location Demo · Leave this window open and keep the iPhone connected.\n"
              "Open Chat history → Simulate location. This affects all apps and may trigger Find My alerts.\n"
              "Control-C to quit. The helper exits after two hours of inactivity.", flush=True)
        idle = time.monotonic()
        awake = None
        try:
            if self.state.get("status") in ("on", "starting", "clearing"):
                self.clear(self.state["id"])
                self.publish()
            while not self.stopping and time.monotonic() - idle < 7200:
                request = self.request()
                if self.stopping:
                    break
                self.update(request, time.time())
                self.publish()
                if self.state.get("status") in ("on", "clearing"):
                    idle = time.monotonic()
                    if awake is None:
                        awake = subprocess.Popen(["/usr/bin/caffeinate", "-i", "-t", "630"])
                elif awake is not None:
                    awake.terminate()
                    awake.wait()
                    awake = None
                time.sleep(2)
        finally:
            for _ in range(3):
                if self.state.get("status") not in ("on", "starting", "clearing"):
                    break
                self.clear(self.state["id"])
                self.publish()
            if awake is not None:
                awake.terminate()
                awake.wait()
            if self.state.get("status") == "clearing":
                sys.exit("Reset unconfirmed. Reconnect the iPhone and reopen Location Demo.")


if __name__ == "__main__":
    if len(sys.argv) != 2 or not sys.argv[1].replace("-", "").isalnum():
        sys.exit("Usage: python3 scripts/demo-location.py DEVICE_ID")
    os.umask(0o077)
    folder = Path.home() / "Library/Application Support/ios-use/Location Demo" / sys.argv[1]
    folder.mkdir(parents=True, exist_ok=True)
    with (folder / "lock").open("w") as lock, tempfile.TemporaryDirectory() as work:
        try:
            fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
        except BlockingIOError:
            sys.exit("Location Demo is already running for this phone.")
        Helper(sys.argv[1], folder, Path(work)).serve()
