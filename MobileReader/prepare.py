"""Stage the same offline reader and its font in both phone projects."""
from pathlib import Path
import shutil

HERE = Path(__file__).resolve().parent
ROOT = HERE.parent
FONT = ROOT / "Sources/NovelReaderApp/Resources/Fonts"
profile = ROOT / "HarmonyOS/YuanYueHarmony/build-profile.json5"
if not profile.exists():
    # DevEco saves machine-specific signing material here. Keep it out of Git.
    shutil.copyfile(profile.with_name("build-profile.example.json5"), profile)
DESTINATIONS = [
    ROOT / "Android/YuanYueAndroid/app/src/main/assets/reader",
    ROOT / "HarmonyOS/YuanYueHarmony/entry/src/main/resources/rawfile/reader",
]
assets = {p.relative_to(HERE / 'web'): p for p in (HERE / 'web').rglob('*') if p.is_file() and not p.name.startswith('.')}
for name in ('SourceHanSerifCN-Medium.otf', 'SourceHanSerif-OFL.txt'):
    assets[Path(name)] = FONT / name
for target in DESTINATIONS:
    for rel, source in assets.items():
        dest = target / rel
        dest.parent.mkdir(parents=True, exist_ok=True)
        shutil.copyfile(source, dest)
    print(f"{len(assets)} files staged in {target.relative_to(ROOT)}")
