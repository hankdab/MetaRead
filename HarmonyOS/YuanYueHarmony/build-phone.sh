#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
studio="${DEVECO_HOME:-/Applications/DevEco-Studio.app/Contents}"
export DEVECO_SDK_HOME="$studio/sdk"
export JAVA_HOME="$studio/jbr/Contents/Home"
export PATH="$studio/tools/node/bin:$PATH"
assets=entry/src/main/resources/rawfile/reader
if [[ ! -s "$assets/index.html" ]]; then
  echo "请先将 MobileReader/web/ 内的文件同步到 $assets/" >&2
  exit 1
fi
"$studio/tools/hvigor/bin/hvigorw" --mode module -p module=entry@default -p product=default assembleHap --no-daemon
python3 - <<'PY'
import re, zipfile, json
from pathlib import Path
from html.parser import HTMLParser

root = Path('entry/src/main/resources/rawfile/reader')
class Dependencies(HTMLParser):
    def handle_starttag(self, tag, attrs):
        key = {'link':'href', 'script':'src'}.get(tag)
        if key and key in dict(attrs):
            assert (root / dict(attrs)[key]).is_file(), dict(attrs)[key]
Dependencies().feed((root / 'index.html').read_text(encoding='utf-8'))
for css in root.rglob('*.css'):
    for path in re.findall(r"""url\(\s*['"]?([^'"\s)]+)""", css.read_text(encoding='utf-8')):
        if not path.startswith(('data:', '#')):
            assert (css.parent / path).is_file(), path

out = Path('entry/build/default/outputs/default/entry-default-unsigned.hap')
with zipfile.ZipFile(out) as archive:
    assert archive.testzip() is None
    app = json.loads(archive.read('module.json'))['app']
    assert app['bundleName'] == 'com.cyberzen.yuanyue'
    assert app['versionName'] == '1.1.0'
    files = [p for p in root.rglob('*') if p.is_file() and not p.name.startswith('.')]
    for file in files:
        path = file.relative_to(root).as_posix()
        assert re.fullmatch(r'([A-Za-z0-9_-]+/)*[A-Za-z0-9_.-]+',path) and '..' not in path, path
        assert archive.read('resources/rawfile/reader/' + path) == file.read_bytes(), path
    print(f"已核对 {len(files)} 个书架文件，未签名包位于 {out.resolve()}")
PY
