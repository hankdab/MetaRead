// A single print wraps over the fold. Never reflect lettering or faces onto the spine.
window.YuanJacket = (() => {
  'use strict';
  const cache = new Map();
  const clamp = x => Math.max(0, Math.min(1, x));
  const mix = (a,b,t) => a.map((v,i) => v+(b[i]-v)*t);
  const distance = (a,b) => Math.max(...a.map((v,i) => Math.abs(v-b[i])));
  const saturation = c => Math.max(...c)-Math.min(...c);
  const css = c => 'rgb('+c.map(Math.round).join(',')+')';
  function luminance(c) {
    const [r,g,b] = c.map(x => x <= 10.31475 ? x/3294.6 : ((x/255+.055)/1.055)**2.4);
    return .2126*r + .7152*g + .0722*b;
  }
  function contrast(a,b) {
    const x=luminance(a)+.05, y=luminance(b)+.05;
    return Math.max(x/y,y/x);
  }
  function canvas(w,h) {
    const el=document.createElement('canvas');
    el.width=w; el.height=h;
    return el.getContext('2d');
  }
  function print(image) {
    const ctx=canvas(160,240);
    ctx.imageSmoothingQuality='high';
    const zoom=Math.max(160/image.width,240/image.height);
    const w=image.width*zoom, h=image.height*zoom;
    ctx.fillStyle='#f7f4ed';
    ctx.fillRect(0,0,160,240);
    ctx.drawImage(image,(160-w)/2,(240-h)/2,w,h);
    const px=ctx.getImageData(0,0,160,240).data;
    function pixel(x,y){
      const i=(y*160+x)*4;
      return [px[i],px[i+1],px[i+2]];
    }
    function average(colors) {
      const sum=[0,0,0];
      for(const c of colors) for(let i=0;i<3;i++) sum[i]+=c[i];
      return sum.map(n=>n/colors.length);
    }
    const edges=[], margins=[], fields=[];
    let complexity=0;
    for(let y=0;y<240;y++){
      const margin=[];
      for(let x=0;x<20;x++){
        const c=pixel(x,y);
        if(x<14) margin.push(c);
        if(distance(c,pixel(x+1,y))>36 || (y>0 && distance(c,pixel(x,y-1))>36)) complexity++;
      }
      edges.push(average(margin.slice(0,2)));
      margins.push(average(margin));
      const field=[], mid=pixel(80,y);
      for(let x=28;x<=140;x+=4) if(distance(pixel(x,y),mid)<31) field.push(pixel(x,y));
      fields.push(field.length>=18 ? average(field) : edges[y]);
    }
    const cloth=average(edges.slice(12,132)), dark=luminance(cloth)<.18;
    const ink=dark ? [255,246,225] : cloth.map(v=>v*.13);
    const target=dark ? [0,0,0] : [255,255,255];
    let accent=ink,best=0;
    for(let y=2;y<240;y+=4) for(let x=2;x<160;x+=4){
      const c=pixel(x,y), score=saturation(c)*distance(c,cloth);
      if(score>best && contrast(c,cloth)>=3){accent=c;best=score;}
    }
    // Canvas implementations vary in their downsampling of narrow rooflines
    // and vertical trim. Keep these broad colour fields visible below the title.
    const detailed=complexity<1000;
    const strip=canvas(48,300), data=strip.createImageData(48,300);
    for(let y=0;y<300;y++){
      const t=y/299, base=t*239, n=Math.floor(base), lower=clamp((t-.61)/.065);
      const smooth=average(edges.slice(Math.max(n-6,0),n+7));
      const field=average(fields.slice(Math.max(n-3,0),n+4));
      const tint=clamp((saturation(field)-saturation(smooth)-18)/42);
      let title=detailed ? mix(cloth,smooth,.8) : cloth;
      for(let step=0;step<18 && contrast(title,ink)<5.6;step++) title=mix(title,target,.08);
      for(let x=0;x<48;x++){
        const u=x/47, inset=1-u;
        let c=title;
        if(detailed && (lower>0 || u>.83)){
          const d=inset*(4*Math.sin(base*.102+5*inset)+1.9*Math.sin(9*inset)+.5*Math.sin(38*inset+base*.13));
          const row=Math.round(clamp((base+d)/239)*239);
          const band=mix(edges[row],margins[row],Math.min(.88,2.1*inset));
          const wrap=mix(band,field,Math.min(.84,2.4*inset)*lower*tint);
          c=mix(title,wrap,Math.max(lower,(u-.83)/.17));
        }
        data.data.set([...c,255],(y*48+x)*4);
      }
    }
    strip.putImageData(data,0,0);
    return {ink:css(ink),accent:css(accent),back:strip.canvas.toDataURL()};
  }

  // One continuous landscape runs from the binding across a title-only book.
  function designed(book) {
    let seed=0;
    for(const c of book.title) seed=(Math.imul(seed,31)+c.codePointAt(0))>>>0;
    const palettes=[
      ['#134343','#f1e4c6','#e9ae5c','#37635c','#92ac99'],
      ['#eae0c8','#352926','#b74027','#93412e','#c49865'],
      ['#132944','#eee3c9','#e4ae60','#243e56','#466d79'],
      ['#d7ddcc','#183e38','#be492d','#406e66','#91afa0'],
      ['#85372c','#f4e7cb','#ecb467','#b35838','#dc9663']
    ];
    const [paper,ink,accent,deep,light]=palettes[seed%palettes.length];
    const ctx=canvas(740,900);
    ctx.fillStyle=paper; ctx.fillRect(0,0,740,900);
    const disk=(x,y,r,color)=>{
      ctx.fillStyle=color;ctx.beginPath();ctx.arc(x,y,r,0,Math.PI*2);ctx.fill();
    };
    disk(457+seed%130,560,75,accent);
    for(let k=0;k<4;k++){
      ctx.fillStyle=[light,deep,paper,deep][k];
      ctx.beginPath();ctx.moveTo(0,900);
      for(let x=0;x<=740;x+=2){
        const y=632+k*63+Math.sin(x/97+seed%7+k)*36+Math.sin(x/49+2*k)*10;
        ctx.lineTo(x,y);
      }
      ctx.lineTo(740,900);ctx.fill();
    }
    ctx.fillStyle=ink;ctx.globalAlpha=.5;
    for(let i=0;i<26;i++)ctx.fillRect((i*109+seed)%700,800+(i*13)%90,15+i%5*6,1.3);
    ctx.globalAlpha=1;
    const chars=Array.from(book.title);
    const size=chars.length<=6 ? 74 : chars.length<=14 ? 61 : 48;
    const rows=[''];
    ctx.font=size+'px Song,serif';ctx.fillStyle=ink;ctx.textAlign='center';
    for(const c of chars){
      if(ctx.measureText(rows[rows.length-1]+c).width>488) rows.push('');
      if(rows.length>4){rows[3]=Array.from(rows[3]).slice(0,-1).join('')+'…';break;}
      rows[rows.length-1]+=c;
    }
    rows.slice(0,4).forEach((line,i)=>ctx.fillText(line,450,187+size*1.38*i,488));
    if(book.author){
      ctx.font='31px Song,serif';
      ctx.fillText(book.author,450,190+size*1.38*Math.min(rows.length,4),475);
    }
    let rnd=seed;
    const pixels=ctx.getImageData(0,0,740,900);
    for(let i=0;i<pixels.data.length;i+=4){
      rnd=(Math.imul(rnd,1664525)+1013904223)>>>0;
      const diff=(rnd>>>28)-7;
      for(let c=0;c<3;c++)pixels.data[i+c]+=diff;
    }
    ctx.putImageData(pixels,0,0);
    const left=canvas(140,900),right=canvas(600,900);
    left.drawImage(ctx.canvas,0,0);right.drawImage(ctx.canvas,-140,0);
    return {ink,accent,back:left.canvas.toDataURL('image/jpeg',.88),front:right.canvas.toDataURL('image/jpeg',.91)};
  }
  async function create(book) {
    if(book.hasCover){
      const src=await YuanLibrary.artwork(book.id);
      if(src){
        try{
          const art=new Image();
          await new Promise((resolve,reject)=>{art.onload=resolve;art.onerror=reject;art.src=src;});
          const result=print(art);
          const scale=Math.min(1,1200/Math.max(art.width,art.height));
          if(scale===1) return {...result,front:src};
          const small=canvas(Math.round(art.width*scale),Math.round(art.height*scale));
          small.drawImage(art,0,0,small.canvas.width,small.canvas.height);
          return {...result,front:small.canvas.toDataURL('image/jpeg',.92)};
        }catch(_){ /* damaged cover: keep the book readable */ }
      }
    }
    if(document.fonts) await document.fonts.load('20px Song').catch(()=>{});
    return designed(book);
  }
  function load(book) {
    if(!cache.has(book.id)){
      if(cache.size>=16) cache.delete(cache.keys().next().value);
      cache.set(book.id,create(book));
    }
    return cache.get(book.id);
  }
  // Small seamless grain, reused by all covers instead of allocating a texture per book.
  const grain=canvas(96,96), dots=grain.createImageData(96,96);
  let seed=73;
  for(let i=0;i<dots.data.length;i+=4){
    seed=(Math.imul(seed,1664525)+1013904223)>>>0;
    const gray=seed>>>24;
    dots.data.set([gray,gray,gray,14],i);
  }
  grain.putImageData(dots,0,0);
  document.documentElement.style.setProperty('--grain','url("'+grain.canvas.toDataURL()+'")');
  return {load, forget:id=>cache.delete(id)};
})();
