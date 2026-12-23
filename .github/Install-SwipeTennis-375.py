#!/usr/bin/env python3
"""Build a clean, tested copy of the release and deploy only over Wi-Fi."""
import json, plistlib, re, subprocess, tempfile
from pathlib import Path

targets = {"iPhone16pro-RT":"iPhone 16 Pro", "Ruchi 17 Pro Max":"iPhone 17 Pro Max"}
root = Path.home()/"Documents/SWIPETENNIS"
repo = root/"SwipeTennis-375"
release = "d8966bf99604fc3950d1613a508d762cc67c65ca"
tree = "56169ba8295b97018e0177227974ace4c0ff7abe"
def read(*cmd):
    return subprocess.check_output(cmd, text=True).strip()

def latest():
    subprocess.run(["git","-C",repo,"fetch","origin","main"],check=True)
    if read("git","-C",repo,"rev-parse","FETCH_HEAD") != release:
        raise SystemExit("GitHub main has changed. Stopping to avoid installing a stale build.")
    if read("git","-C",repo,"rev-parse",release+"^{tree}") != tree:
        raise SystemExit("Release tree did not match.")

def device(*args):
    dest = temp/"response.json"
    dest.unlink(missing_ok=True)
    subprocess.run(["xcrun","devicectl",*args,"--json-output",dest,"--timeout","100","--quiet"],check=True)
    return json.loads(dest.read_text())["result"]

def deploy(name,model):
    devices = device("list","devices")["devices"]
    found = [d for d in devices if d["deviceProperties"].get("name")==name and d["hardwareProperties"].get("marketingName")==model]
    if len(found)!=1:
        raise RuntimeError("Could not uniquely identify paired phone")
    d = found[0]
    uid = d["identifier"]
    link = d["connectionProperties"]
    if link.get("pairingState")!="paired":
        raise RuntimeError("Phone is not paired")
    state = device("device","info","lockState","--device",uid)
    if any(state.get(k) is True for k in ("passcodeRequired","unlockRequired","locked","deviceIsLocked")):
        raise RuntimeError("Unlock the phone and run again")
    info = device("device","info","details","--device",uid)
    if info.get("connectionProperties",link).get("transportType") not in ("localNetwork","wifi","wireless"):
        raise RuntimeError("Wi-Fi transport could not be verified. Disconnect USB and use the same Wi-Fi.")
    def apps():
        return [a for a in device("device","info","apps","--device",uid)["apps"] if a.get("bundleIdentifier")==bundle]
    if any(int(str(a.get("bundleVersion","0")).split(".")[0])>375 for a in apps()):
        raise RuntimeError("Newer version already installed")
    print("Verified Wi-Fi for",name,"— installing build 375")
    device("device","install","app","--device",uid,str(app))
    if not any(str(a.get("bundleVersion"))=="375" for a in apps()):
        raise RuntimeError("Installed build number could not be verified")
    device("device","process","launch","--device",uid,"--terminate-existing",bundle)
    print(name,"— verified and launched build 375")

latest()
previous = root/"SwipeTennis-WiFi374-signed/SwipeTennis.app"
team = ""
if previous.is_dir():
    result = subprocess.run(["codesign","-dv",previous],capture_output=True,text=True,check=True)
    match = re.search(r"TeamIdentifier=([A-Z0-9]{10})",result.stderr)
    if match:
        team = match.group(1)
if not team:
    cert = subprocess.check_output(["security","find-certificate","-c","Apple Development:","-p"])
    subject = subprocess.check_output(["openssl","x509","-noout","-subject","-nameopt","RFC2253"],input=cert).decode()
    match = re.search(r"OU=([A-Z0-9]{10})(?:,|$)",subject)
    if match:
        team = match.group(1)
if not team:
    raise SystemExit("No local Apple Development team found")
with tempfile.TemporaryDirectory(prefix="SwipeTennis375-") as folder:
    temp = Path(folder)
    src = temp/"source"
    subprocess.run(["git","-C",repo,"worktree","add","--detach",src,release],check=True)
    try:
        base = src/"apple"
        subprocess.run(["swift","test","--jobs","3","--scratch-path",temp/"tests"],cwd=base,check=True)
        subprocess.run(["xcodebuild","-quiet","-project","SwipeTennis.xcodeproj","-scheme","SwipeTennis",
            "-configuration","Debug","-destination","generic/platform=iOS","-derivedDataPath",temp/"ios",
            "-jobs","3","DEVELOPMENT_TEAM="+team,"-allowProvisioningUpdates","build"],cwd=base,check=True)
        app = temp/"ios/Build/Products/Debug-iphoneos/SwipeTennis.app"
        subprocess.run(["codesign","--verify","--deep","--strict",app],check=True)
        data = plistlib.loads((app/"Info.plist").read_bytes())
        bundle = data["CFBundleIdentifier"]
        if bundle!="com.swipetennis.app" or str(data["CFBundleVersion"])!="375":
            raise SystemExit("Unexpected signed product")
        latest()
        failures = 0
        for name,model in targets.items():
            for attempt in range(2):
                try:
                    deploy(name,model)
                    break
                except Exception as exc:
                    print(name,exc)
                    if attempt:
                        failures += 1
        if failures:
            raise SystemExit(1)
    finally:
        subprocess.run(["git","-C",repo,"worktree","remove",src],check=True)
