"""Run and verify the opt-in avatar baseline on one already installed development build."""
import argparse
import json
import struct
import subprocess
import tempfile
import time
import uuid
from pathlib import Path

APP = "com.swipetennis.app"
PLAYERS = ("Raul", "Nico", "Remy", "Luca", "Sara", "Mara", "Tessa", "Bea")
VENUES = ("day", "night")
OFFSETS = {
    "Serve": [-72, -24, 0, 18, 48, 66],
    "Forehand": [-60, -36, -12, 0, 12, 36, 66, 96],
    "Backhand": [-60, -36, -12, 0, 12, 36, 66, 96],
    "Run": [-84, -60, -36, -12, 0, 36],
}


def expected(build=354):
    names = {"lobby-racketTaps", "lobby-interview", "kit"}
    if int(build) >= 378:
        names.add("lobby-autograph")
    names.update(f"select-{angle:03d}" for angle in range(0, 360, 15))
    names.update(f"face-{angle}" for angle in (-90, 0, 45, 90))
    for venue in VENUES:
        if int(build) >= 354:
            names.update(f"{venue}-walk-{i}" for i in range(4))
            names.update(f"{venue}-{side}-{mode}-{i}" for side in ("player", "bot")
                         for mode in ("recorded", "replay") for i in OFFSETS["Serve"])
        names.update(f"{venue}-greeting-{i}" for i in range(5))
        for shot, frames in OFFSETS.items():
            stem = f"{venue}-{shot}"
            names.add(stem + "-grip")
            names.update(f"{stem}-live-{i}" for i in frames)
            names.update(f"{stem}-replay-{i}" for i in (-12, 0, 12))
    return names


def check(ok, message):
    if not ok:
        raise RuntimeError(message)


def verify_subject(report, build, player):
    check(player in PLAYERS, "Unknown player")
    if int(build) < 378:
        check(player == "Raul" and report["schema"] == 1, "Older builds support only Raul")
        return
    rival = "Raul" if player in ("Sara", "Mara", "Tessa", "Bea") else "Sara"
    check(report.get("schema") == 2 and report.get("player") == player and report.get("rival") == rival,
          "Wrong review pair")


def verify(folder, build, revision, player="Raul"):
    report = json.loads((folder / "report.json").read_bytes())
    check(report["build"] == str(build) and report["revision"] == revision, "Wrong revision")
    check(report["source"] == "iPhone", "Wrong capture source")
    verify_subject(report, build, player)
    names = expected(build)
    check(set(report["captures"]) == names and len(report["captures"]) == len(names), "Incomplete manifest")
    sizes = set()
    for name in names:
        path = folder / (name + ".png")
        with path.open("rb") as image:
            header = image.read(24)
            image.seek(-12, 2)
            check(header[:8] == bytes.fromhex("89504e470d0a1a0a") and image.read()[4:8] == b"IEND",
                  "Invalid snapshot " + name)
            sizes.add(struct.unpack(">II", header[16:24]))
    check(len(sizes) == 1 and all(0 < w < h for w, h in sizes), "Unexpected capture dimensions")
    check([row["venue"] for row in report["performance"]] == list(VENUES), "Missing timed run")
    for row in report["performance"]:
        check(row["footprintBytes"] and row["callbackIntervalsMS"], "Missing samples")
        print(row["venue"], "p95 callback interval %.2f ms" % row["p95MS"],
              "peak sampled footprint %.1f MiB" % (max(row["footprintBytes"]) / 2**20),
              "touch samples", len(row["touchToSubmissionMS"]) or "MISSING — repeat with taps")
    print(len(names), "verified views in", folder, flush=True)


def ctl(*args, timeout=45):
    with tempfile.TemporaryDirectory() as tmp:
        report = Path(tmp) / "ctl.json"
        subprocess.run(["xcrun", "devicectl", *args[:3], "--timeout", str(timeout),
                        "--json-output", str(report), "--quiet", *args[3:]], capture_output=True,
                       check=True, timeout=timeout + 15)
        return json.loads(report.read_bytes())["result"]


def capture(device, destination, build, revision, player="Raul"):
    check(player in PLAYERS and (build >= 378 or player == "Raul"), "Unsupported review subject")
    def command(*args, **kwargs):
        return ctl("device", *args[:2], "--device", device, *args[2:], **kwargs)

    def wireless():
        connection = command("info", "details")["connectionProperties"]
        check(connection["pairingState"].lower() == "paired" and
              connection["transportType"].lower() in ("localnetwork", "network", "wifi", "wireless"),
              "Cannot confirm a paired Wi-Fi connection")

    wireless()
    apps = command("info", "apps", "--bundle-id", APP)["apps"]
    check(len(apps) == 1 and int(apps[0]["bundleVersion"]) == build, "Wrong installed build")
    key = str(uuid.uuid4()).upper()
    remote = "Library/Caches/Raul-" + key
    folder = destination / (player + "-" + key)
    destination.mkdir(parents=True, exist_ok=True)

    def copy(suffix, target, timeout=15):
        command("copy", "from", "--domain-type", "appDataContainer", "--domain-identifier", APP,
                "--source", remote + suffix, "--destination", str(target), timeout=timeout)

    print("Keep phone upright and foregrounded. Tap the court repeatedly during both timing prompts.", flush=True)
    command("process", "launch", "--terminate-existing", "--environment-variables",
            json.dumps({"SWIPETENNIS_RAUL_RUN": key, "SWIPETENNIS_REVIEW_PLAYER": player}), APP)
    deadline = time.monotonic() + 300
    with tempfile.TemporaryDirectory() as tmp:
        while time.monotonic() < deadline:
            time.sleep(6)
            try:
                copy("/report.json", Path(tmp) / "report.json")
                break
            except subprocess.CalledProcessError:
                try:
                    failed = Path(tmp) / "failed.txt"
                    copy("/failed.txt", failed)
                except subprocess.CalledProcessError:
                    continue
                raise RuntimeError("Phone stopped the run: " + failed.read_text())
        else:
            raise RuntimeError("No report after five minutes. Check unlock, pairing and Wi-Fi.")
    wireless()
    copy("", folder, timeout=240)
    verify(folder, build, revision, player)
    command("process", "launch", "--terminate-existing", APP)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("device", help="Paired Wi-Fi device name or identifier")
    parser.add_argument("destination", type=Path)
    parser.add_argument("build", type=int)
    parser.add_argument("revision", help="Full signed source SHA")
    parser.add_argument("--player", choices=PLAYERS, default="Raul")
    args = parser.parse_args()
    capture(args.device, args.destination, args.build, args.revision, args.player)
