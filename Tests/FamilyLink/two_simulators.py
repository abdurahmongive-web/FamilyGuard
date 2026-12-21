import json
import os
import pathlib
import shutil
import subprocess
import tempfile
import time

def run(*args):
    print("Running", " ".join(args[:4]), flush=True)
    # Simulator services can inherit stdout and keep a pipe open after
    # simctl exits. A regular file avoids waiting for EOF from those services.
    with tempfile.TemporaryFile(mode="w+") as output:
        subprocess.run(args, stdout=output, check=True, timeout=600)
        output.seek(0)
        return output.read().strip()

def sim(*args):
    return run("xcrun", "simctl", *args)

temp = pathlib.Path(os.environ["RUNNER_TEMP"])
app = temp / "FamilyGuardDerived/Build/Products/Debug-iphonesimulator/FamilyGuard.app"
devices = json.loads(sim("list", "devices", "available", "-j"))["devices"]
runtime = next(key for key, values in reversed(list(devices.items()))
               if "iOS" in key and any("iPhone" in d["name"] for d in values))
types = json.loads(sim("list", "devicetypes", "-j"))["devicetypes"]
phone = next(d["identifier"] for d in types if d["name"].startswith("iPhone") and "Pro" in d["name"])
ids = []
try:
    for role in ("parent", "child"):
        udid = sim("create", "FamilyGuard Test " + role, phone, runtime)
        ids.append(udid)
        sim("boot", udid)
        sim("bootstatus", udid, "-b")
        sim("install", udid, str(app))
    docs = []
    for udid, role in zip(ids, ("parent", "child")):
        container = pathlib.Path(sim("get_app_container", udid, "com.familyguard.FamilyGuard", "data"))
        docs.append(container / "Documents")
        sim("launch", udid, "com.familyguard.FamilyGuard", "--simulate-" + role)
    parent, child = docs
    deadline = time.time() + 60
    print("Both apps launched; relaying commands", flush=True)
    while time.time() < deadline:
        command = parent / "link-command.json"
        if command.exists():
            shutil.copyfile(command, child / "link-command.json")
            reply = child / "link-receipt.json"
            if reply.exists():
                response = json.loads(reply.read_bytes())
                sent = json.loads(command.read_bytes())
                if response.get("stamp") == sent["stamp"] and response.get("result") == "installed":
                    shutil.copyfile(reply, parent / "link-receipt.json")
                    break
        time.sleep(1)
    else:
        raise RuntimeError("No matching child receipt")
    time.sleep(3)
    for udid, role in zip(ids, ("parent", "child")):
        sim("io", udid, "screenshot", str(temp / (role + ".png")))
    (temp / "result.json").write_text(json.dumps({
        "mode": "simulated file transport", "limit_minutes": 30,
        "sent": sent["stamp"], "receipt": response
    }, indent=2))
    print("PASS: parent command delivered to child and matching receipt returned")
finally:
    for udid in ids:
        for action in ("shutdown", "delete"):
            try:
                subprocess.run(["xcrun", "simctl", action, udid], check=False, timeout=90)
            except subprocess.TimeoutExpired:
                print("Cleanup timed out:", action, udid, flush=True)
