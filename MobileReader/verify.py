"""Verify that both mobile bundles have exactly the expected offline assets."""
from hashlib import sha256
import json
from pathlib import Path
from zipfile import ZipFile

if not __debug__:
    raise SystemExit("Resource checks require Python without -O.")

ROOT = Path(__file__).resolve().parent.parent
web = ROOT / "MobileReader/web"
fonts = ROOT / "Sources/NovelReaderApp/Resources/Fonts"
expected = {source.relative_to(web).as_posix(): source for source in web.rglob("*")
            if source.is_file() and not source.name.startswith(".")}
for file in ("SourceHanSerifCN-Medium.otf", "SourceHanSerif-OFL.txt"):
    expected[file] = fonts / file

for file, prefix in [
    ("Android/YuanYueAndroid/app/build/outputs/apk/debug/app-debug.apk", "assets/reader/"),
    ("HarmonyOS/YuanYueHarmony/entry/build/default/outputs/default/entry-default-unsigned.hap",
     "resources/rawfile/reader/")
]:
    package = ROOT / file
    with ZipFile(package) as archive:
        assert archive.testzip() is None, package
        files = [name[len(prefix):] for name in archive.namelist() if name.startswith(prefix) and not name.endswith('/')]
        assert sorted(files) == sorted(expected), (package, files)
        for name, src in expected.items():
            assert archive.read(prefix + name) == src.read_bytes(), (file, name)
        assert not any(name.lower().endswith(('.epub', '.p12', '.jks', '.keystore', '.p7b')) for name in archive.namelist())
        if file.endswith(".hap"):
            info = json.loads(archive.read('module.json'))
            assert info['app']['bundleName'] == 'com.cyberzen.yuanyue'
            assert 'phone' in info['module']['deviceTypes']
    print(sha256(package.read_bytes()).hexdigest(), package.name, len(files), "verified")
