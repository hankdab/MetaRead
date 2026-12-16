// Keep chapter bodies and artwork out of the shelf index. A book is written atomically.
window.YuanLibrary = (() => {
  'use strict';
  let db;
  function open() {
    return new Promise((resolve, reject) => {
      const req = indexedDB.open('YuanYuePhone', 1);
      req.onupgradeneeded = () => {
        ['books', 'chapters', 'covers', 'state'].forEach(name => req.result.createObjectStore(name));
      };
      req.onsuccess = () => {
        db = req.result;
        db.onversionchange = () => db.close();
        resolve();
      };
      req.onerror = () => reject(req.error);
    });
  }
  function transaction(names, mode, execute) {
    return new Promise((resolve, reject) => {
      const tx = db.transaction(names, mode);
      let req;
      tx.oncomplete = () => resolve(req && req.result);
      tx.onabort = () => reject(tx.error || new Error('无法保存书库'));
      try { req = execute(name => tx.objectStore(name)); }
      catch (error) { tx.abort(); reject(error); }
    });
  }
  const get = (store, key) => transaction(store, 'readonly', t => t(store).get(key));
  const put = (store, key, value) => transaction(store, 'readwrite', t => t(store).put(value, key));
  async function add(source) {
    const {id, title, author, format, chapters, cover, summary} = source;
    let total = 0;
    const contents = chapters.map(chapter => {
      const start = total;
      total += Math.max(1, chapter.text.length);
      return {title:chapter.title, start};
    });
    const item = {id, title, author, format, contents, summary:summary || '', total,
      hasCover:!!cover, created:Date.now(), chapter:0, offset:0, progress:0, started:false};
    await transaction(['books','chapters','covers'], 'readwrite', store => {
      store('books').add(item, id);
      if (cover) store('covers').put(cover, id);
      const bodies = store('chapters');
      chapters.forEach((c, i) => bodies.put(c.text, [id, i]));
    });
    return item;
  }
  function remove(id) {
    return transaction(['books','covers','chapters'], 'readwrite', store => {
      store('books').delete(id);
      store('covers').delete(id);
      store('chapters').delete(IDBKeyRange.bound([id, 0], [id, Number.MAX_SAFE_INTEGER]));
    });
  }
  return {
    open, add, remove,
    all: () => transaction('books', 'readonly', t => t('books').getAll()),
    chapter: (id, i) => get('chapters', [id, i]),
    artwork: id => get('covers', id),
    update: book => put('books', book.id, book),
    state: key => get('state', key),
    save: (key, value) => put('state', key, value)
  };
})();
