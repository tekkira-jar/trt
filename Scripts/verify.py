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
assert set(a["UIDeviceFamily"]) == {1, 2}, "Missing device family"
assert e["CFBundleIdentifier"] == a["CFBundleIdentifier"] + ".Tunnel"
assert e["CFBundleVersion"] == a["CFBundleVersion"]
assert e["NSExtension"]["NSExtensionPointIdentifier"] == "com.apple.networkextension.packet-tunnel"
assert e["NSExtension"]["NSExtensionPrincipalClass"] == "Tunnel.PacketTunnelProvider"
for bundle, info in ((app, a), (extension, e)):
    assert info["MinimumOSVersion"] == "16.3", info["MinimumOSVersion"]
    exe = bundle / info["CFBundleExecutable"]
    subprocess.run(["xcrun", "lipo", "-verify_arch", "arm64", str(exe)], check=True)
    perms = load(Path(os.environ["RUNNER_TEMP"]) / (bundle.name + ".plist"))
    assert "packet-tunnel-provider" in perms["com.apple.developer.networking.networkextension"]
    print(bundle.name, info["CFBundleIdentifier"], info["MinimumOSVersion"], "OK")
