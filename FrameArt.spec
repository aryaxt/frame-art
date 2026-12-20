# PyInstaller build: `pyinstaller FrameArt.spec` (macOS .app or Windows folder with FrameArt.exe)
import sys
from PyInstaller.utils.hooks import collect_submodules

hidden = collect_submodules("samsungtvws") + collect_submodules("webview")
a = Analysis(["launch.py"], datas=[("frameart/ui", "frameart/ui")], hiddenimports=hidden)
pyz = PYZ(a.pure)
icon = "build_assets/icon.icns" if sys.platform == "darwin" else "build_assets/icon.ico"
if sys.platform == "win32":
    # One file to download and double-click.
    exe = EXE(pyz, a.scripts, a.binaries, a.datas, name="FrameArt", console=False, icon=icon, upx=False)
else:
    exe = EXE(pyz, a.scripts, [], exclude_binaries=True, name="FrameArt", console=False, icon=icon)
    coll = COLLECT(exe, a.binaries, a.datas, name="FrameArt")
if sys.platform == "darwin":
    app = BUNDLE(coll, name="Frame Art.app", icon=icon, bundle_identifier="io.github.aryaxt.frameart",
                 info_plist={
                     "CFBundleShortVersionString": "1.2.0",
                     "NSHighResolutionCapable": True,
                     "LSMinimumSystemVersion": "11.0",
                     "NSLocalNetworkUsageDescription": "Frame Art finds your Samsung Frame TV on your Wi-Fi and sends paintings to it.",
                     "NSBonjourServices": ["_samsungmsf._tcp"],
                 })
