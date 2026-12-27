"""Pick an installed iPhone eligible for the active Xcode and the Anxin scheme."""
import re
import sys


def choose(lines):
    candidates = []
    for line in lines:
        if "ineligible destinations" in line.lower():
            break
        if "{" not in line or "}" not in line:
            continue
        fields = {}
        for part in line.split("{", 1)[1].split("}", 1)[0].split(","):
            key, _, value = part.partition(":")
            fields[key.strip()] = value.strip()
        if fields.get("platform") != "iOS Simulator" or not fields.get("name", "").startswith("iPhone"):
            continue
        device = fields.get("id", "")
        version = fields.get("OS", "")
        if "error" in fields or not re.fullmatch(r"[A-Fa-f0-9-]{36}", device):
            continue
        if not re.fullmatch(r"[0-9]+(?:\.[0-9]+)*", version):
            continue
        candidates.append((tuple(map(int, version.split("."))), device))
    if not candidates:
        raise ValueError("No eligible iPhone simulator. Check xcodebuild -showdestinations.")
    return max(candidates)[1]


if __name__ == "__main__":
    try:
        print(choose(sys.stdin))
    except ValueError as error:
        sys.exit(str(error))
