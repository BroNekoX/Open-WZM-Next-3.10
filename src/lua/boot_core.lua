-- boot_core.lua —— core 层：一次性安装 / 待办队列 / 原生函数缓存 / 单一日志出口 / 设置序列化缓存。
--
-- 为什么在最前面：BOOT_PARTS 的第一段。整段引导体是**同一个 chunk**（一个 loadstring、
-- 没有 require），Lab 是 chunk 级 local，后面每一段的 Lab.xxx 都解析到这里的声明。
-- 所以 boot_gate 里原来那句 local Lab 必须删掉：同名的第二个 local 会把这张表遮成 nil。
--
-- 三条硬约束（改这里之前先读 docs/PITFALLS.md 16 / 21）：
--  1. 一次安装里抛的错必须继续抛到 __labPump 的 xpcall：core 层一律不写 pcall，不吞错。
--  2. 跨「同一 VM 里重推源码」的幂等状态放在 _G 下的一张表（__labCore）里。桥在引导期
--     每 300~600 ms 重调一次引导体，旧版靠 IIFE 把安装块整个重跑一遍；这里只跑一次。
--  3. 引擎表（Engine / Dvar / Lobby …）是启动过程中逐步填充的：Lab.fn 只缓存**命中**，
--     并且在命中时用 rawget 复核一眼 —— 安装块把原生槽替换掉以后缓存自动失效，
--     否则包裹过的 Engine/Dvar 会被缓存的旧函数盖回去。

