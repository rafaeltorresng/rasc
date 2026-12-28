#!/usr/bin/env python3
"""Run the app's own update code with the real Sparkle against a local feed. Shows no window, installs nothing.

Sparkle is only in Release builds, which the other tests do not run.
"""
import functools
import http.server
import os
import plistlib
import re
import shutil
import subprocess
import sys
import tempfile
import threading
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent.parent
SPARKLE = ROOT / "Vendor/Sparkle/Sparkle.xcframework/macos-arm64_x86_64"
IDENTIFIER = "com.rafaeltorres.rasc.updatetest"


class Feed(http.server.SimpleHTTPRequestHandler):
    def log_message(self, *arguments):
        pass


def app_code():
    """AppUpdaterState and the Sparkle delegate, as they are in the app."""
    source = (ROOT / "Rasc/App/AppDelegate.swift").read_text()
    state = re.search(r"^@MainActor\n@Observable\nfinal class AppUpdaterState \{.*?^\}$", source, re.S | re.M)
    delegate = re.search(r"^extension AppDelegate: SPUUpdaterDelegate.*?^\}$", source, re.S | re.M)
    if not state or not delegate:
        sys.exit("error: the update code moved out of Rasc/App/AppDelegate.swift; point this script at it")
    return f"import AppKit\nimport Observation\nimport Sparkle\n\n{state[0]}\n\n{delegate[0]}\n"


def main():
    with tempfile.TemporaryDirectory() as folder:
        work = Path(folder)
        contents = work / "UpdateTest.app/Contents"
        (contents / "MacOS").mkdir(parents=True)
        (contents / "Frameworks").mkdir()
        shutil.copytree(SPARKLE / "Sparkle.framework", contents / "Frameworks/Sparkle.framework", symlinks=True)
        served = work / "feed"
        served.mkdir()
        server = http.server.ThreadingHTTPServer(("127.0.0.1", 0), functools.partial(Feed, directory=str(served)))
        threading.Thread(target=server.serve_forever, daemon=True).start()
        (contents / "Info.plist").write_bytes(plistlib.dumps({
            "CFBundleIdentifier": IDENTIFIER, "CFBundleName": "UpdateTest", "CFBundleExecutable": "UpdateTest",
            "CFBundlePackageType": "APPL", "CFBundleVersion": "48", "CFBundleShortVersionString": "0.4.2",
            "SUFeedURL": f"http://127.0.0.1:{server.server_port}/appcast.xml",
            "SUPublicEDKey": "A" * 43 + "=", "SUEnableAutomaticChecks": True,
            "NSAppTransportSecurity": {"NSAllowsArbitraryLoads": True},
        }))
        (work / "AppCode.swift").write_text(app_code())
        subprocess.run([
            "xcrun", "swiftc", "-swift-version", "6", "-target", "arm64-apple-macos15.0", "-F", str(SPARKLE),
            "-framework", "Sparkle", "-Xlinker", "-rpath", "-Xlinker", "@executable_path/../Frameworks",
            str(work / "AppCode.swift"), str(Path(__file__).with_name("main.swift")), "-o", str(contents / "MacOS/UpdateTest"),
        ], check=True)
        subprocess.run(["codesign", "--force", "--deep", "--sign", "-", str(work / "UpdateTest.app")], check=True, capture_output=True)
        try:
            return subprocess.run(
                [str(contents / "MacOS/UpdateTest")], timeout=150, env={**os.environ, "FEED": str(served / "appcast.xml")}
            ).returncode
        finally:
            subprocess.run(["defaults", "delete", IDENTIFIER], capture_output=True)


if __name__ == "__main__":
    sys.exit(main())
