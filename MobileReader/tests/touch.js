// Use a temporary phone context and a real touchscreen event stream in Chromium.
async page => {
  const context=await page.context().browser().newContext({
    viewport:{width:393,height:805},deviceScaleFactor:3,isMobile:true,hasTouch:true,locale:'zh-CN'
  });
  try {
    const p=await context.newPage();
    await p.goto(page.url());
    await p.waitForSelector('#first');
    const files=['海底两万里.epub','城南旧事.epub','边城.epub','红楼梦.txt','献给阿尔吉侬的花束.epub','瓦尔登湖.epub','月亮与六便士.txt'];
    await p.locator('#files').setInputFiles(files.map(name=>'output/playwright/books/'+name));
    await p.waitForSelector('#read');
    await p.waitForSelector('#message',{state:'hidden'});
    await p.locator('#read').tap();
    await p.locator('#after').tap();
    await p.waitForFunction(()=>document.querySelector('#chapterName').textContent.includes('途中'));
    await p.locator('#scroll').evaluate(s=>s.scrollTop=(s.scrollHeight-s.clientHeight)*.5);
    await p.waitForFunction(()=>document.getElementById('readingPercent').textContent==='50%');
    await p.locator('#leave').tap();
    await p.waitForTimeout(550);
    await p.screenshot({path:'output/playwright/phone-3x.png'});
    const stage=await p.locator('#gallery').boundingBox();
    const y=stage.y+stage.height/2;
    const cdp=await context.newCDPSession(p);
    const touch=(type,x)=>cdp.send('Input.dispatchTouchEvent',{type,touchPoints:x?[{x,y}]:[]});
    await touch('touchStart',195);
    for(let i=1;i<=8;i++)await touch('touchMove',195+i*7);
    await touch('touchEnd');
    await p.waitForTimeout(550);
    const result=await p.locator('#title').innerText();
    if(result!=='城南旧事')throw Error('touch swipe '+result);
    await p.screenshot({path:'output/playwright/phone-warm-3x.png'});
    await p.locator('#more').tap();
    await p.getByRole('button',{name:'标记为已读'}).tap();
    await p.waitForFunction(()=>document.getElementById('percent').textContent==='100%');
    await p.emulateMedia({reducedMotion:'reduce'});
    await p.locator('#next').tap();
    await p.waitForFunction(()=>document.getElementById('percent').textContent==='50%');
    return await p.evaluate(()=>[innerWidth, innerHeight,devicePixelRatio,navigator.maxTouchPoints,document.getElementById('title').textContent,document.getElementById('percent').textContent]);
  } finally {await context.close();}
}
