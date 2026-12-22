const {chromium}=require('playwright-core')
const assert=require('node:assert/strict')
const fs=require('node:fs')
const air='https://air.tailtest.ts.net:8443',mini='https://mini.tailtest.ts.net:8444',offline='https://off.tailtest.ts.net:8443'
;(async()=>{
 const browser=await chromium.launch({channel:'chrome',headless:true})
 try{
 const ctx=await browser.newContext({viewport:{width:390,height:844},isMobile:true,hasTouch:true})
 const errors=[],sends=[]
 let paired=0
 await ctx.addCookies([{name:'__Host-pocket',value:'air',url:air+'/',secure:true,httpOnly:true,sameSite:'Strict'}])
 await ctx.route('**/*',async r=>{
   const req=r.request(),{origin,pathname}=new URL(req.url())
   if(origin===offline)return r.abort()
   if(![air,mini].includes(origin)){errors.push(origin);return r.abort()}
   const local=origin===air,other=local?mini:air,name=local?'MacBook Air':'Mac mini'
   if(req.method()==='GET'){
     const file=pathname==='/panel'||pathname==='/'?'/index.html':pathname
     const csp="default-src 'self'; style-src 'self' 'unsafe-inline'; img-src 'self' data: blob:; "+(pathname==='/panel'?"frame-src 'none'; frame-ancestors "+other:"frame-ancestors 'none'; frame-src "+other+' '+offline)
     return r.fulfill({body:fs.readFileSync('Web'+file),contentType:file.endsWith('html')?'text/html':file.endsWith('js')?'text/javascript':'text/css',headers:{'Content-Security-Policy':csp}})
   }
   const auth=(await req.allHeaders()).cookie
   if(pathname==='/pair'){
     assert.equal(origin,mini);assert.equal(req.postDataJSON().code,'ABCDEF123456');paired++
     return r.fulfill({json:{ok:true},headers:{'set-cookie':'__Host-pocket=mini; HttpOnly; Secure; Path=/; SameSite=Strict'}})
   }
   if(auth!=='__Host-pocket='+(local?'air':'mini'))return r.fulfill({status:401,json:{error:'请先配对'}})
   const peers=[{name:local?'Studio Mac':'Work Mac',panel:true,url:other+'/',online:true},{name:'MacBook Pro',panel:true,url:offline+'/',online:false}]
   if(pathname==='/list')return r.fulfill({json:{name,peers,trusted:true,projects:['/app'],chats:[{id:'same-id',title:name+' 对话',archived:false,folder:'/app'}]}})
   if(pathname==='/read')return r.fulfill({json:{messages:[{key:'1',role:'agent',text:name+' 消息'}]}})
   if(pathname==='/send'){sends.push([origin,req.postDataJSON().text]);return r.fulfill({json:{phase:'failed',error:'测试恢复'}})}
   return r.fulfill({json:{}})
 })
 const p=await ctx.newPage();p.setDefaultTimeout(4500)
 p.on('pageerror',e=>errors.push(e.message))
 await p.goto(air+'/')
 await p.click('.row'); await p.fill('#draft','Air 的草稿')
 await p.click('#switcher')
 await p.screenshot({path:'.build/devices.png'})
 await p.click('.device:has-text("Studio Mac")')
 const child=p.frameLocator('#workspace iframe:visible')
 await child.locator('#pin').fill('ABCDEF123456')
 await child.locator('#pair button').click()
 await child.locator('.row').click()
 assert.equal(await child.locator('#draft').inputValue(),'')
 await child.locator('#draft').fill('mini 的草稿')
 await child.locator('#send').click()
 await child.locator('#error').waitFor()
 assert.deepEqual(sends,[[mini,'mini 的草稿']])
 await p.screenshot({path:'.build/remote.png'})
 await child.locator('#switcher').click()
 await child.locator('.device:has-text("Work Mac")').click()
 await p.locator('#workspace').waitFor({state:'hidden'})
 assert.equal(await p.inputValue('#draft'),'Air 的草稿')
 await p.click('#switcher');await p.click('.device:has-text("Studio Mac")')
 assert.equal(await child.locator('#draft').inputValue(),'mini 的草稿')
 await p.click('#returnHost')
 await p.click('#homeBtn');await p.click('#devices');await p.click('.device:has-text("MacBook Pro")')
 await p.locator('#panelRetry').waitFor({timeout:11500})
 await p.click('#returnHost')
 await p.waitForSelector('.row')
 assert.equal(p.url(),air+'/')
 await p.reload();await p.click('#devices');await p.click('.device:has-text("Studio Mac")')
 await child.locator('.row').waitFor()
 assert.equal(paired,1);assert.equal(p.url(),air+'/');assert.deepEqual(errors,[])
 console.log('PASS same-page Mac switching, separate pairing, isolated drafts, correct send target, offline return, cookie reuse')
 }finally{await browser.close()}
})().catch(e=>{console.error(e);process.exitCode=1})
