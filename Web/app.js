'use strict';
const $=id=>document.getElementById(id)
const el=(tag,cls='',text='')=>{
  const node=document.createElement(tag)
  node.className=cls; node.textContent=text
  return node
}
const svg=id=>{
  const icon=document.createElementNS('http://www.w3.org/2000/svg','svg')
  const use=document.createElementNS(icon.namespaceURI,'use')
  use.setAttribute('href','#'+id); icon.append(use)
  return icon
}
let state, current='', filter='active', version=0, polling=false, pending=null, delivered=null, last='', lastList='', timer
const drafts=new Map()
function error(message) {
  $('error').textContent=message; $('error').hidden=false
  clearTimeout(timer); timer=setTimeout(()=>$('error').hidden=true,9000)
}
$('error').onclick=()=>{$('error').hidden=true}
function view(id){for(const page of ['connecting','login','home','thread']) $(page).hidden=id!==page}
function clearSession(){
  version++; current=''; state=null; track(null);delivered=null;paintPending(); drafts.clear(); lastList=''; last=''
  thumbs.clear();closePhoto();setPhotos([]);photoObserver.disconnect()
  $('messages').replaceChildren(); $('list').replaceChildren(); $('links').replaceChildren()
  $('draft').value=''; $('query').value=''; $('sheet').close(); view('login')
}
async function api(path,data={}) {
  const controller=new AbortController()
  const timeout=setTimeout(()=>controller.abort(),path==='send'?44000:15000)
  try{
  const res=await fetch('/'+path,{method:'POST',signal:controller.signal,headers:{'Content-Type':'application/json','X-Pocket':'1'},body:JSON.stringify(data)})
  if(res.status===401&&state)clearSession()
  const result=await res.json()
  if(!res.ok)throw Object.assign(new Error(result.error||'连接失败'),{path,status:res.status,rejected:res.status>=400&&res.status<500})
  return result
  }finally{clearTimeout(timeout)}
}
let connecting=false,retryTimer,failures=0
const embedded=location.pathname==='/panel'&&window.parent!==window
const hostOrigin=embedded?location.hash.slice(1):''
let pairingCode=embedded?'':location.hash.slice(1)
history.replaceState(null,'',embedded?'/panel':'/')
async function start(){
  if(connecting||state)return
  clearTimeout(retryTimer)
  connecting=true
  $('error').hidden=true
  view('connecting')
  $('retry').hidden=true
  $('connectionTitle').textContent='正在连接 Mac…'
  $('connectionHint').textContent='正在检查已有配对。'
  try {
    // A previously used QR link is still a valid way to return to this Mac.
    let data
    try {
      data=await api('list',{connect:true})
    } catch(e) {
      if(e.status!==401||!pairingCode)throw e
      const code=pairingCode
      pairingCode=''
      await api('pair',{code})
      data=await api('list',{connect:true})
    }
    pairingCode=''
    $('pin').value=''
    failures=0
    state=data
    lastRefresh=Date.now()
    view('home');drawList();resumePending()
  } catch(e) {
    if(e.status===401||(e.status===403&&e.path==='pair')){
      failures=0
      clearSession()
      if(e.status===403)error(e.message)
      return
    }
    // Transport errors are not evidence that the device has been unpaired.
    $('connectionTitle').textContent='正在重新连接…'
    $('connectionHint').textContent=(e.status?e.message:'请检查 Tailscale 和 Mac 上的 Pocket 是否在线。')+' 连接恢复后会自动重试。'
    $('retry').hidden=false
    retryTimer=setTimeout(start,Math.min(15000,2000*2**failures++))
  } finally {connecting=false}
}
$('retry').onclick=start
$('pair').onsubmit=e=>{
  e.preventDefault()
  pairingCode=$('pin').value.replace(/\s/g,'')
  start()
}
function reconnect(){
  if(document.hidden)return
  if(state)refresh()
  else if(!$('connecting').hidden)start()
}
const basename=s=>s.split('/').filter(Boolean).pop()||'本机'
function stamp(ms,full=false){
  if(!ms)return ''
  const d=new Date(ms),today=d.toDateString()===new Date().toDateString()
  const time=d.toLocaleTimeString('zh-CN',{hour:'2-digit',minute:'2-digit',hour12:false})
  const date=d.toLocaleDateString('zh-CN',{month:'numeric',day:'numeric',...(d.getFullYear()!==new Date().getFullYear()?{year:'numeric'}:{})})
  return today?time:date+(full?' '+time:'')
}
function drawList(){
  $('machine').textContent=state.name
  const q=$('query').value.trim().toLowerCase()
  const rows=state.chats.filter(c=>c.archived===(filter==='archived')&&(c.title+' '+c.folder).toLowerCase().includes(q))
  const key=JSON.stringify(rows)
  if(key===lastList)return
  lastList=key
  const frag=document.createDocumentFragment()
  for(const c of rows){
    const row=el('button','row'), info=el('div','grow')
    info.append(el('b','',c.title),el('small','',basename(c.folder)))
    row.append(svg('bubble'),info,el('time','',stamp(c.time)))
    row.onclick=()=>openChat(c.id);frag.append(row)
  }
  if(!rows.length)frag.append(el('p','',q?'没有匹配的对话':filter==='archived'?'没有归档对话':'还没有对话，点击右上角新建。'))
  $('list').replaceChildren(frag)
}
$('query').oninput=drawList
for(const b of $('tabs').children)b.onclick=()=>{
  filter=b.dataset.filter
  for(const tab of $('tabs').children)tab.classList.toggle('active',tab===b)
  drawList()
}
// A panel is a separate origin. Cookies, drafts, photos and requests stay
// inside its document. Only visibility, readiness and device choices cross.
const panels=new Map()
let activePanel=null,panelTimer,paused=false
function notifyHost(type,url){
  if(embedded&&/^https:\/\/[a-z0-9.-]+\.ts\.net:844[34]$/.test(hostOrigin))
    parent.postMessage({type,url},hostOrigin)
}
function visibility(panel,shown){
  if(!panel?.ready)return
  panel.frame.hidden=!shown
  panel.frame.contentWindow.postMessage({type:'visible',shown},panel.origin)
}
function returnHost(){
  clearTimeout(panelTimer)
  visibility(activePanel,false)
  activePanel=null
  $('workspace').hidden=true
  document.querySelector('main').inert=false
  paused=false
  reconnect()
}
$('returnHost').onclick=returnHost
function openPanel(peer){
  if(!peer.panel||embedded)return
  const origin=new URL(peer.url).origin
  clearTimeout(panelTimer)
  visibility(activePanel,false)
  $('sheet').close()
  document.querySelector('main').inert=true
  paused=true
  $('returnHost').querySelector('span').textContent='返回 '+state.name
  $('remoteName').textContent=peer.name
  $('workspace').hidden=false
  let panel=panels.get(origin)
  if(panel?.ready){
    activePanel=panel
    $('panelWait').hidden=true
    visibility(panel,true)
    return
  }
  panel?.frame.remove()
  const frame=el('iframe')
  frame.hidden=true
  frame.title=peer.name
  frame.src=origin+'/panel#'+location.origin
  panel={frame,origin,ready:false}
  panels.set(origin,panel)
  activePanel=panel
  $('panelWait').hidden=false
  $('panelRetry').hidden=true
  $('panelTitle').textContent='正在连接 '+peer.name
  $('panelHint').textContent='可以随时返回，原对话和草稿会保留。'
  $('workspace').append(frame)
  $('panelRetry').onclick=()=>openPanel(peer)
  panelTimer=setTimeout(()=>{
    if(activePanel!==panel||panel.ready)return
    $('panelTitle').textContent='暂时无法连接这台 Mac'
    $('panelHint').textContent='请确认电脑已唤醒、Pocket 正在运行，两台 Mac 都已开启页内切换。'
    const direct=el('a','','单独打开此 Mac ↗')
    direct.href=peer.url;direct.target='_blank';direct.rel='noopener noreferrer'
    $('panelHint').append(direct)
    $('panelRetry').hidden=false
  },9000)
}
window.addEventListener('message',e=>{
  if(embedded){
    if(e.source!==parent||e.origin!==hostOrigin||e.data?.type!=='visible')return
    paused=e.data.shown!==true
    if(!paused)reconnect()
    return
  }
  const panel=panels.get(e.origin)
  if(!panel||panel.frame.contentWindow!==e.source)return
  if(e.data?.type==='ready'){
    panel.ready=true
    if(panel===activePanel){clearTimeout(panelTimer);$('panelWait').hidden=true}
    visibility(panel,panel===activePanel)
  }else if(panel===activePanel&&e.data?.type==='switch'){
    if(e.data.url===location.origin+'/')return returnHost()
    const peer=state?.peers.find(p=>p.panel&&p.url===e.data.url)
    if(peer)openPanel(peer)
  }
})
function switcher(){
  const links=$('links'); links.replaceChildren()
  for(const p of [{name:state.name,online:true},...state.peers]){
    const inline=p.panel&&location.protocol==='https:'
    const link=el(!p.url?'div':inline?'button':'a','device')
    if(inline)link.onclick=()=>{
      $('sheet').close()
      if(embedded)notifyHost('switch',p.url)
      else openPanel(p)
    }
    else if(p.url){link.href=p.url;link.target='_blank';link.rel='noopener noreferrer'}
    const label=el('div','grow')
    label.append(el('span','',p.name))
    if(p.url)label.append(el('small','',p.online?'Tailscale 在线':'暂时离线'))
    link.append(svg('pc'),label,el('i',p.online?'online':''),el('em','',!p.url?'当前':inline?'切换':'单独打开 ↗'))
    links.append(link)
  }
  $('sheet').showModal()
}
$('devices').onclick=$('switcher').onclick=switcher
$('dismiss').onclick=()=>$('sheet').close()
$('logout').onclick=async()=>{try{await api('logout');clearSession()}catch(e){$('sheet').close();error(e.message)}}
$('create').onclick=()=>openChat('new')
$('folder').onchange=()=>{$('path').textContent=$('folder').value||'请先在 Mac 创建一个 Codex 项目'}
let status='', loading=false
let photos=[],preparing=false
const thumbs=new Map()
function setPhotos(next){
  photos=next
  const tray=$('tray')
  tray.replaceChildren()
  photos.forEach((src,i)=>{
    const cell=el('span','picked')
    const remove=el('button','','×')
    remove.type='button';remove.setAttribute('aria-label','移除图片 '+(i+1))
    remove.onclick=()=>setPhotos(photos.filter((_,j)=>i!==j))
    cell.append(photoButton(src),remove);tray.append(cell)
  })
  tray.hidden=!photos.length
  controls()
}
function photoButton(src){
  const btn=el('button','photo')
  btn.type='button'
  const img=el('img')
  img.alt='查看图片'
  btn.append(img)
  if(src)img.src=src
  btn.onclick=()=>{
    if(!img.hasAttribute('src'))return
    $('large').src=img.src
    $('viewer').showModal()
  }
  return btn
}
function closePhoto(){
  $('viewer').close();$('large').removeAttribute('src')
}
$('closePhoto').onclick=closePhoto
$('viewer').onclose=()=>$('large').removeAttribute('src')
async function resizePhoto(file){
  if(!file.type.startsWith('image/')||file.size>30*1024*1024)throw new Error('请选择 30 MB 以内的图片。')
  const url=URL.createObjectURL(file)
  try{
    const img=new Image()
    img.src=url
    await img.decode()
    const scale=Math.min(1,1920/Math.max(img.naturalWidth,img.naturalHeight))
    const canvas=document.createElement('canvas')
    canvas.width=Math.max(1,Math.round(img.naturalWidth*scale))
    canvas.height=Math.max(1,Math.round(img.naturalHeight*scale))
    const ctx=canvas.getContext('2d')
    ctx.fillStyle='white';ctx.fillRect(0,0,canvas.width,canvas.height)
    ctx.drawImage(img,0,0,canvas.width,canvas.height)
    for(const quality of [.92,.8,.65,.5]){
      const src=canvas.toDataURL('image/jpeg',quality)
      if(src.startsWith('data:image/jpeg;base64,')&&src.length<=2100000)return src
    }
    throw new Error('图片太大，请裁剪后再试。')
  }finally{URL.revokeObjectURL(url)}
}
async function pick(files){
  if(preparing||!files.length||$('attach').disabled)return
  if(files.length+photos.length>4){error('每条消息最多 4 张图片。');return}
  const v=version
  preparing=true;controls()
  try{
    for(const file of files){
      const src=await resizePhoto(file)
      if(v!==version)return
      setPhotos([...photos,src])
    }
  }catch(e){error(e.name==='EncodingError'?'无法打开图片，请换用 JPG 或 PNG。':e.message)}
  finally{preparing=false;controls()}
}
$('attach').onclick=()=>$('files').click()
$('files').onchange=e=>{const files=[...e.target.files];e.target.value='';pick(files)}
$('draft').onpaste=e=>{
  const files=[...e.clipboardData.files].filter(f=>f.type.startsWith('image/'))
  if(files.length){e.preventDefault();pick(files)}
}
const photoObserver=new IntersectionObserver(entries=>{
  for(const entry of entries){
    if(!entry.isIntersecting)continue
    const btn=entry.target
    photoObserver.unobserve(btn)
    btn.fetchPhoto()
  }
},{root:$('flow'),rootMargin:'180px'})
function historyPhoto(key,index){
  const id=current
  const cacheKey=[id,key,index].join('/')
  const btn=photoButton(thumbs.get(cacheKey))
  const img=btn.firstChild
  btn.fetchPhoto=async()=>{
    try{
      const {src}=await api('image',{id,key,index})
      if(current!==id||!state||!btn.isConnected)return
      if(thumbs.size>=24)thumbs.delete(thumbs.keys().next().value)
      thumbs.set(cacheKey,src);img.src=src
    }catch(e){
      img.alt=e.status===404?'图片已失效':'加载失败，点按重试'
    }
  }
  if(!thumbs.has(cacheKey)){img.alt='加载图片…';photoObserver.observe(btn)}
  btn.onclick=async()=>{
    if(!img.hasAttribute('src')){btn.fetchPhoto();return}
    $('large').src=img.src
    $('viewer').showModal()
    try{
      const {src}=await api('image',{id,key,index,large:true})
      if($('viewer').open&&$('large').src===img.src)$('large').src=src
    }catch{error('暂时无法查看大图。')}
  }
  return btn
}

