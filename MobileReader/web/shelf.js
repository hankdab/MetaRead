// Orthographic projection of the binding and front, matching SpineLayout on iOS.
window.YuanShelf = (gallery, select, read) => {
  'use strict';
  const reduce=matchMedia('(prefers-reduced-motion: reduce)');
  let books=[], position=0, target=0, frame=0, gesture=null, suppress=false;
  const slots=new Map();
  const wrap=n=>(n%books.length+books.length)%books.length;
  const clamp=(x,limit)=>Math.max(-limit,Math.min(limit,x));
  const bounded=x=>books.length<3 ? Math.min(books.length-1,Math.max(0,x)) : x;
  function volume(book) {
    const el=document.createElement('button');
    el.className='volume';
    el.innerHTML='<span class="spine"><img alt=""><span class="print"><b></b><span></span><small></small></span></span><span class="face"><img alt=""></span>';
    const edge=el.firstChild, face=el.lastChild, label=edge.lastChild;
    const len=Array.from(book.title).length;
    label.children[1].textContent=book.title;
    label.children[1].style.fontSize='calc(var(--book) * '+Math.max(.038,Math.min(.083,.53/Math.max(len,1)))+')';
    label.lastChild.textContent=len<8 && Array.from(book.author).length<9 ? book.author : '';
    YuanJacket.load(book).then(art=>{
      face.firstChild.src=art.front;
      edge.firstChild.src=art.back;
      label.style.color=art.ink;
      label.firstChild.style.backgroundColor=art.accent;
    }).catch(()=>{label.style.color='#332f27';});
    el.onclick=()=>{
      if(suppress || gesture) return;
      const steps=Number(el.dataset.at)-target;
      if(!steps) read(book);
      else move(steps);
    };
    gallery.appendChild(el);
    return {el,edge,face};
  }
  function height(){return gallery.clientHeight/1.22;}
  function render() {
    if(!books.length) return;
    const h=height(), width=gallery.clientWidth;
    const count=Math.min(books.length,19);
    const base=Math.floor(position), fraction=position-base;
    const first=count<3 ? 0 : (count%2 ? Math.round(position) : base)-Math.floor((count-1)/2);
    const row=[], visible=new Set();
    let cursor=0,anchor=0;
    for(let i=first;i<first+count;i++){
      const t=Math.max(0,1-Math.abs(i-position)), turn=t*t*(3-2*t);
      const front=Math.sin(turn*Math.PI/2), spine=Math.cos(turn*Math.PI/2);
      const gap=1.5+turn*h*.041, w=h*(.155*spine+2/3*front);
      const center=cursor+gap+w/2;
      if(i===base)anchor+=center*(1-fraction);
      if(i===base+1)anchor+=center*fraction;
      row.push({i,turn,front,spine,w,center});
      cursor=center+w/2+gap;
    }
    for(const {i,turn,front,spine,w,center} of row){
      if(Math.abs(center-anchor)>(width+w)/2+.16*h)continue;
      const book=books[wrap(i)];
      visible.add(book.id);
      if(!slots.has(book.id)) slots.set(book.id,volume(book));
      const {el,edge,face}=slots.get(book.id);
      const active=i===target;
      if(el.dataset.at!==String(i))el.dataset.at=i;
      const label=(active?'阅读':'选择')+'《'+book.title+'》';
      if(el.getAttribute('aria-label')!==label) el.setAttribute('aria-label',label);
      el.style.width=w+'px';
      el.style.transform='translateX('+(center-anchor-w/2)+'px) rotate('+(-4*turn)+'deg)';
      el.style.zIndex=String(1+Math.round(100*turn));
      edge.style.transform='scaleX('+spine+')';
      face.style.transform='translateX('+(h*.155*spine)+'px) scaleX('+front+')';
      edge.style.visibility=spine<.002?'hidden':'visible';
      face.style.visibility=front<.002?'hidden':'visible';
    }
    for(const [id,slot] of slots) if(!visible.has(id)){slot.el.remove();slots.delete(id);}
  }
  function settle() {
    cancelAnimationFrame(frame);
    const from=position, start=performance.now(), time=reduce.matches ? 0 : 300;
    function tick(now){
      const t=time ? Math.min(1,Math.max(0,(now-start)/time)) : 1;
      position=from+(target-from)*(1-(1-t)**3);
      if(t===1) position=target;
      render();
      if(t<1) frame=requestAnimationFrame(tick);
    }
    tick(start);
  }
  function move(delta) {
    if(!books.length)return;
    if(books.length===2 && (target+delta<0 || target+delta>1)) delta= -delta;
    target=bounded(target+delta);
    select(books[wrap(target)]);
    settle();
  }
  gallery.addEventListener('pointerdown',e=>{
    if(!e.isPrimary || e.button!==0 || books.length<2)return;
    suppress=false;
    gesture={x:e.clientX,y:e.clientY,time:performance.now(),start:target,moved:false};
  });
  gallery.addEventListener('pointermove',e=>{
    if(!e.isPrimary || !gesture)return;
    const dx=e.clientX-gesture.x;
    if(!gesture.moved){
      if(Math.abs(dx)<7 || Math.abs(dx)<Math.abs(e.clientY-gesture.y))return;
      gesture.moved=true;
      gallery.setPointerCapture(e.pointerId);
      cancelAnimationFrame(frame);
    }
    if(!reduce.matches) {
      const travel=clamp(-dx/Math.max(54,height()*.30),Math.min(4,books.length-1));
      position=bounded(gesture.start+travel);
      render();
    }
  });
  function end(e) {
    if(!e.isPrimary || !gesture)return;
    const g=gesture;
    gesture=null;
    if(!g.moved)return;
    suppress=true;
    setTimeout(()=>suppress=false,200);
    const travel=(g.x-e.clientX)/Math.max(54,height()*.30);
    const step=clamp(Math.round(travel+clamp(85*travel/Math.max(50,performance.now()-g.time),.55)),Math.min(4,books.length-1));
    move(e.type==='pointercancel' ? 0 : bounded(g.start+step)-target);
  }
  window.addEventListener('pointerup',end);
  window.addEventListener('pointercancel',end);
  window.addEventListener('resize',render);
  if(window.ResizeObserver) new ResizeObserver(render).observe(gallery);
  return {move, set(items,index){
    cancelAnimationFrame(frame);
    books=items;
    target=position=index;
    gesture=null;
    if(!books.length){gallery.textContent='';slots.clear();}
    else render();
  }};
};
