// playwright-cli run-code --filename=MobileReader/tests/phone.js
// Use a fresh, isolated local HTTP test session with fixtures from generate_books.py.
async page => {
  const errors=[];
  page.on('pageerror',e=>errors.push(e.message));
  const check=(v,message)=>{if(!v)throw new Error(message)};
  const title=()=>page.locator('#title').textContent();
  const expectText=async(selector,text)=>{
    await page.waitForFunction(([selector,text])=>document.querySelector(selector).textContent===text,[selector,text],{timeout:4000});
  };
  const click=s=>page.locator(s).click({timeout:3500});
  const shot=async name=>{
    await page.evaluate(()=>document.fonts.ready);
    await page.waitForTimeout(400);
    await page.screenshot({path:'output/playwright/'+name+'.png'});
  };
  const back=async()=>check(await page.evaluate(()=>window.YuanYueBack()),'native back');
  const percent=()=>page.locator('#percent').textContent();
  const names=['海底两万里.epub','城南旧事.epub','边城.epub','瓦尔登湖.epub','献给阿尔吉侬的花束.epub','红楼梦.txt','月亮与六便士.txt'];
  const paths=names.map(name=>'output/playwright/books/'+name);
  await page.setViewportSize({width:393,height:805});
  await page.waitForSelector('#empty',{timeout:5000});
  await shot('start');
  await page.locator('#files').setInputFiles(paths);
  await expectText('#title','海底两万里');
  await page.waitForFunction(()=>document.querySelectorAll('.face img').length===7 && Array.from(document.querySelectorAll('#gallery img')).every(i=>i.naturalWidth>0));
  await page.waitForSelector('#message',{state:'hidden'});
  check(await percent()==='0%','unread');
  await shot('unread');
  await click('#read');await click('#after');
  await expectText('#chapterName','第二章 途中');
  const move=async fraction=>{
    await page.locator('#scroll').evaluate((s,f)=>s.scrollTop=(s.scrollHeight-s.clientHeight)*f,fraction);
    await page.waitForTimeout(300);
  };
  await move(.5);await click('#styleButton');
  await page.getByRole('button',{name:'大',exact:true}).click();
  await page.getByRole('button',{name:'夜间',exact:true}).click();
  await back();
  await expectText('#readingPercent','50%');
  await move(.6);await expectText('#readingPercent','60%');
  await move(.5);await back();
  check(await percent()==='50%','half');
  await page.reload();
  await expectText('#percent','50%');
  await shot('half');
  check(await page.evaluate(()=>Number(document.getElementById('white').getAttribute('offset'))>.49),'white area');
  const sizes=[[320,568],[360,733],[393,805],[430,885],[740,350]];
  const results=[];
  for(const [width,height] of sizes){
    await page.setViewportSize({width,height});
    await shot('layout'+width);
    const dims=await page.evaluate(()=>{
      const h=document.querySelector('#home'),n=document.querySelector('nav');
      return [h.scrollWidth,h.scrollHeight,Math.round(n.getBoundingClientRect().bottom)];
    });
    check(dims[0]===width && dims[1]<=height+1 && dims[2]<=height,'layout '+width+'x'+height+' '+dims);
    results.push([width,height,...dims]);
  }
  await page.setViewportSize({width:393,height:805});
  await click('#read');await expectText('#chapterName','第二章 途中');
  check(await page.evaluate(()=>document.body.dataset.theme==='night' && Math.abs(document.querySelector('#scroll').scrollTop/(document.querySelector('#scroll').scrollHeight-document.querySelector('#scroll').clientHeight)-.5)<.005),'resume');
  await shot('reading');
  await click('#tocButton');
  await page.getByRole('button',{name:'第三章 灯火'}).click();
  await expectText('#chapterName','第三章 灯火');
  await click('#after');await expectText('#percent','100%');
  await shot('finished');
  await page.getByRole('button',{name:'已读',exact:true}).click();
  check(await page.locator('.volume').count()===1,'filter finished');
  await click('#more');await page.getByRole('button',{name:'标记为未读'}).click();
  await expectText('#percent','0%');
  await click('#prev');await expectText('#title','城南旧事');await shot('warm');
  await click('#next');await expectText('#title','海底两万里');
  await page.waitForTimeout(400);
  const box=await page.locator('#gallery').boundingBox();
  await page.mouse.move(box.width/2,box.y+box.height/2);
  await page.mouse.down();await page.mouse.move(box.width/2-54,box.y+box.height/2,{steps:8});await page.mouse.up();
  await expectText('#title','月亮与六便士');
  await shot('designed');
  await click('#find');await page.getByPlaceholder('书名或作者').fill('林海音');
  await page.locator('#panel button').first().click();
  await expectText('#title','城南旧事');
  await page.locator('#files').setInputFiles(paths[1]);
  await page.waitForFunction(()=>document.querySelector('#message').textContent.includes('书已在'));
  check(await page.evaluate(async()=>(await YuanLibrary.all()).length===7),'dedupe');
  await click('#more');await page.getByRole('button',{name:'从书架移除'}).click();
  await page.getByRole('button',{name:'取消'}).click();
  check(await title()==='城南旧事','cancel');
  await click('#more');await page.getByRole('button',{name:'从书架移除'}).click();
  await page.getByRole('button',{name:'确认移除'}).click();
  await page.waitForFunction(async()=>(await YuanLibrary.all()).length===6);
  await page.reload();await page.waitForSelector('#stage');
  check(await page.evaluate(async()=>!(await YuanLibrary.all()).some(b=>b.title==='城南旧事')),'delete');
  check(errors.length===0,JSON.stringify(errors));
  return {results,errors,passed:'import artwork reader settings persistence progress navigation gestures search duplicates delete'};
}
