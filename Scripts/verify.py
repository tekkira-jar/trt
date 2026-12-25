from pathlib import Path
import os
import plistlib
import subprocess

app = Path("Payload/Luma.app")
extension = app / "PlugIns/Tunnel.appex"
def load(path):
    return plistlib.loads(path.read_bytes())

a = load(app / "Info.plist")
e = load(extension / "Info.plist")
assert a["CFBundleDisplayName"] == "MoggVPN"
assert a["CFBundleIdentifier"] == "app.lumaclient.ios"
assert a["CFBundleExecutable"] == "Luma"
assert set(a["UIDeviceFamily"]) == {1, 2}, "Missing device family"
assert e["CFBundleIdentifier"] == a["CFBundleIdentifier"] + ".Tunnel"
assert e["CFBundleVersion"] == a["CFBundleVersion"]
assert e["NSExtension"]["NSExtensionPointIdentifier"] == "com.apple.networkextension.packet-tunnel"
assert e["NSExtension"]["NSExtensionPrincipalClass"] == "Tunnel.PacketTunnelProvider"
for bundle, info in ((app, a), (extension, e)):
    assert info["MinimumOSVersion"] == "16.3", info["MinimumOSVersion"]
    exe = bundle / info["CFBundleExecutable"]
    archs = subprocess.check_output(["xcrun", "lipo", "-archs", str(exe)], text=True).split()
    assert "arm64" in archs, archs
    perms = load(Path(os.environ["RUNNER_TEMP"]) / (bundle.name + ".plist"))
    assert "packet-tunnel-provider" in perms["com.apple.developer.networking.networkextension"]
    print(bundle.name, info["CFBundleIdentifier"], info["MinimumOSVersion"], "OK")
