"""Reject TestFlight builds that cannot reach the approved BYOA hub."""
import json
import plistlib
import re
import subprocess
import sys
from pathlib import Path
from zipfile import ZipFile

HOST = "bokki-byoa.axony99.workers.dev"


def check(actual, expected, label):
    if actual != expected:
        raise SystemExit(f"Invalid or missing BYOA host in {label} (expected {expected})")
    print(f"BYOA verified: {label}")


def verify(path):
    if path.suffix == ".pbxproj":
        objects = json.loads(subprocess.check_output(
            ["plutil", "-convert", "json", "-o", "-", str(path)]
        ))["objects"]
        target, = [item for item in objects.values()
                   if item["isa"] == "PBXNativeTarget" and item["name"] == "ShotGuide"]
        configs = objects[target["buildConfigurationList"]]["buildConfigurations"]
        release, = [objects[key] for key in configs if objects[key]["name"] == "Release"]
        settings = release["buildSettings"]
        check(settings.get("CAM_BYOA_HOST"), HOST, "ShotGuide Release")
        info = path.parents[1] / settings["INFOPLIST_FILE"]
        check(plistlib.loads(info.read_bytes()).get("CameraBYOAHost"),
              "$(CAM_BYOA_HOST)", info.name)
        return
    if path.suffix == ".ipa":
        with ZipFile(path) as ipa:
            entry, = [name for name in ipa.namelist()
                      if re.fullmatch(r"Payload/[^/]+\.app/Info\.plist", name)]
            data = ipa.read(entry)
    else:
        info, = path.glob("Products/Applications/*.app/Info.plist")
        data = info.read_bytes()
    check(plistlib.loads(data).get("CameraBYOAHost"), HOST, path.name)


if __name__ == "__main__":
    verify(Path(sys.argv[1]))
