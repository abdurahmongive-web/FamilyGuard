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
    results = []
    def atomic(path, data):
        tmp = path.with_suffix(".tmp")
        tmp.write_bytes(data)
        tmp.replace(path)
    for step, action in enumerate(("limit", "schedule", "block", "unblock", "bonus", "request"), 1):
        atomic(parent / "scenario.json", json.dumps(step).encode())
        deadline = time.time() + 90
        while time.time() < deadline:
            try:
                sent = json.loads((parent / "link-command.json").read_bytes())
                if sent["stamp"]["revision"] == step:
                    break
            except (FileNotFoundError, ValueError):
                pass
            time.sleep(0.5)
        else:
            raise RuntimeError("Parent did not send " + action)
        command = (parent / "link-command.json").read_bytes()
        if action == "block":
            # Simulate loss of connectivity: no delivery or matching receipt.
            time.sleep(3)
            old = json.loads((child / "link-receipt.json").read_bytes())
            assert old["stamp"] != sent["stamp"]
        while time.time() < deadline:
            atomic(child / "link-command.json", command)
            try:
                response = json.loads((child / "link-receipt.json").read_bytes())
                if response["stamp"] == sent["stamp"] and response["result"] == "installed":
                    atomic(parent / "link-receipt.json", json.dumps(response).encode())
                    break
            except (FileNotFoundError, ValueError):
                pass
            time.sleep(0.5)
        else:
            raise RuntimeError("No matching receipt for " + action)
        if action == "request":
            assert response.get("request") is not None
        results.append({"action": action, "stamp": sent["stamp"], "receipt": response})
        print("PASS", action, flush=True)
    time.sleep(3)
    for udid, role in zip(ids, ("parent", "child")):
        sim("io", udid, "screenshot", str(temp / (role + ".png")))
    (temp / "result.json").write_text(json.dumps({"mode": "simulated file transport", "scenarios": results}, indent=2))
    print("All six simulated scenarios passed")
finally:
    for udid in ids:
        for action in ("shutdown", "delete"):
            try:
                subprocess.run(["xcrun", "simctl", action, udid], check=False, timeout=90)
            except subprocess.TimeoutExpired:
                print("Cleanup timed out:", action, udid, flush=True)

