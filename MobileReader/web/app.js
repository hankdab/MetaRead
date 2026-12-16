(() => {
  'use strict';
  const $=id=>document.getElementById(id);
  const library=window.YuanLibrary;
  const filters=Array.from(document.querySelectorAll('.filters button'));
  const home=$('home'), reader=$('reader'), scroll=$('scroll'), panel=$('panel'), overlay=$('overlay');
  let books=[], selected=null, active=null, filter=0, ready=false, importing=false;
  let prefs={theme:'paper',size:20,leading:1.9};
  let timer, restoreFocus, loadNumber=0, saving, previousRange=0;
  const shelf=YuanShelf($('gallery'),showBook,book=>openBook(book));
  const percent=b=>(b.progress>=1 ? 100 : Math.min(99,Math.round(100*b.progress)))+'%';
  const status=b=>b.progress>=1 ? 3 : b.started ? 1 : 2;
  function notice(text,ms=2600){
    clearTimeout(timer);
    $('message').textContent=text;
    $('message').hidden=false;
    if(ms)timer=setTimeout(()=>$('message').hidden=true,ms);
  }
  function failure(error){
    notice(error.name==='QuotaExceededError' ? '存储空间不足，请清理后重试' : '本地书库读写失败，请检查设备存储空间',4000);
  }
  function showBook(book) {
    selected=book;
    library.save('last',book.id).catch(failure);
    $('title').textContent=book.title;
    $('title').classList.toggle('long',Array.from(book.title).length>9);
    $('byline').textContent=[book.author,book.format].filter(Boolean).join('   ·   ');
    $('chapter').textContent=book.contents[book.chapter].title;
    $('percent').textContent=percent(book);
    for(const id of ['white','black'])$(id).setAttribute('offset',String(book.progress));
    $('read').setAttribute('aria-label',(book.started?'继续阅读':'开始阅读')+'，'+percent(book));
    $('synopsis').hidden=!book.summary;
    $('synopsis').textContent=book.summary;
  }
  function refresh(id=selected && selected.id, next=filter){
    filter=next;
    filters[0].parentNode.style.setProperty('--tab',filter*100+'%');
    filters.forEach((button,i)=>button.setAttribute('aria-pressed',String(i===filter)));
    const list=books.filter(b=>!filter || status(b)===filter);
    const index=Math.max(0,list.findIndex(b=>b.id===id));
    $('stage').hidden=!list.length;
    $('empty').hidden=!!list.length;
    $('prev').disabled=$('next').disabled=list.length<2;
    if(list.length)showBook(list[index]);
    else {
      $('emptyTitle').textContent=filter ? '暂无'+filters[filter].textContent+'书籍' : '从一本书开始';
      $('hint').textContent=filter ? '切换到全部，看看书架上的其他书' : '导入手机里的 TXT 或 EPUB';
      $('first').textContent=filter ? '查看全部书籍' : '导入书籍';
      document.querySelector('.serverLink').hidden=!!filter;
    }
    shelf.set(list,index);
    home.scrollTop=0;
  }
  function choose(){
    if(!ready)return notice('本地书库尚未就绪');
    if(!importing)$('files').click();
  }
  $('first').onclick=()=>filter ? refresh(undefined,0) : choose();
  $('add').onclick=choose;
  $('files').onchange=async e=>{
    const files=Array.from(e.target.files);
    e.target.value='';
    if(importing || !files.length)return;
    importing=true;
    home.inert=true;
    home.classList.add('importing');
    const added=[],errors=[];
    let existing;
    try{
      for(const file of files){
        notice('正在导入 '+file.name,0);
        await new Promise(r=>setTimeout(r,16));
        try{
          const raw=await YuanImport.read(file);
          if(books.some(b=>b.id===raw.id)){existing=raw.id;continue;}
          const book=await library.add(raw);
          books.unshift(book);
          added.push(book);
        }catch(error){
          errors.push(file.name+' · '+(error.name==='QuotaExceededError' ? '可用空间不足' : error.message));
        }
      }
      if(added.length || existing) refresh(added.length ? added[0].id : existing,0);
      if(errors.length){
        $('message').hidden=true;
        sheet('部分文件未导入');
        paragraph(errors.join('\n\n'));
      }else notice(added.length ? '已加入书架' : '书已在书架中，保留原阅读位置',1700);
    }finally{
      importing=false;
      home.inert=!overlay.hidden;
      home.classList.remove('importing');
    }
  };
  filters.forEach((button,i)=>{
    button.onclick=()=>refresh(undefined,i);
    button.onkeydown=e=>{
      const to={ArrowLeft:(i+3)%4,ArrowRight:(i+1)%4,Home:0,End:3}[e.key];
      if(to===undefined)return;
      e.preventDefault();filters[to].focus();filters[to].click();
    };
  });
  $('shelfHome').onclick=()=>refresh(undefined,0);
  $('prev').onclick=()=>shelf.move(-1);
  $('next').onclick=()=>shelf.move(1);
  $('read').onclick=()=>openBook(selected);

  function sheet(title){
    if(overlay.hidden)restoreFocus=document.activeElement;
    $('sheetTitle').textContent=title;
    panel.textContent='';
    overlay.hidden=false;
    (active ? reader : home).inert=true;
    $('closeButton').focus({preventScroll:true});
    panel.scrollTop=0;
  }
  function close(){
    if(overlay.hidden)return;
    overlay.hidden=true;
    reader.inert=home.inert=false;
    panel.textContent='';
    if(restoreFocus && restoreFocus.isConnected)restoreFocus.focus({preventScroll:true});
  }
  $('closeButton').onclick=close;
  overlay.onclick=e=>{if(e.target===overlay)close();};
  function action(title,handler,style='',parent=panel) {
    const b=document.createElement('button');
    b.textContent=title;b.onclick=handler;b.className=style;parent.appendChild(b);return b;
  }
  function paragraph(text){
    const p=document.createElement('p');
    p.textContent=text;panel.appendChild(p);
  }
  function searchable(items,descriptor,onChoose,placeholder,current=-1){
    const input=document.createElement('input');
    input.type='search';input.placeholder=placeholder;input.setAttribute('aria-label',placeholder);
    panel.appendChild(input);
    const draw=()=>{
      const q=input.value.trim().toLowerCase();
      while(input.nextSibling)input.nextSibling.remove();
      let found=0;
      const start=!q && current>50 ? current-35 : 0;
      let index=start;
      const showBatch=()=>{
        const end=found+100;
        while(index<items.length && found<end) {
          const i=index++, text=descriptor(items[i],i);
          if(q && !text.toLowerCase().includes(q))continue;
          const button=action(text,()=>{close();onChoose(items[i],i);},i===current?'active':'');
          if(i===current && !q)requestAnimationFrame(()=>button.scrollIntoView({block:'center'}));
          found++;
        }
        if(index<items.length){
          const more=action('显示更多',()=>{more.remove();showBatch();},'active');
        }
        if(!found)paragraph('没有匹配的内容');
      };
      if(start>0){
        const previous=action('显示前面的章节',()=>{
          const fragment=document.createDocumentFragment();
          for(let i=Math.max(0,previous.end-100);i<previous.end;i++)
            action(descriptor(items[i],i),()=>{close();onChoose(items[i],i);},'',fragment);
          previous.after(fragment);
          previous.end=Math.max(0,previous.end-100);
          if(!previous.end)previous.remove();
        },'active');
        previous.end=start;
      }
      showBatch();
    };
    input.oninput=draw;draw();
    if(current===-1)input.focus();
  }
  $('find').onclick=()=>{
    sheet('搜索书架');
    if(!books.length){paragraph('书架还是空的');action('导入书籍',()=>{close();choose();});return;}
    searchable(books,b=>[b.title,b.author].filter(Boolean).join(' · '),b=>refresh(b.id,0),'书名或作者');
  };
  $('synopsis').onclick=()=>{sheet(selected.title);paragraph(selected.summary);};
  function contents(book){
    sheet('章节目录');
    searchable(book.contents,c=>c.title,(_,i)=>openBook(book,i,0),'搜索章节',book.chapter);
  }
  async function saveStatus(b,done) {
    const next={...b,started:done,progress:done?1:0,offset:done?1:0,chapter:done?b.contents.length-1:0};
    try{await library.update(next);Object.assign(b,next);close();refresh(b.id,0);}
    catch(error){failure(error);}
  }
  $('more').onclick=()=>{
    const book=selected;
    sheet(book.title);
    paragraph([book.author,book.format,book.contents.length+' 章','已保存在本机'].filter(Boolean).join('  ·  '));
    action('章节目录',()=>contents(book));
    if(book.summary)action('书籍简介',()=>$('synopsis').click());
    if(book.started)action('标记为未读',()=>saveStatus(book,false));
    if(book.progress<1)action('标记为已读',()=>saveStatus(book,true));
    action('从书架移除',()=>{
      sheet('移除《'+book.title+'》？');
      paragraph('将删除本机书架中的副本和阅读进度，原始文件会保留。');
      action('确认移除',async()=>{
        try{
          await library.remove(book.id);
          books=books.filter(b=>b.id!==book.id);
          YuanJacket.forget(book.id);
          close();refresh(null,books.length?filter:0);
        }catch(error){failure(error);}
      },'danger');
      action('取消',close);
    },'danger');
  };

  function range(){return Math.max(0,scroll.scrollHeight-scroll.clientHeight);}
  function restore() {
    if(!active)return;
    previousRange=range();
    scroll.scrollTop=previousRange*active.offset;
  }
  function progress(){
    const b=active;
    if(!b)return;
    const start=b.contents[b.chapter].start;
    const end=b.chapter+1<b.contents.length ? b.contents[b.chapter+1].start : b.total;
    b.progress=(start+(end-start)*b.offset)/b.total;
    $('readingPercent').textContent=percent(b);
  }
  function persist(){
    clearTimeout(saving);
    if(active)library.update(active).catch(failure);
  }
  function applyPrefs() {
    document.body.dataset.theme=active ? prefs.theme : 'paper';
    reader.style.setProperty('--size',prefs.size+'px');
    reader.style.setProperty('--leading',prefs.leading);
    restore();
  }
  async function openBook(book,index=book.chapter,offset=book.offset) {
    if(importing)return;
    const ticket=++loadNumber;
    try{
      const text=await library.chapter(book.id,index);
      if(ticket!==loadNumber)return;
      if(typeof text!=='string')throw new Error('章节不存在');
      close();
      book.chapter=index;book.offset=offset;book.started=true;
      active=book;selected=book;
      home.hidden=true;reader.hidden=false;
      $('bookName').textContent=book.title;
      $('chapterName').textContent=$('running').textContent=book.contents[index].title;
      $('content').textContent=text;
      $('before').disabled=index===0;
      $('after').textContent=index===book.contents.length-1 ? '读完本书' : '下一章';
      applyPrefs();progress();persist();
      if(document.fonts)document.fonts.ready.then(()=>{if(ticket===loadNumber)restore();});
    }catch(error){failure(error);}
  }
  scroll.addEventListener('scroll',()=>{
    if(!active)return;
    if(previousRange!==range())return restore();
    if(!previousRange)return;
    const pos=scroll.scrollTop;
    if(Math.abs(active.offset*previousRange-pos)<.6)return;
    active.offset=Math.min(1,Math.max(0,pos/previousRange));
    progress();clearTimeout(saving);saving=setTimeout(persist,230);
  },{passive:true});
  window.addEventListener('resize',restore);
  if(window.ResizeObserver){
    const observer=new ResizeObserver(()=>{
      if(active && range()!==previousRange)restore();
    });
    observer.observe(scroll);
    observer.observe(scroll.firstElementChild);
  }
  document.addEventListener('visibilitychange',()=>{if(document.hidden)persist();});
  window.addEventListener('pagehide',persist);
  function leave(){
    if(!active)return;
    ++loadNumber;
    persist();close();active=null;
    reader.hidden=true;home.hidden=false;
    $('content').textContent='';
    applyPrefs();
    refresh(selected.id,filter && filter!==status(selected) ? 0 : filter);
  }
  $('leave').onclick=leave;
  $('before').onclick=()=>openBook(active,active.chapter-1,0);
  $('after').onclick=()=>{
    if(active.chapter===active.contents.length-1){active.offset=1;progress();leave();}
    else openBook(active,active.chapter+1,0);
  };
  $('tocButton').onclick=()=>contents(active);
  function settings(){
    sheet('阅读设置');
    function row(name,choices,key){
      const box=document.createElement('div');box.className='pref';
      const label=document.createElement('span');label.textContent=name;
      box.appendChild(label);panel.appendChild(box);
      for(const [text,value] of choices){
        action(text,()=>{
          prefs[key]=value;
          applyPrefs();
          library.save('prefs',prefs).catch(failure);
          settings();
        },value===prefs[key]?'active':'',box);
      }
    }
    row('字号 '+prefs.size,[['小',Math.max(14,prefs.size-2)],['大',Math.min(36,prefs.size+2)]],'size');
    row('行距',[['紧',1.55],['中',1.9],['宽',2.2]],'leading');
    row('纸色',[['素白','paper'],['暖黄','warm'],['夜间','night']],'theme');
  }
  $('styleButton').onclick=settings;
  window.YuanYueBack=()=>{
    if(!overlay.hidden)close();
    else if(active)leave();
    else if(filter)refresh(undefined,0);
    else return false;
    return true;
  };
  document.addEventListener('keydown',e=>{
    if(e.key==='Escape' && window.YuanYueBack())e.preventDefault();
  });
  async function start(){
    try {
      await library.open();
      const [all,last,settings]=await Promise.all([library.all(),library.state('last'),library.state('prefs')]);
      books=all.sort((a,b)=>b.created-a.created);
      if(settings)prefs={...prefs,...settings};
      ready=true;
      refresh(last);
    }catch(error){
      $('empty').hidden=false;
      $('emptyTitle').textContent='本地书库暂时不可用';
      $('hint').textContent='请检查设备存储空间后重新打开';
      $('first').textContent='重试';
      $('first').onclick=()=>location.reload();
    }
  }
  start();
})();
