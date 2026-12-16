"""Generate deterministic local import fixtures only. Never copy these into web/."""
from pathlib import Path
from zipfile import ZipFile, ZipInfo, ZIP_STORED, ZIP_DEFLATED
from xml.etree import ElementTree as ET
from xml.sax.saxutils import escape
from struct import pack
from zlib import compress, crc32

ROOT = Path(__file__).resolve().parents[2]
OUTPUT = ROOT / 'output/playwright/books'
BOOKS = [
    ('边城', '沈从文', '湘西小镇的渡口边，翠翠与爷爷相依为命。一场端午龙舟赛，悄悄改变了她的生活。'),
    ('城南旧事', '林海音', '小英子穿过老北京的胡同，记下童年遇见的人和一次次告别。'),
    ('海底两万里', '儒勒·凡尔纳', '阿龙纳斯教授登上鹦鹉螺号，跟随尼摩船长穿越海底森林与极地冰川。'),
    ('瓦尔登湖', '梭罗', '梭罗在湖畔搭起木屋，记录四季的变化，思考一个人真正需要怎样的生活。'),
    ('献给阿尔吉侬的花束', '丹尼尔·凯斯', '查理用一篇篇进步报告，记录自己与小白鼠阿尔吉侬共同经历的实验。'),
]
TITLES = ['第一章 清晨', '第二章 途中', '第三章 灯火']
# Original placeholders for layout and scrolling, not excerpts from the named works.
PARAGRAPHS = [
    ['清早，窗台上落了一片叶子。我把它夹进书里，背起包出了门。',
     '街角的店铺刚刚开门，老板正在把一张小桌搬到树下。'],
    [f'走到第{number}处路标，我停下来翻开随身带的笔记本。纸页上留着昨夜的几行字，旁边还画了一张简略的地图。'
     '沿着那条细细的线往前看，路在两棵树之间拐了个弯，远处有人推着自行车慢慢走来。'
     for number in range(1, 101)],
    ['归来的时候，窗前亮起了一盏灯。我从书中取出那片叶子，在背面写下今天的日期。']
]


def test_cover(number):
    """Generate a distinct, reproducible RGB fixture for each test title."""
    def chunk(tag, data):
        return pack('>I', len(data)) + tag + data + pack('>I', crc32(tag + data))

    paper, ink = [
        ('dae1d2', '2d6059'), ('e9ad81', '8c3934'), ('15394c', '79bdbd'),
        ('e6e4ca', '727a55'), ('c1b1cd', '473862'),
    ][number - 1]
    paper, ink = bytes.fromhex(paper), bytes.fromhex(ink)
    width, height = 240, 360
    rows = bytearray()
    for y in range(height):
        rows.append(0)
        for x in range(width):
            radius2 = (x - 120) ** 2 + (y - 158) ** 2
            ring = radius2 < 88 ** 2 and radius2 % (1100 + number * 350) < 650
            bar = 40 <= x < 200 and 282 <= y < 282 + number * 6
            rows.extend(ink if ring or bar or x < 8 else paper)
    return (b'\x89PNG\r\n\x1a\n' +
            chunk(b'IHDR', pack('>IIBBBBB', width, height, 8, 2, 0, 0, 0)) +
            chunk(b'IDAT', compress(rows)) + chunk(b'IEND', b''))


def epub(number, title, author, description):
    cover = test_cover(number)
    assert cover.startswith(b'\x89PNG\r\n\x1a\n')
    path = OUTPUT / f'{title}.epub'
    items = ''.join(f'<item id="c{i}" href="{i}.xhtml" media-type="application/xhtml+xml"/>' for i in range(1, 4))
    refs = ''.join(f'<itemref idref="c{i}"/>' for i in range(1, 4))
    links = ''.join(f'<li><a href="{i}.xhtml">{heading}</a></li>' for i, heading in enumerate(TITLES, 1))
    with ZipFile(path, 'w') as out:
        def write(name, content):
            method = ZIP_STORED if name in ('mimetype', 'OPS/cover.png') else ZIP_DEFLATED
            out.writestr(ZipInfo(name), content, compress_type=method)

        def page(name, heading, body):
            write(f'OPS/{name}.xhtml', f"""<html xmlns="http://www.w3.org/1999/xhtml" xmlns:epub="http://www.idpf.org/2007/ops" xml:lang="zh">
<head><title>{heading}</title></head><body><h1>{heading}</h1>{body}</body></html>""")

        write('mimetype', 'application/epub+zip')
        write('META-INF/container.xml', """<container version="1.0" xmlns="urn:oasis:names:tc:opendocument:xmlns:container">
<rootfiles><rootfile full-path="OPS/book.opf" media-type="application/oebps-package+xml"/></rootfiles></container>""")
        write('OPS/book.opf', f"""<package xmlns="http://www.idpf.org/2007/opf" version="3.0" unique-identifier="uid">
<metadata xmlns:dc="http://purl.org/dc/elements/1.1/">
<dc:identifier id="uid">urn:yuan:fixture:{number}</dc:identifier><dc:language>zh</dc:language>
<dc:title>{escape(title)}</dc:title><dc:creator>{escape(author)}</dc:creator>
<dc:description>{escape(description)}</dc:description><meta property="dcterms:modified">2026-01-01T00:00:00Z</meta>
</metadata><manifest><item id="cover" href="cover.png" media-type="image/png" properties="cover-image"/>
<item id="nav" href="nav.xhtml" properties="nav" media-type="application/xhtml+xml"/>{items}
</manifest><spine>{refs}</spine></package>""")
        write('OPS/cover.png', cover)
        page('nav', '目录', f'<nav epub:type="toc"><ol>{links}</ol></nav>')
        for i, (heading, paragraphs) in enumerate(zip(TITLES, PARAGRAPHS), 1):
            page(i, heading, ''.join(f'<p>{escape(p)}</p>' for p in paragraphs))
    with ZipFile(path) as book:
        assert book.testzip() is None and book.read('OPS/cover.png') == cover
        for name in book.namelist():
            if name.endswith(('.xml', '.opf', '.xhtml')):
                ET.fromstring(book.read(name))
    print(path)


if __name__ == '__main__':
    OUTPUT.mkdir(parents=True, exist_ok=True)
    for index, record in enumerate(BOOKS, 1):
        epub(index, *record)
    for title in ('红楼梦', '月亮与六便士'):
        path = OUTPUT / f'{title}.txt'
        # Keep TXT bytes distinct so the content-based importer retains both.
        text = '\n\n'.join('\n'.join([heading, *ps]) for heading, ps in zip(TITLES, PARAGRAPHS))
        path.write_text(text.replace('一片叶子', '一片枫叶' if title == '红楼梦' else '一片银杏叶'), encoding='utf-8')
        print(path)
