// Offline book import. Load vendor/fflate.js (fflate 0.8.3, MIT) first.
(function () {
  'use strict';
  const MiB = 1048576;
  class ImportError extends Error {}
  function check(ok, message = 'EPUB 压缩包损坏或格式不受支持。') {
    if (!ok) throw new ImportError(message);
  }

  // Content ID works on file:// and custom WebView origins without SubtleCrypto.
  function contentId(bytes) {
    let a = 2166136261, b = 5381;
    for (const n of bytes) {
      a = Math.imul(a ^ n, 16777619);
      b = Math.imul(b, 33) ^ n;
    }
    return 'local-' + bytes.length + '-' + (a >>> 0).toString(16).padStart(8, '0')
      + (b >>> 0).toString(16).padStart(8, '0');
  }

  function decode(bytes) {
    let encoding = '';
    if (bytes[0] === 255 && bytes[1] === 254) encoding = 'utf-16le';
    if (bytes[0] === 254 && bytes[1] === 255) encoding = 'utf-16be';
    if (!encoding && bytes.length % 2 === 0) {
      // UTF-16 without a BOM often has zero bytes alongside ASCII and newlines.
      const counts = [0, 0];
      for (let i = 0; i < Math.min(8192, bytes.length); i++)
        if (bytes[i] === 0) counts[i % 2]++;
      if (counts[1] > counts[0] * 4) encoding = 'utf-16le';
      if (counts[0] > counts[1] * 4) encoding = 'utf-16be';
    }
    for (const label of encoding ? [encoding] : ['utf-8', 'gb18030']) {
      try { return new TextDecoder(label, { fatal: true }).decode(bytes); }
      catch (_) { /* try the next supported encoding */ }
    }
    throw new ImportError('无法识别文字编码，请将文件转为 UTF-8 后重试。');
  }

  const heading = /^(?:第\s*[〇○零一二三四五六七八九十百千万亿两廿卅0-9０-９]+\s*[章回节卷部篇集]|(?:chapter|part|book)\s+(?:\d+|[ivxlcdm]+)\b|(?:序章|序言|楔子|前言|后记|终章|尾声|番外)(?:$|[\s：:（(一二三四五六七八九十\d]))/i;
  const partSize = 18000;
  function append(chapters, name, source) {
    const text = source.trim();
    for (let start = 0, part = 1; start < text.length; part++) {
      let end = Math.min(start + partSize, text.length);
      if (end < text.length) {
        const cut = text.slice(end - 2000, end).search(/[。！？.!?\n][^。！？.!?\n]*$/);
        if (cut >= 0) end += cut - 1999;
        if (/[\uD800-\uDBFF]/.test(text[end - 1])) end--;
      }
      const chunk = text.slice(start, end).trim();
      if (chunk) chapters.push({ title: part === 1 ? name : name + '（' + part + '）', text: chunk });
      check(chapters.length <= 20000, '章节过多，请分册导入。');
      start = end;
    }
  }

  function plain(bytes, title) {
    const text = decode(bytes).replace(/\r\n?/g, '\n');
    check(!text.includes('\0'), '文件含有非文本内容，请选择 TXT 小说。');
    const chapters = [];
    let name = '正文', start = 0;
    for (let pos = 0; pos < text.length;) {
      let end = text.indexOf('\n', pos);
      if (end < 0) end = text.length;
      if (end - pos <= 100) {
        const line = text.slice(pos, end).trim();
        if (heading.test(line)) {
          const previous = text.slice(start, pos).trim();
          append(chapters, name, previous || (start ? name : ''));
          name = line;
          start = end + 1;
        }
      }
      pos = end + 1;
    }
    append(chapters, name, text.slice(start).trim() || (start ? name : ''));
    return { title, author: '', chapters, cover: '' };
  }

  const crcTable = Uint32Array.from({ length: 256 }, (_, value) => {
    for (let bit = 0; bit < 8; bit++)
      value = (value >>> 1) ^ ((value & 1) ? 0xedb88320 : 0);
    return value;
  });
  function crc32(bytes) {
    let crc = -1;
    for (const n of bytes) crc = (crc >>> 8) ^ crcTable[(crc ^ n) & 255];
    return ~crc >>> 0;
  }

  // Read the ZIP directory before inflating anything. Never write member paths to disk.
  function archive(bytes) {
    const view = new DataView(bytes.buffer, bytes.byteOffset, bytes.byteLength);
    const u16 = i => view.getUint16(i, true);
    const u32 = i => view.getUint32(i, true);
    const utf8 = new TextDecoder('utf-8', { fatal: true });
    let end = bytes.length - 22;
    while (end >= Math.max(0, bytes.length - 65557)) {
      if (u32(end) === 0x06054b50 && end + 22 + u16(end + 20) === bytes.length) break;
      end--;
    }
    check(end >= Math.max(0, bytes.length - 65557) && !u32(end + 4));
    const count = u16(end + 10);
    check(count === u16(end + 8) && count <= 12000, 'EPUB 分卷或文件数量超出限制。');
    let cursor = u32(end + 16), total = 0;
    const directory = cursor, entries = new Map();
    check(cursor + u32(end + 12) === end);
    for (let i = 0; i < count; i++) {
      check(cursor + 46 <= end && u32(cursor) === 0x02014b50);
      const flags = u16(cursor + 8), method = u16(cursor + 10), crc = u32(cursor + 16);
      const compressed = u32(cursor + 20), size = u32(cursor + 24);
      const length = u16(cursor + 28), local = u32(cursor + 42);
      check(!(flags & 65), '暂不支持加密的 EPUB。');
      check((method === 0 || method === 8) && length > 0 && length <= 2048);
      check((total += size) <= 384 * MiB, 'EPUB 解压后体积过大，请分册导入。');
      const path = utf8.decode(bytes.subarray(cursor + 46, cursor + 46 + length));
      check(!/^[\/]|[\\:\x00-\x1f]/.test(path) && !path.split('/').some(v => v === '..' || v === '.')
        && !entries.has(path), 'EPUB 含不安全或重复的文件路径。');
      check(local + 30 <= directory && u32(local) === 0x04034b50 && u16(local + 6) === flags
        && u16(local + 8) === method && u16(local + 26) === length);
      const data = local + 30 + length + u16(local + 28);
      check(data + compressed <= directory && utf8.decode(bytes.subarray(local + 30, local + 30 + length)) === path);
      entries.set(path, { data, compressed, size, method, crc });
      cursor += 46 + length + u16(cursor + 30) + u16(cursor + 32);
    }
    check(cursor === end);
    let budget = 64 * MiB;
    function get(path, limit = 8 * MiB) {
      const item = entries.get(path);
      check(item, 'EPUB 缺少必要文件，请检查原书是否完整。');
      const { size, compressed, data, method, crc } = item;
      check(size <= limit && (budget -= size) >= 0, 'EPUB 正文或单个文件过大，请分册导入。');
      let result = bytes.subarray(data, data + compressed);
      if (method === 8) {
        // Bound actual output too, even when the directory lies about member size.
        const output = new Uint8Array(size);
        let used = 0;
        const stream = new window.fflate.Inflate(chunk => {
          check(used + chunk.length <= size);
          output.set(chunk, used);
          used += chunk.length;
        });
        for (let p = 0; p < compressed; p += 4096)
          stream.push(result.subarray(p, p + 4096), p + 4096 >= compressed);
        check(used === size);
        result = output;
      }
      check(result.length === size && crc32(result) === crc, 'EPUB 内容校验失败，请重新获取原书。');
      return result;
    }
    return { get, has: path => entries.has(path) };
  }

  function resolve(base, href) {
    if (!href || href.length > 2048) return '';
    let name;
    try { name = decodeURIComponent(href.split(/[?#]/, 1)[0]); }
    catch (_) { return ''; }
    if (!name || /^[\/]|[\\:\x00-\x1f]/.test(name)) return '';
    const parts = base.split('/').slice(0, -1);
    for (const part of name.split('/')) {
      if (part === '..') {
        if (!parts.length) return '';
        parts.pop();
      } else if (part && part !== '.') parts.push(part);
    }
    return parts.join('/');
  }

  function xml(zip, path) {
    const source = decode(zip.get(path, 3 * MiB));
    check(!/<!ENTITY|<!DOCTYPE[^>]*\[/i.test(source), 'EPUB 包含不支持的 XML 声明。');
    const doc = new DOMParser().parseFromString(source, 'application/xml');
    check(!doc.querySelector('parsererror'), 'EPUB 书籍信息格式有误。');
    return doc;
  }
  function tags(node, name) { return Array.from(node.getElementsByTagNameNS('*', name)); }
  function label(node) { return node ? node.textContent.replace(/\s+/g, ' ').trim().slice(0, 300) : ''; }

  // Template content stays in an inert document. Never attach book markup to the UI.
  function fragment(source) {
    const template = document.createElement('template');
    template.innerHTML = source;
    const root = template.content;
    root.querySelectorAll('script,style,noscript,iframe,object,embed,svg,canvas,template,rt,rp,[hidden]')
      .forEach(node => node.remove());
    return root;
  }

  function body(root) {
    root.querySelectorAll('title').forEach(node => node.remove());
    const blocks = /^(p|div|section|article|header|footer|li|blockquote|pre|tr|br|h[1-6]|hr|figure|figcaption)$/;
    const chunks = [];
    function walk(node, depth) {
      check(depth < 600, 'EPUB 页面结构过于复杂。');
      if (node.nodeType === 3) {
        chunks.push(node.data.replace(/[\t\r\n ]+/g, ' '));
        return;
      }
      const block = blocks.test(node.localName);
      if (block) chunks.push('\n');
      for (let child = node.firstChild; child; child = child.nextSibling) walk(child, depth + 1);
      if (block) chunks.push('\n');
    }
    walk(root, 0);
    return chunks.join('').replace(/ *\n[ \n]*/g, '\n').trim();
  }

  function coverUrl(zip, path) {
    if (!zip.has(path)) return '';
    const bytes = zip.get(path, 6 * MiB);
    const prefix = String.fromCharCode(...bytes.subarray(0, 12));
    let type = '';
    if (prefix.startsWith('\xff\xd8\xff')) type = 'jpeg';
    if (prefix.startsWith('\x89PNG\r\n\x1a\n')) type = 'png';
    if (/^GIF8[79]a/.test(prefix)) type = 'gif';
    if (prefix.startsWith('RIFF') && prefix.slice(8) === 'WEBP') type = 'webp';
    if (!type) return '';
    let raw = '';
    for (let pos = 0; pos < bytes.length; pos += 8192)
      raw += String.fromCharCode(...bytes.subarray(pos, pos + 8192));
    return 'data:image/' + type + ';base64,' + btoa(raw);
  }

  function epub(bytes, fallback) {
    const zip = archive(bytes);
    const container = xml(zip, 'META-INF/container.xml');
    const file = tags(container, 'rootfile')[0];
    check(file, 'EPUB 缺少书籍目录。');
    const opf = resolve('', file.getAttribute('full-path'));
    const pkg = xml(zip, opf);
    const metadata = tags(pkg, 'metadata')[0] || pkg;
    const title = label(tags(metadata, 'title')[0]) || fallback;
    const author = tags(metadata, 'creator').map(label).filter(Boolean).join('、').slice(0, 300);
    const description = tags(metadata, 'description')[0];
    const summary = description ? body(fragment(description.textContent)).slice(0, 4000) : '';
    const meta = tags(metadata, 'meta').find(m => m.getAttribute('name') === 'cover');
    const coverId = meta && meta.getAttribute('content');
    const items = new Map();
    let coverPath = '', nav = '', ncx = '', coverScore = 0;
    for (const item of tags(pkg, 'item')) {
      const id = item.getAttribute('id'), path = resolve(opf, item.getAttribute('href'));
      const mime = item.getAttribute('media-type') || '';
      const props = (item.getAttribute('properties') || '').split(/\s+/);
      if (!id || !path) continue;
      items.set(id, { path, mime });
      if (props.includes('nav')) nav = path;
      if (mime === 'application/x-dtbncx+xml') ncx = path;
      if (mime.startsWith('image/') && zip.has(path)) {
        const score = props.includes('cover-image') ? 3 : id === coverId ? 2 :
          /cover/i.test(id + ' ' + path.split('/').pop()) ? 1 : 0;
        if (score > coverScore) { coverPath = path; coverScore = score; }
      }
    }
    const labels = new Map();
    function remember(path, text) {
      if (path && text && !labels.has(path)) labels.set(path, text);
    }
    // EPUB 3 navigation and EPUB 2 NCX files are optional.
    try {
      if (zip.has(nav)) {
        const page = fragment(decode(zip.get(nav, 2 * MiB)));
        const toc = Array.from(page.querySelectorAll('nav')).find(n => n.getAttribute('epub:type') === 'toc');
        for (const link of (toc || page).querySelectorAll('a[href]'))
          remember(resolve(nav, link.getAttribute('href')), label(link));
      }
      if (zip.has(ncx)) {
        for (const point of tags(xml(zip, ncx), 'navPoint')) {
          const children = Array.from(point.children);
          const name = children.find(n => n.localName === 'navLabel');
          const link = children.find(n => n.localName === 'content');
          if (link) remember(resolve(ncx, link.getAttribute('src')), label(name));
        }
      }
    } catch (_) { /* fall back to headings in each chapter */ }
    const chapters = [], seen = new Set();
    for (const ref of tags(pkg, 'itemref')) {
      const item = items.get(ref.getAttribute('idref'));
      if (!item || !(/html/i.test(item.mime) || /\.x?html?$/i.test(item.path))) continue;
      const path = item.path;
      if (seen.has(path) || path === nav) continue;
      seen.add(path);
      const page = fragment(decode(zip.get(path)));
      if (!coverPath && /cover/i.test(path)) {
        const image = page.querySelector('img[src]');
        if (image) coverPath = resolve(path, image.getAttribute('src'));
      }
      const head = label(page.querySelector('h1,h2,h3,h4,h5,h6'));
      const pageTitle = label(page.querySelector('title'));
      let text = body(page);
      if (!text) continue;
      const name = labels.get(path) || head || (pageTitle !== title && pageTitle)
        || ('第 ' + (chapters.length + 1) + ' 章');
      const line = text.split('\n', 1)[0];
      if (text.length > line.length && line.replace(/\s+/g, ' ') === name) text = text.slice(line.length);
      append(chapters, name, text);
    }
    check(chapters.length, '未找到可读正文，请检查是否为加密书或纯图片 EPUB。');
    let cover = '';
    try { cover = coverUrl(zip, coverPath); }
    catch (_) { /* a damaged or oversized cover does not prevent reading */ }
    return { title, author, summary, chapters, cover };
  }

  async function read(file) {
    const name = String(file.name || '');
    const format = name.split('.').pop().toUpperCase();
    check(format === 'TXT' || format === 'EPUB', '请选择 TXT 或 EPUB 文件。');
    const limit = format === 'TXT' ? 32 : 96;
    const message = format + ' 文件不能超过 ' + limit + ' MB，请分册导入。';
    check(!(file.size > limit * MiB), message);
    let bytes;
    try {
      let data;
      if (typeof file.arrayBuffer === 'function') data = await file.arrayBuffer();
      else if (file.bytes instanceof Uint8Array || file.bytes instanceof ArrayBuffer) data = file.bytes;
      else data = await new Promise((resolve, reject) => {
        const reader = new FileReader();
        reader.onload = () => resolve(reader.result);
        reader.onerror = reader.onabort = () => reject(reader.error);
        reader.readAsArrayBuffer(file);
      });
      bytes = data instanceof Uint8Array ? data : new Uint8Array(data);
    } catch (_) { throw new ImportError('读取文件失败，请重新选择本地文件。'); }
    check(bytes.length, '文件为空。');
    check(bytes.length <= limit * MiB, message);
    const title = name.replace(/\.[^.]+$/, '').trim() || '未命名';
    try {
      const book = format === 'TXT' ? plain(bytes, title) : epub(bytes, title);
      check(book.chapters.length, '文件中没有可读文字。');
      return { id: contentId(bytes), format, ...book };
    } catch (e) {
      if (e instanceof ImportError) throw e;
      throw new ImportError(format + ' 解析失败，请检查原文件是否完整。');
    }
  }
  window.YuanImport = { read };
})();
