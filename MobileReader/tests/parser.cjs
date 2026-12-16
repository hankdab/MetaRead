// Run with Node, Playwright and Chrome available. No network or project build required.
const { chromium } = require('playwright');
const { zipSync, strToU8 } = require('../web/vendor/fflate.js');
const path = require('node:path');
const assert = require('node:assert/strict');
const { execFileSync } = require('node:child_process');

const cover = 'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=';
const entries = {
  mimetype: 'application/epub+zip',
  'META-INF/container.xml': '<container><rootfiles><rootfile full-path="OPS/package.opf"/></rootfiles></container>',
  'OPS/package.opf': `<package xmlns:dc="urn:dc"><metadata><dc:title>远方</dc:title><dc:creator>某某</dc:creator>
    <dc:description>&lt;p&gt;书籍简介&lt;/p&gt;</dc:description></metadata><manifest>
    <item id="j" href="../Art/a.png" media-type="image/png" properties="cover-image"/>
    <item id="a" href="a.xhtml" media-type="application/xhtml+xml"/>
    <item id="b" href="b%20b.xhtml" media-type="application/xhtml+xml"/>
    <item id="nav" href="nav.xhtml" properties="nav" media-type="application/xhtml+xml"/>
    </manifest><spine><itemref idref="b"/><itemref idref="a"/></spine></package>`,
  'OPS/a.xhtml': '<html><head><title>书</title><style>bad</style></head><body><h2>归来</h2><p>结尾</p></body></html>',
  'OPS/b b.xhtml': `<p>看<b>海</b>。<br/>日出</p><script>window.ran=true</script>
    <iframe src="https://example.invalid/"></iframe><img src="https://example.invalid/i" onerror="window.ran=true"/>`,
  'OPS/nav.xhtml': '<nav epub:type="toc"><a href="b%20b.xhtml#start">出发</a></nav>',
  'Art/a.png': Buffer.from(cover, 'base64')
};
function zip(extra = {}, level = 6) {
  const files = Object.entries({ ...entries, ...extra }).map(([k,v]) => [k, typeof v === 'string' ? strToU8(v) : v]);
  return Buffer.from(zipSync(Object.fromEntries(files), { level }));
}
(async () => {
  const browser = await chromium.launch({ channel: 'chrome', headless: true });
  try {
    const page = await browser.newPage();
    const requests = [];
    await page.route('**/*', route => { requests.push(route.request().url()); return route.abort(); });
    for (const script of ['vendor/fflate.js','import.js'])
      await page.addScriptTag({ path: path.join(__dirname, '../web', script) });
    const read = (data, name = '测试.epub') => page.evaluate(async ([raw, filename]) => {
      const bytes = Uint8Array.from(atob(raw), c => c.charCodeAt(0));
      return window.YuanImport.read(new File([bytes], filename));
    }, [Buffer.from(data).toString('base64'), name]);
    const source = '第十二章 重逢\r\n汉字\r\n第二卷 出发\n朝阳';
    for (const data of [source, Buffer.from('\ufeff' + source, 'utf16le'),
      Buffer.from('\ufeff' + source, 'utf16le').swap16(),
      execFileSync('iconv', ['-f','UTF-8','-t','GB18030'], { input: source })]) {
      const book = await read(data,'中文.TXT');
      assert.equal(book.title,'中文');
      assert.deepEqual(book.chapters,[{title:'第十二章 重逢',text:'汉字'},{title:'第二卷 出发',text:'朝阳'}]);
    }
    const legacy = await page.evaluate(async () => {
      const file = new File(['旧机文件'], '旧版.txt');
      Object.defineProperty(file, 'arrayBuffer', {value: undefined});
      return (await window.YuanImport.read(file)).chapters[0].text;
    });
    assert.equal(legacy, '旧机文件');
    const long = '字'.repeat(17999) + '🌸'.repeat(24000);
    const chunks = (await read(long,'长篇.txt')).chapters;
    assert.equal(chunks.map(c => c.text).join(''), long);
    assert.ok(chunks.every(c => c.text.length <= 18000 && !/[\uD800-\uDBFF]$/.test(c.text)));
    for (const level of [6,0]) {
      const file = zip({}, level);
      const book = await read(file);
      assert.equal(book.id, (await read(file,'改名.EPUB')).id);
      assert.equal(book.title,'远方');
      assert.equal(book.author,'某某');
      assert.equal(book.summary,'书籍简介');
      assert.equal(book.cover,'data:image/png;base64,' + cover);
      assert.deepEqual(book.chapters,[{title:'出发', text:'看海。\n日出'},{title:'归来',text:'结尾'}]);
    }
    const large = Array.from({length:42000}, (_, i) => String.fromCharCode(0x4e00 + i % 19000)).join('');
    const v2 = await read(zip({
      'OPS/package.opf': entries['OPS/package.opf']
        .replace('</metadata>', '<meta name="cover" content="j"/></metadata>')
        .replace('properties="cover-image"', '')
        .replace('href="nav.xhtml" properties="nav" media-type="application/xhtml+xml"',
          'href="toc.ncx" media-type="application/x-dtbncx+xml"'),
      'OPS/toc.ncx': '<ncx><navMap><navPoint><navLabel><text>相见</text></navLabel><content src="b%20b.xhtml"/></navPoint></navMap></ncx>',
      'OPS/a.xhtml': '<p>' + large + '</p>'
    }));
    assert.equal(v2.chapters[0].title,'相见');
    assert.equal(v2.chapters.slice(1).map(c => c.text).join(''),large);
    assert.equal(v2.cover,'data:image/png;base64,' + cover);
    assert.equal(await page.evaluate(() => window.ran), undefined);
    assert.deepEqual(requests, []);
    await assert.rejects(read(zip({'../escape':'x'})),/不安全/);
    await assert.rejects(read(zip({'OPS/a.xhtml':'字'.repeat(3*1024*1024)})),/过大/);
    const fake = zip();
    fake.writeUInt32LE(1,fake.indexOf(Buffer.from('PK\x01\x02'),fake.indexOf(Buffer.from('PK\x01\x02'))+4)+24);
    await assert.rejects(read(fake), /损坏/);
    await assert.rejects(read('broken'), /损坏/);
    await assert.rejects(read('   ','空.txt'), /没有可读/);
    console.log('TXT, EPUB, inert content and malformed ZIP tests passed');
  } finally { await browser.close(); }
})().catch(e => { console.error(e); process.exitCode = 1; });
