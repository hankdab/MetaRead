"""Produce local phone artifacts and an independently buildable DevEco project."""
from hashlib import sha256
from pathlib import Path
from shutil import copyfile
from zipfile import ZipFile, ZIP_DEFLATED
import subprocess
import sys
import json

if not __debug__:
    raise SystemExit("Package checks require Python without -O.")

base = Path(__file__).resolve().parent
root = base.parent
subprocess.run([sys.executable, str(base / 'verify.py')], check=True)
dest = root / 'dist' / 'MetaRead-Phone-20261216'
dest.mkdir(parents=True, exist_ok=True)
harmony = root / 'HarmonyOS/YuanYueHarmony'
outputs = {
    '元阅-Android-0.2.0-测试版.apk': root / 'Android/YuanYueAndroid/app/build/outputs/apk/debug/app-debug.apk',
    '元阅-HarmonyOS-1.1.0-未签名.hap': harmony / 'entry/build/default/outputs/default/entry-default-unsigned.hap',
    '书架预览.png': root / 'output/playwright/phone-3x.png',
    '书架预览-暖色封面.png': root / 'output/playwright/phone-warm-3x.png',
    '书架预览-横屏.png': root / 'output/playwright/layout740.png',
    '书架预览-无原封面.png': root / 'output/playwright/designed.png',
}
for name, source in outputs.items():
    copyfile(source, dest / name)
# Never copy the machine-specific signing configuration into a distributable project.
profile = harmony / 'build-profile.example.json5'
if json.loads(profile.read_text(encoding='utf-8'))['app']['signingConfigs'] != []:
    raise ValueError("The public build profile must be unsigned.")
project = dest / '元阅-HarmonyOS-1.1.0-DevEco工程.zip'
with ZipFile(project, 'w', compression=ZIP_DEFLATED) as archive:
    archive.write(profile, 'YuanYueHarmony/build-profile.json5')
    for path in sorted(harmony.rglob('*')):
        sub = path.relative_to(harmony)
        if not path.is_file() or path.is_symlink() or any(x.startswith('.') for x in sub.parts):
            continue
        if (sub.parts[0] in ('AppScope', 'hvigor') or sub.as_posix().startswith('entry/src/main/')
                or sub.as_posix() in ('README.md', 'build-phone.sh', 'hvigorfile.ts',
                                      'oh-package.json5', 'entry/build-profile.json5', 'entry/hvigorfile.ts',
                                      'entry/oh-package.json5')):
            assert path.suffix not in ('.p7b','.p12','.jks','.keystore','.cer','.epub')
            archive.write(path, 'YuanYueHarmony/' + sub.as_posix())
with ZipFile(project) as archive:
    assert archive.testzip() is None
    assert 'YuanYueHarmony/entry/src/main/resources/rawfile/reader/index.html' in archive.namelist()
    assert 'YuanYueHarmony/build-profile.json5' in archive.namelist()
files = [dest / name for name in outputs] + [project]
(dest / 'SHA256SUMS.txt').write_text(''.join(sha256(path.read_bytes()).hexdigest() + '  ' + path.name + '\n' for path in files))
print(dest)