local Lab
do
 local G=_G
 -- 同一 VM 内的幂等状态：一次安装的结果、未就绪的安装点、原生函数缓存、待办队列、日志缓存。
 -- 放 _G 下而不是 module 级变量：chunk 重推会重新执行这段代码，module 级变量会被清空。
  local st=rawget(G,'__labCore')
  if type(st)~='table' then
  st={done={},pending={},pendingN=0,order={},frame={},
      fnset=setmetatable({},{__mode='k'}),
      items={},head=1,tail=0,sources={},srcOrder={},
      tasks={},taskOrder={},cache={}}
  rawset(G,'__labCore',st)
 end
 local core={}
 -- 每拍一次 GetStackTop 的共享 pcall 目标：存成 chunk 级函数，热路径不再新建闭包。
 local function stackTop(fm,root)
  return fm.GetStackTop(fm.GetFlowManager(root))
 end
 Lab=core

 -- ===== 1. 一次性安装 =====
 -- 约定：安装体返回以 "waiting" 开头的字符串 = 环境还没就绪（引导体里原有的大量
 -- "waiting-xxx" 返回值就是这套语义），保持 pending，由 Lab.once.runAll() 每拍重试一次；
 -- 其它返回值（含 nil）视为完成，结果（含 nil）缓存住，同一 VM 里重复调用直接返回它。
 -- 硬约束：块体里任何「还没好、下拍再来」的分支都必须返回 waiting*。返回普通失败描述
 -- （例如 "No ..."）会被当成装完了 —— 迁到 once 之前这些块每次 VM 重推都会重跑，现在只有一次。
 local function waiting(v)
  return type(v)=='string' and v:lower():find('^waiting')~=nil
 end
 local function onceCall(_,key,fn)
  local slot=st.done[key]
  if slot then return slot[1] end
  local v=fn()
  if waiting(v) then
   if st.pending[key]==nil then st.order[#st.order+1]=key st.pendingN=st.pendingN+1 end
   st.pending[key]=fn
  else
   -- 之前 pending、这次直接装好了（重推时走的那条路）：计数要跟着收，否则 runAll 永远不空转停止。
   if st.pending[key]~=nil then st.pending[key]=nil st.pendingN=st.pendingN-1 end
   st.done[key]={v}
  end
  return v
 end
 local once=setmetatable({},{__call=onceCall})
 -- 每拍重试仍然没就绪的安装点。错误不拦：让 __labPump 的 xpcall 接住。
 once.runAll=function()
  -- 全部装完以后这张表是空的：稳态泵里一次哈希都不查（原来 12 项 × 3 次查表）。
  if st.pendingN==0 then return end
  local order=st.order
  for i=1,#order do
   local key=order[i]
   if st.done[key]==nil then
    local fn=st.pending[key]
    if fn then
     local v=fn()
     if not waiting(v) then st.done[key]={v} st.pending[key]=nil st.pendingN=st.pendingN-1 end
    end
   end
  end
 end
 core.once=once

 -- ===== 2. 待办队列 =====
 -- push(kind,payload) 立刻按 kind 格式化成最终字符串（格式表在下面，与改造前逐字一致），
 -- drain() 一次只取一条，取空时问一遍注册过的 source。泵一拍只带回一条字符串，
 -- 所以顺序 = push 顺序 = 改造前 if 链的检查顺序。
 local fmt={}
 local queue={}
 queue.push=function(kind,payload)
  local f=fmt[kind]
  local text
  if f then text=f(payload)
  elseif payload==nil then text=kind..':'
  else text=kind..':'..tostring(payload) end
  st.tail=st.tail+1
  st.items[st.tail]=text
 end
 queue.source=function(name,fn)
  if st.sources[name]==nil then st.srcOrder[#st.srcOrder+1]=name end
  st.sources[name]=fn
 end
 queue.drain=function()
  if st.head>st.tail then
   local order=st.srcOrder
   local fired=false
   for i=1,#order do
    local fn=st.sources[order[i]]
    if fn and fn() then fired=true break end
   end
   if not fired then return nil end
   if st.head>st.tail then return nil end
  end
  local text=st.items[st.head]
  st.items[st.head]=nil
  st.head=st.head+1
  -- 取空就回到起点：items 不会在长时间运行里一直长大（key 是连续整数）。
  if st.head>st.tail then st.head=1 st.tail=0 end
  return text
 end
 core.queue=queue

 -- ===== 3. 原生函数缓存 =====
 -- 引擎表按「哈希名前缀」取函数（老代码到处是 for k,v in pairs(t) 线性扫）。
 -- 只缓存命中；命中时 rawget 复核 key 仍指向同一个值，安装块替换过就重新扫。
 core.fn=function(t,hash)
  if type(t)~='table' then return nil end
  local byT=st.fnset[t]
  if not byT then byT={} st.fnset[t]=byT end
  local hit=byT[hash]
  if hit then
   if rawget(t,hit[1])==hit[2] then return hit[2] end
   byT[hash]=nil
  end
  for k,v in pairs(t) do
   if tostring(k):find(hash,1,true) then byT[hash]={k,v} return v end
  end
  return nil
 end

 -- ===== 4. 单一日志出口 =====
 -- 泵把 __labLastErr 带回 state.json 的 r（格式 'ui:<text>'）。原来六处手拼字符串，
 -- 现在统一走 Lab.log(kind,obj)：obj==nil 时只发 kind（老的 'equip-drain-missing' 没有冒号）。
 core.log=function(kind,obj)
  local text=(obj==nil) and kind or (kind..':'..tostring(obj))
  rawset(G,'__labLastErr',text)
  return text
 end

 -- ===== 4b. 玩家名规范化 =====
 -- 启动页、高级设置页和启动注入都走这一条；去掉控制字符与 ^ " \，保留中文等 UTF-8，
 -- 按码点最多 16 个。与 src/js/player_name.js / resource_manager.js 的规则一致。
 core.cleanName=function(v)
  local s=(type(v)=='string' and v) or ''
  -- 纯函数：大厅每拍可能用同一个名字问；命中上次输入直接返回，不再逐字节扫描或建临时表。
  if s==core._cnVal then return core._cnOut end
  local count,last=0,0
  for i=1,#s do
   local c=s:byte(i)
   if c>=32 and c~=127 and c~=94 and c~=34 and c~=92 then
    if c>=0xC0 then
     if count>=16 then break end
     count=count+1
    elseif c<128 then
     if count>=16 then break end
     count=count+1
    end
    last=i
   end
  end
  local out=''
  if last>0 then
   out=s:sub(1,last)
   -- 只保留原实现的合法字节：控制字符/引号/尖号/反斜杠剔除，UTF-8 续字节不计数也不丢。
   if out:find('[%z\1-\31\127"^\\]') then out=out:gsub('[%z\1-\31\127"^\\]','') end
   if out~='' and (out:byte(1)==32 or out:byte(#out)==32) then out=out:match('^ *(.-) *$') or '' end
  end
  core._cnVal=s core._cnOut=out
  return out
 end

 -- ===== 5. 脏标记缓存 =====
 -- 设置 JSON 只在页面置脏（lab.pendingSettings）时重建；同一代里重复取命中缓存。
 core.cache={
  get=function(key,build)
   local slot=st.cache[key]
   if slot and not slot.dirty then return slot.v end
   local v=build()
   st.cache[key]={v=v}
   return v
  end,
  mark=function(key)
   local slot=st.cache[key]
   if slot then slot.dirty=true end
  end,
 }

 -- ===== 6. 每拍到期事项 =====
 -- 开局状态机 / ProjectWZMMatchTick 这类「泵里必须按顺序问一遍」的东西按名字登记，
 -- due() 返回第一个非 nil 的结果。按名字登记（不是追加）是为了 chunk 重推时换成新闭包
 -- 而不重复执行。
 local tick={}
 tick.add=function(name,fn)
  if st.tasks[name]==nil then st.taskOrder[#st.taskOrder+1]=name end
  st.tasks[name]=fn
 end
 tick.due=function()
  local order=st.taskOrder
  for i=1,#order do
   local fn=st.tasks[order[i]]
   if fn then
    local r=fn()
    if r~=nil then return r end
   end
  end
  return nil
 end
  core.tick=tick

  -- ===== 7. 一拍一次的栈顶 =====
  -- LobbyTick / 大厅绑定 / PC hub 在同一次泵执行里各问一遍 GetFlowManager+GetStackTop。
  -- 三次都在同一个同步执行段里，中间没有让引擎跑事件循环的点，栈不可能变；缓存到泵结束。
  -- frame() 由 labPump 在开头清空（boot 直调 labHookTick 时缓存本来就是空的）。
  -- 这里的 pcall 与改造前泵里那句同义：ok=false 表示引擎还没就绪，原样交给调用方判断，
  -- 不吞错（真正的异常照样向上抛到 __labPump 的 xpcall）。
  core.frame=function()
   local f=st.frame
   if f then f.ok=nil f.top=nil else st.frame={} end
  end
  core.top=function()
   local f=st.frame
   local hit=f.top
   if hit~=nil then return f.ok,hit end
   local lui=rawget(G,'LUI')
   local fm=type(lui)=='table' and lui.FlowManager or nil
   local ok=false
   if type(fm)=='table' and type(fm.GetFlowManager)=='function' and type(fm.GetStackTop)=='function' then
    ok=true
   end
   local top=nil
   if ok then ok,top=pcall(stackTop,fm,lui.primaryRoot) end
   f.ok=ok
   f.top=top or false
   return ok,top
  end

  -- ===== 消息格式（泵协议）=====
 -- 改这里等于改桥的协议：字符串必须与改造前逐字一致（含冒号位置与 JSON 片段）。
 fmt['player-name']=function(p) return 'player-name:'..tostring(p) end
 fmt['gyro-cfg']=function(p) return 'gyro-cfg:'..string.format('{"smooth":%d,"amt":4.0}',p) end
 fmt['sensor-hz']=function(p) return 'sensor-hz:'..tostring(p) end
 fmt['render-pct']=function(p) return 'render-pct:'..tostring(p) end
 fmt['export-logs']=function() return 'export-logs:' end
 fmt['local-texture-quality']=function(p) return 'local-texture-quality:'..p end
 fmt['verdansk-gate']=function(p) return 'verdansk-gate:'..p end
 fmt['labominstall']=function(p) return 'labominstall:'..tostring(p) end
 fmt['persistence-probe']=function(p) return 'persistence-probe:'..p end
 -- 配装序列化在 boot_equip 的 store.drain 里（'equipment-save:[…]' 已成形），队列只做转发。
 fmt['equipment-save']=function(p) return p end

 -- 设置 JSON：原文从 boot_pump 搬过来，只把 lab 的取法换成 rawget（boot_core 在 chunk
 -- 最前面，拿不到后面分段声明的 local）。输出必须与改造前逐字节一致。
 local function jsonQuote(s)
  return '"'..tostring(s or ''):gsub('[%z\1-\31\\"]',function(c) return string.format('\\u%04x',string.byte(c)) end)..'"'
 end
 local function settingsJson()
  local lab=rawget(G,'ProjectWZMLocalCustomization')
  local js=jsonQuote
  local counts={}
  for k,v in pairs(lab.brCounts or {}) do
   if type(v)=='number' then counts[#counts+1]=js(tostring(k))..':'..math.floor(v) end
  end
  local g=lab.rendererOptions or {}
  local gp={}
  local bd=tonumber(lab.brDifficulty) or 0
  -- 设置页写的是老外那套 DISPLAY/IMAGE/DETAIL 的键（不止原来的八个），
  -- 不再逐项点名：rendererOptions 里的数值都存，收哪些由桥的 GFX 白名单决定。
  for k,vv in pairs(g) do
   if type(vv)=='number' and vv==vv and math.abs(vv)<=1e6 then
    gp[#gp+1]=js(tostring(k))..':'..string.format('%.4g',vv)
   end
  end
  local parts={
   '"mode":'..js(lab.gameMode or 'br'),
   '"tab":'..js(lab.pageTab or 'basic'),
   '"map":'..js(lab.selectedMap),
   '"mpMode":'..js(lab.mpMode),
   '"squad":'..(tonumber(lab.squadSize) or 2),
   '"difficulty":'..(tonumber(lab.botDifficulty) or 0)..(bd~=0 and (',"brDifficulty":'..bd) or ''),
   '"thirdPerson":'..(lab.thirdPerson and 'true' or 'false'),
   '"thread":'..(tonumber(lab.threadOpt) or 0),
   '"friendly":'..(tonumber(lab.friendlyBots) or tonumber(rawget(G,'ProjectWZMFriendlyBots')) or 5),
   '"enemy":'..(tonumber(lab.enemyBots) or tonumber(rawget(G,'ProjectWZMEnemyBots')) or 6),
   '"counts":{'..table.concat(counts,',')..'}',
   '"gfx":{'..table.concat(gp,',')..'}',
   '"rules":'..(function()
     local r=lab.matchRules or {}
     return '{"score":'..(tonumber(r.score) or 0)..',"minutes":'..(tonumber(r.minutes) or 20)
       ..',"start":'..(tonumber(r.start) or 5)..',"spawn":'..(tonumber(r.spawn) or 2)
       ..',"lastStand":'..(tonumber(r.lastStand) or 1)..',"armor":'..(tonumber(r.armor) or 1)
       ..',"radar":'..(tonumber(r.radar) or 1)..'}'
    end)(),
   '"combat":'..(function()
     local c=lab.combat or {}
     return '{"god":'..(tonumber(c.god) or 0)..',"dmg":'..(tonumber(c.dmg) or 1)
       ..',"fire":'..(tonumber(c.fire) or 1)..',"move":'..(tonumber(c.move) or 1)
       ..',"ammo":'..(tonumber(c.ammo) or 0)..',"recoil":'..(tonumber(c.recoil) or 0)..(tonumber(c.freezeBots)==1 and ',"freezeBots":1' or '')..'}'
    end)(),
  }
  return '{'..table.concat(parts,',')..'}'
 end
 fmt['settings-save']=function() return 'settings-save:'..core.cache.get('settings',settingsJson) end
end
