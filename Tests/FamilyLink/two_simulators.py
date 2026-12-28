import base64
import json
import os
import pathlib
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
model = next(d for d in devices[runtime] if "iPhone" in d["name"] and d["isAvailable"])
phone = model.get("deviceTypeIdentifier") or model["name"]
ids = []
try:
    for role in ("parent", "child"):
        udid = sim("create", "FamilyGuard Test " + role, phone, runtime)
        ids.append(udid)
        # A second simulator may time out while launchd is starting. Retry only
        # the boot phase, never the assertions or delivery of a test command.
        for attempt in range(2):
            try:
                sim("bootstatus", udid, "-b")
                break
            except (subprocess.CalledProcessError, subprocess.TimeoutExpired):
                if attempt:
                    raise
                subprocess.run(["xcrun", "simctl", "shutdown", udid], check=False, timeout=90)
                time.sleep(5)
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
    for step, action in enumerate(("limit", "schedule", "block", "unblock", "bonus", "request", "answer", "recovery"), 1):
        atomic(parent / "scenario.json", json.dumps(step).encode())
        deadline = time.time() + 180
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
        rules = json.loads(base64.b64decode(sent["rules"]))
        assert rules["limits"][0]["minutesPerDay"] == 90
        if step > 1:
            assert rules["schedules"][0]["startHour"] == 22 and rules["schedules"][0]["endHour"] == 7
        assert ("block" in rules) == (action == "block")
        if action == "bonus":
            bonus_end = rules["bonusUntil"]
        if action == "answer":
            assert sent["handledRequest"] == request and abs(rules["bonusUntil"] - bonus_end - 1800) < 0.001
        if action == "block":
            # Simulate loss of connectivity: no delivery or matching receipt.
            time.sleep(3)
            old = json.loads((child / "link-receipt.json").read_bytes())
            assert old["stamp"] != sent["stamp"]
            block_command = command
            atomic(child / "link-command.json", command)
            hold = child / "hold-install"
            while not hold.exists() and time.time() < deadline:
                time.sleep(0.5)
            assert hold.exists(), "Missing durable install checkpoint"
            sim("terminate", ids[1], "com.familyguard.FamilyGuard")
            saved = json.loads((child / "child-state.json").read_bytes())
            assert saved["installing"] == sent and saved["receipt"] == old
            assert json.loads((child / "link-receipt.json").read_bytes()) == old
            hold.unlink()
            sim("launch", ids[1], "com.familyguard.FamilyGuard", "--simulate-child")
            deadline = time.time() + 180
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
        if action == "recovery":
            assert set(sent["recovery"]) == {"pair", "id", "tag"}
            assert sent["recovery"]["pair"] == sent["stamp"]["pair"]
            assert response["recoveryID"] == sent["recovery"]["id"]
            saved = json.loads((child / "child-state.json").read_bytes())
            assert saved["activeRecovery"] == sent["recovery"]
        if action == "request":
            request = response["request"]
            assert request != sent["stamp"]["pair"]
        if action == "answer":
            assert response.get("request") is None
        while time.time() < deadline:
            try:
                if json.loads((parent / "confirmed.json").read_bytes()) == response:
                    break
            except (FileNotFoundError, ValueError):
                pass
            time.sleep(0.5)
        else:
            raise RuntimeError("Parent did not accept receipt for " + action)
        if action == "unblock":
            atomic(child / "link-command.json", block_command)
            while not (child / "replay-rejected").exists() and time.time() < deadline:
                time.sleep(0.5)
            assert (child / "replay-rejected").exists(), "Delayed block was not rejected"
            saved = json.loads((child / "child-state.json").read_bytes())
            assert saved["installed"] == sent["stamp"] and saved["receipt"] == response
            atomic(child / "link-command.json", command)
        results.append({"action": action, "stamp": sent["stamp"], "receipt": response,
                        "restartBeforeApply": action == "block", "rejectedStaleBlock": action == "unblock"})
        print("PASS", action, flush=True)
    time.sleep(3)
    for udid, role in zip(ids, ("parent", "child")):
        sim("io", udid, "screenshot", str(temp / (role + ".png")))
    (temp / "result.json").write_text(json.dumps({"mode": "simulated file transport", "scenarios": results}, indent=2))
    print("All eight simulated scenarios passed")
finally:
    for udid in ids:
        for action in ("shutdown", "delete"):
            try:
                subprocess.run(["xcrun", "simctl", action, udid], check=False, timeout=90)
            except subprocess.TimeoutExpired:
                print("Cleanup timed out:", action, udid, flush=True)