function controls(){
  if(!current||!state)return
  const here=pending?.id===current
  $('resolve').hidden=!pending||Date.now()-pending.time<30000
  const chat=state.chats.find(c=>c.id===current)
  const note=preparing?'正在处理图片…':pending?(here?'正在跟踪这条消息，不会自动重发':'另一条消息正在确认，请稍候'):loading?'正在读取…':chat?.archived?'已归档，仅可阅读':
    state.hasRoutes===false?'请在 Mac 更新 ChatGPT 并打开 Codex 对话，当前仅可阅读':
    state.locked&&!state.lockedSend?'Mac 已锁定，请在这台 Mac 的 Pocket 开启锁屏发送':
    !state.locked&&!state.trusted?'请在 Mac 上允许 Pocket 使用辅助功能':
    status==='inProgress'?'Codex 正在工作，结束后可继续发送':current==='new'&&!$('folder').value?'请先在 Mac 打开一个项目':''
  $('notice').textContent=note||(state.locked&&state.lockedSend?'锁屏发送 · 使用本机 Codex 队列，需人工审批时请回到 Mac':'')
  $('send').disabled=!!note||(!photos.length&&!$('draft').value.trim())
  $('attach').disabled=here||preparing||photos.length>=4||!!chat?.archived
  $('folder').disabled=$('draft').disabled=here
  $('compose').hidden=!!chat?.archived
}
function resize(){
  const d=$('draft'); d.style.height='auto';d.style.height=d.scrollHeight+'px';controls()
}
$('draft').oninput=resize
function openChat(id){
  if(delivered?.id!==id)delivered=null
  current=id;version++;last='';status='';loading=id!=='new'
  photoObserver.disconnect();view('thread');$('messages').replaceChildren();$('status').textContent='';$('earlier').hidden=true
  const chat=state.chats.find(c=>c.id===id)
  $('heading').textContent=chat?.title||(id==='new'?'新建对话':'正在同步对话…')
  $('meta').textContent=state.name+(chat?' · '+basename(chat.folder):'')
  $('project').hidden=id!=='new'
  if(id==='new'){
    $('folder').replaceChildren(...state.projects.map(p=>new Option(p,p)))
    if(state.projects.includes(drafts.get(id)?.folder))$('folder').value=drafts.get(id).folder
    $('folder').onchange()
  }
  setPhotos(drafts.get(id)?.photos||[])
  $('draft').value=drafts.get(id)?.text||''
  $('flow').scrollTop=0;resize()
  paintPending()
  if(pending?.id===id){$('flow').scrollTop=$('flow').scrollHeight;loading=false;controls()}
  else if(id!=='new')loadPage().catch(e=>error(e.message))
}
$('homeBtn').onclick=()=>{
  drafts.set(current,{text:$('draft').value,photos,folder:$('folder').value})
  current='';version++;view('home');refresh()
}
function message(m){
  const item=el('article',m.role+(m.note?' note':''))
  item.dataset.key=m.key
  const label=el('small','',(m.role==='user'?'你':m.note?'Codex · 进度':'Codex')+'   '+stamp(m.time,true))
  if(m.role==='agent')label.prepend(svg('mark'))
  if(m.role==='user'&&m.key===delivered?.key&&current===delivered?.id)label.textContent+=' · 已发送'
  item.append(label)
  if(m.images||m.photos?.length){
    const strip=el('section','gallery')
    if(m.photos)strip.append(...m.photos.map(photoButton))
    else for(let i=0;i<m.images;i++)strip.append(historyPhoto(m.key,i))
    item.append(strip)
  }
  if(m.text)item.append(el('div','',m.text))
  return item
}
async function loadPage(older=false){
  const v=version,box=$('messages'),flow=$('flow')
  const before=older?box.firstElementChild?.dataset.key:undefined
  const page=await api('read',{id:current,before})
  if(v!==version)return
  const height=flow.scrollHeight,nearEnd=height-flow.scrollTop-flow.clientHeight<110
  if(older){
    if(before!==box.firstElementChild?.dataset.key)return
    box.prepend(...page.messages.map(message));$('earlier').hidden=!page.more
    flow.scrollTop+=flow.scrollHeight-height;return
  }
  if(delivered?.waiting&&current===delivered.id){
    delivered.waiting=null
    paintPending()
  }
  status=page.status;loading=false;controls()
  const key=JSON.stringify(page)
  if(key===last)return
  const initial=!last;last=key
  const anchor=Array.from(box.children).find(n=>n.dataset.key===page.messages[0]?.key)
  if(anchor){
    for(let node=anchor;node;node=node.nextElementSibling){
      for(const btn of node.querySelectorAll('.photo'))photoObserver.unobserve(btn)
    }
    while(box.lastChild!==anchor)box.lastChild.remove()
    anchor.remove()
  }else{photoObserver.disconnect();box.replaceChildren();$('earlier').hidden=!page.more}
  box.append(...page.messages.map(message))
  $('status').textContent=page.backgroundAlert||({inProgress:'已发送 · 正在等待 Codex 回复…',failed:'本轮执行失败，请在 Mac 上查看详情。',interrupted:'本轮已中断'})[status]||(!box.children.length?'暂无文字消息':'')
  if(nearEnd||initial)flow.scrollTop=flow.scrollHeight
}
$('earlier').onclick=()=>loadPage(true).catch(e=>error(e.message))
// Keep just the receipt reference across reloads, never store prompts on disk.
function track(item){
  pending=item
  try{
    if(item)sessionStorage.setItem('outbox',JSON.stringify({id:item.id,nonce:item.nonce,time:item.time}))
    else sessionStorage.removeItem('outbox')
  }catch{}
}
function resumePending(){
  try{
    const saved=JSON.parse(sessionStorage.getItem('outbox'))
    if(!saved?.nonce||!saved.id)return
    pending={...saved,phase:'unknown'}
    openChat(saved.id);refresh()
  }catch{}
}
function paintPending(){
  const item=pending?.id===current?pending:delivered?.id===current?delivered.waiting:null
  const out=$('outbox')
  out.hidden=!item
  if(!item){out.replaceChildren();return}
  const label=({confirmed:'已发送 · 正在同步对话',sending:item.step||'正在发往 Mac…',entered:item.step||'Mac 已请求发送 · 等待同步对话',unknown:'正在核对发送状态，请勿重复发送'})[item.phase]
  const bubble=message({role:'user',time:item.time,key:'pending',photos:item.photos,text:item.text||(item.photos?.length?'':'正在恢复发送记录…')})
  bubble.querySelector('small').textContent=label
  out.replaceChildren(bubble)
}
function accept(item,result){
  if(pending!==item)return
  if(result.phase==='failed'){
    track(null)
    drafts.set(item.id,{text:item.text||'',folder:item.folder,photos:item.photos})
    if(current===item.id){setPhotos(item.photos||[]);$('draft').value=item.text||'';paintPending();resize();last=''}
    error(result.error||'发送失败，已恢复草稿。');controls();return
  }
  if(result.phase==='confirmed'){
    track(null)
    if(current===item.id){
      delivered={id:result.id,key:result.key,waiting:{...item,phase:'confirmed'}}
      openChat(result.id)
      lastRefresh=0
    }else{
      lastRefresh=0;controls()
    }
    return
  }
  if(result.step)item.step=result.step
  if(item.phase!=='entered')item.phase=result.phase||'unknown'
  paintPending();controls()
}
$('resolve').onclick=()=>{
  if(!pending||!confirm('只有核对过 Mac 上的消息后再停止跟踪。此操作不会取消任务或重新发送。'))return
  track(null);paintPending();controls();refresh()
}
$('compose').onsubmit=async e=>{
  e.preventDefault()
  if($('send').disabled||pending||!current)return
  const item={id:current,photos,text:$('draft').value,folder:$('folder').value,nonce:crypto.randomUUID(),time:Date.now(),phase:'sending'}
  version++;delivered=null;track(item);$('status').textContent=''
  drafts.delete(current);setPhotos([]);$('draft').value='';$('error').hidden=true
  paintPending();resize();$('flow').scrollTop=$('flow').scrollHeight
  try {
    const {id,text,folder,nonce}=item
    accept(item,await api('send',{id,text,folder,nonce,receipts:true,background:!!state.locked&&!!state.lockedSend,photos:item.photos.map(s=>s.split(',')[1])}))
  }catch(e){
    if(pending!==item)return
    if(e.rejected)accept(item,{phase:'failed',error:e.message})
    else accept(item,{phase:'unknown'})
  }
}
let lastRefresh=0
async function refresh(){
  if(!state||polling||document.hidden||paused)return
  polling=true
  const v=version
  try{
    const item=pending
    if(item){
      const result=await api('receipt',{nonce:item.nonce})
      if(pending!==item)return
      accept(item,result)
      if(v!==version||current===item.id)return
    }
    if(!current||Date.now()-lastRefresh>8000){
      const data=await api('list')
      if(v!==version)return
      state=data;lastRefresh=Date.now()
      const chat=state.chats.find(c=>c.id===current)
      if(chat){
        $('heading').textContent=chat.title
        $('meta').textContent=state.name+' · '+basename(chat.folder)
      }
    }
    if(!current)drawList()
    else if(current!=='new')await loadPage()
    else controls()
    $('devices').querySelector('i').style.background=''
  }catch(e){
    $('devices').querySelector('i').style.background='#d88a3d'
    if(pending)accept(pending,{phase:'unknown'})
    else error(e.message)
  }finally{polling=false}
}
document.addEventListener('visibilitychange',reconnect)
window.addEventListener('online',reconnect)
setInterval(()=>{if(current||pending||Date.now()-lastRefresh>6000)refresh()},2200)
notifyHost('ready')
start()
