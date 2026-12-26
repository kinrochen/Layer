"""Render release.js at Pages deploy time. Visitors never need GitHub API access."""
import json
import os
import re
import time
from pathlib import Path
from urllib.error import HTTPError, URLError
from urllib.request import Request, urlopen

REPO = "kinrochen/Layer"
INSTALLER = "Layer-macOS.dmg"


def latest():
    request = Request(
        f"https://api.github.com/repos/{REPO}/releases/latest",
        headers={"Authorization": "Bearer " + os.environ["GH_TOKEN"],
                 "Accept": "application/vnd.github+json"},
    )
    try:
        with urlopen(request, timeout=20) as response:
            return json.load(response)
    except HTTPError as error:
        if error.code == 404:
            return None
        raise


def download(release):
    if not release or release["draft"] or release["prerelease"]:
        return None
    tag = release["tag_name"]
    if not re.fullmatch(r"v[0-9]+\.[0-9]+\.[0-9]+", tag):
        return None
    if not any(a["name"] == INSTALLER and a["state"] == "uploaded" and a["size"] > 0
               for a in release["assets"]):
        return None
    return {
        "version": tag[1:],
        "downloadUrl": f"https://github.com/{REPO}/releases/latest/download/{INSTALLER}",
        "notarized": "<!-- layer-notarized:true -->" in (release.get("body") or ""),
    }


def main():
    if os.environ["GITHUB_REPOSITORY"] != REPO:
        raise SystemExit("Check the Pages release source before deploying a fork.")
    expected = os.getenv("EXPECTED_TAG")
    for delay in (0, 3, 6, 12, 24):
        time.sleep(delay)
        try:
            release = latest()
        except URLError:
            if delay == 24:
                raise
            continue
        data = download(release)
        if data and (not expected or release["tag_name"] == expected):
            break
        if release is None and not expected:
            break  # No public release yet. Keep the source-build entry.
    else:
        raise SystemExit("No complete matching release. Keeping the previous Pages deployment.")
    Path("website/release.js").write_text("window.layerRelease = " + json.dumps(data) + ";\n")
    print("Latest Mac download:", data or "none")


if __name__ == "__main__":
    main()
