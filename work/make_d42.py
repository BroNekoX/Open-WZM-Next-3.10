# -*- coding: utf-8 -*-
"""生成 src/d42：把 4.1b 的「每次 UI VM 返回都重推 47 KB 主体」改成
「解析一次 + VM 内常驻函数」，页面源码内联，常态逻辑交给引擎自己的 UI 定时器。

4.1b 的实测成本（每 0.3~3 秒一次）：
  1. JS 侧把 47 KB 主体和崩溃/设置/配装字面量重新拼成字符串（约 50 KB 拷贝/次）；
  2. Memory.allocUtf8String 在游戏进程里再分配 50 KB；
  3. loadstring 把整个 chunk 重新解析一遍（含内层 47 KB 函数体）；
  4. 主体被重新执行：重扫 Engine/Dvar/CSV、重建闭包、重写 dvar。
第 3、4 步是引擎 Lua 状态机被反复重入搞坏的直接原因（libgame+0x4a880b8）。

4.2：
  引导：解析一次 -> __labBody310 常驻 VM；没就绪就调用这个函数重试，不再重推源码。
  稳态：只 getfield("__labPump") + pcall，零拼接、零解析、零分配。
  定时：引擎 UI 定时器（root:Wait）驱动 __labTick，桥完全不参与。
"""
import json
import os
import sys

ROOT = os.path.abspath('.')
SRC = os.path.join(ROOT, 'src', 'd41')
DST = os.path.join(ROOT, 'src', 'd42')

NEW_BRIDGE = r'''/* ===== 4.2 桥：引导解析一次，稳态只调用 VM 内的 __labPump =====================
   4.1b：每次 UI VM 返回都把 47 KB 主体拼成字符串 -> loadstring -> 执行。
         JS 侧 50 KB 拷贝、游戏进程 50 KB 分配、LuaJIT 50 KB 重新解析、主体重跑，
         每 0.3~3 秒一次。引擎 Lua 状态机被这样反复重入搞坏（libgame+0x4a880b8）。
   4.2 ：首帧解析一次，主体留成 VM 里的 __labBody310；之后稳态只有
         getfield("__labPump") + pcall。引导没就绪时调用已编译函数重试，
         不再重推源码。常态逻辑由引擎 UI 定时器（root:Wait）驱动。 */
Interceptor.attach(b.add(0x47ded18),{onEnter(a){
  if(busy){this.selected=false;return;}
  this.state=a[0];
  const ui=b.add(0xb7e0958).readPointer();
  this.selected=!a[0].isNull()&&!ui.isNull()&&a[0].equals(ui);
 },onLeave(){
  if(!this.selected||busy)return;
  let labVm='';
  try{labVm=b.add(0xb7e0958).readPointer().toString();}catch(_){return;}
  if(!labVm||labVm==='0x0')return;
  const labNow=Date.now();
  if(labVm!==globalThis.labVmSeen){
   /* 新的 UI VM：引导状态全部作废，从头来一遍 */
   globalThis.labVmSeen=labVm;globalThis.labNext=0;
   globalThis.labBootStr=null;globalThis.labBootFn=false;globalThis.labBooted=false;
  }
  if(labNow<(globalThis.labNext||0))return;
  busy=true;
  const L=this.state,top=getTop(L);
  let result='',status=1,via='pump';
  try{
   let request=null,reqSrc='';
   const remoteLua=globalThis.labPendingLua;
   if(remoteLua&&typeof remoteLua.lua==='string'){globalThis.labPendingLua=null;request=remoteLua;reqSrc=MEDIA;}
   /* 贴图档位：偏好只在需要时恢复一次，这里 30 s 兜底重试，不再是每 tick 调 */
   if(!request){
    try{if(!globalThis.labBooted||Date.now()>(globalThis.labTexNext||0)){globalThis.labTexNext=Date.now()+30000;setTextureQuality();}}catch(_){}
   }
   if(request){
    /* 调试通道：唯一还会解析源码的路径，而且只在有人下命令时才走 */
    via='request';
    getField(L,-10002,loader);pushString(L,Memory.allocUtf8String(request.lua));
    status=call(L,1,1,0);if(status===0)status=call(L,0,1,0);
   }else if(!globalThis.labBooted&&!globalThis.labBootFn){
    /* 首帧：解析一次引导体（wrapper 结束处已经执行过一次主体） */
    via='boot';
    if(!globalThis.labBootStr){
     try{globalThis.labBootStr=labBuildBootSource();}
     catch(e){log('boot-source-error',{e:String(e).slice(0,160)});}
    }
    let loadOk=false;
    if(globalThis.labBootStr){
     getField(L,-10002,loader);pushString(L,globalThis.labBootStr);
     /* loadstring 只编译，必须再 pcall 一次才会执行：返回值是 chunk 函数 */
     loadOk=call(L,1,1,0)===0;
     if(loadOk){globalThis.labBootFn=true;}
     else{
      const le=toString(L,-1,ptr(0));
      log('boot-load-error',{s:status,e:le.isNull()?null:le.readUtf8String().slice(0,300)});
     }
    }
    if(loadOk){
     status=call(L,0,1,0);
     if(status!==0){
      const ee=toString(L,-1,ptr(0));
      log('boot-run-error',{e:ee.isNull()?'?':ee.readUtf8String().slice(0,300)});
     }
     /* VM 刚创建时首次推送可能只是一次空执行（没有任何返回值、全局也没落下）：
        这里判定为没生效，下一拍重新推，否则会永远卡在 boot-retry 里调 nil 函数。 */
     const v0=toString(L,-1,ptr(0));
     if(status===0&&(v0.isNull()||!v0.readUtf8String())){
      globalThis.labBootFn=false;
      log('boot-empty-retry',{bytes:globalThis.labBootBytes||0});
     }
    }
   }else if(!globalThis.labBooted){
    /* 引导重试：只调用已编译的 __labBody310，绝不重推源码 */
    via='boot-retry';
    if(!globalThis.labBodyName)globalThis.labBodyName=Memory.allocUtf8String('__labBody310');
    getField(L,-10002,globalThis.labBodyName);
    status=call(L,0,1,0);
    if(status!==0){
     /* 函数不在（VM 换过 / 首次推送没落地）：回到重新推送，而不是一直报错 */
     globalThis.labBootFn=false;globalThis.labBootStr=null;
     log('boot-retry-lost',{});
    }
   }else{
    /* 稳态：一次 getfield + pcall，没有字符串、没有解析 */
    if(!globalThis.labPumpName)globalThis.labPumpName=Memory.allocUtf8String('__labPump');
    getField(L,-10002,globalThis.labPumpName);
    status=call(L,0,1,0);
    if(status!==0){
     /* 引擎切菜单/重载前端 UI 时会重建 Lua 状态，新状态地址常常复用旧地址，
        只看 0xb7e0958 指针会漏判。这就是 4.1b「每 tick 重推」真正兜住的问题。
        这里用「调用 __labPump 失败」来识别：报 nil 调用说明全局已经不在 → 立刻重推；
        其它错误只计数，避免把 pump 自身的 bug 当成状态丢失。 */
     const pe=(function(){try{const v=toString(L,-1,ptr(0));return v.isNull()?'':v.readUtf8String();}catch(_){return '';}})();
     const lost=/attempt to call a nil value/.test(pe);
     globalThis.labPumpFail=(globalThis.labPumpFail||0)+(lost?2:1);
     if(globalThis.labPumpFail>1){
      globalThis.labPumpFail=0;globalThis.labBooted=false;globalThis.labBootFn=false;
      globalThis.labBootStr=null;globalThis.labVmSeen='';
      log('pump-lost',{err:pe.slice(0,80)});
     }
    }else globalThis.labPumpFail=0;
   }
   const value=toString(L,-1,ptr(0));
   result=value.isNull()?'':value.readUtf8String();
   if(status!==0&&!result){const ee=toString(L,-1,ptr(0));result=ee.isNull()?'(lua-error)':ee.readUtf8String();}
   globalThis.labLastResult=result;
   if(status===0&&result.indexOf('boot-ok:')===0&&!globalThis.labBooted){
    globalThis.labBooted=true;
    globalThis.labNext=0;
    log('boot-ready',{r:result,ms:Date.now()-labBootT0,bytes:globalThis.labBootBytes||0});
   }
   if(status===0&&result==='export-logs:'){const p=globalThis.labExportLogs();result='export-logs:'+p;log('logs-exported',{path:p});}
   if((status===0||status===1)&&result.indexOf('gyro-cfg:')===0){try{const cfg=JSON.parse(result.slice(9));globalThis.labGyroSet(cfg);}catch(_){}}
   if((status===0||status===1)&&result.indexOf('sensor-hz:')===0){const h=parseInt(result.slice(10),10);if(h>=50&&h<=2000){globalThis.labSensorHz=h;log('sensor-hz',{hz:h});}}
   if((status===0||status===1)&&result.indexOf('render-pct:')===0){const pct=parseInt(result.slice(11),10);if(pct>=50&&pct<=200){try{log('render-pct-request',globalThis.labApplyRenderPct(pct));}catch(e){log('render-pct-error',{e:String(e).slice(0,80)});}}}
   if(status===0&&result.startsWith('equipment-save:'))result=globalThis.labSaveEquipment(result.slice(15));
   if(status===0&&result.startsWith('settings-save:')){globalThis.labSaveSettings(result.slice(14));result='settings-save-committed';}
   if(status===0&&result.startsWith('local-create-match-lobby:')){const parts=result.split(':');globalThis.lab310MatchMap=parts[1];globalThis.lab310SquadSize=Number(parts[2]);globalThis.lab310PlayerCount=Number(parts[3]);globalThis.lab310ThirdPerson=parts[4]==='1';globalThis.lab310CreateMatch();}
   if(status===0&&result.startsWith('local-texture-quality:')){
    try{setTextureQuality(Number(result.split(':')[1]));}
    catch(error){log('texture-quality-error',{error:String(error)});}
   }
   /* 一局打完清会话：只在开了局之后走一次，不是常驻路径 */
   if(globalThis.lab310MatchStartedAt&&globalThis.__labCleanedFor!==globalThis.lab310MatchStartedAt&&Date.now()-globalThis.lab310MatchStartedAt>(LAB_CFG.cleanupMs||120000)){
    try{
     getField(L,-10002,loader);
     pushString(L,Memory.allocUtf8String(CLEANUP_LUA));
     let sc=call(L,1,1,0);if(sc===0)sc=call(L,0,1,0);
     const vc=toString(L,-1,ptr(0));const rc=vc.isNull()?'(null)':vc.readUtf8String();
     if(rc!==globalThis.__labCleanLast){globalThis.__labCleanLast=rc;log('session-cleanup',{r:rc});}
     if(rc.indexOf('mm=false')>=0)globalThis.__labCleanedFor=globalThis.lab310MatchStartedAt;
    }catch(_){}
   }
   if(request){
    lastRequest=request.id;labSeen['l'+reqSrc]=request.id;
    log('lua-request',{id:request.id,src:reqSrc===dir?'app':'media',status,result});
    if(request.remote)globalThis.labOutPending={id:request.id,ok:status===0,kind:'lua',result:String(result).slice(0,60000)};
   }else if(result!==lastAuto){
    lastAuto=result;
    if(globalThis.labDiagOn||via==='boot')log('automatic-local-setup',{status,via,result});
   }
   globalThis.labTick=(globalThis.labTick||0)+1;
  }catch(e){
   log('lua-bridge-error',{error:String(e),via});
  }finally{
   try{const P=globalThis.labPush||(globalThis.labPush={});P[via]=(P[via]||0)+1;}catch(_){}
   setTop(L,top);busy=false;
   try{globalThis.labNext=Date.now()+labTickDelay(globalThis.labLastResult,via);}
   catch(_){globalThis.labNext=Date.now()+900;}
  }
 }});'''

BOOT_SOURCE = r'''  /* 引导体只在这里拼一次：主体 47 KB + 页面源码 + 崩溃/设置/配装字面量。
     之后桥只调用 VM 里的 __labBody310 / __labPump，永远不再走这条路。 */
  function labBuildBootSource(){
   const options=[];
   for (const [key,offset,min,max,isFloat] of [
    ['lod',0xab59f40,-1000,0,true],['fsr',0xab5a4d0,0,6,false],
    ['picmip',0xab5abe8,0,4,false],['distant',0xc0bd5e0,0,1,false]
   ]) {
    try{
     const dvar=b.add(offset).readPointer();
     if (dvar.isNull()||dvar.compare(ptr(0x1000))<0)continue;
     const value=isFloat?dvar.add(0x28).readFloat():dvar.add(0x28).readS32();
     if (value>=min && value<=max)options.push(key+'='+value);
    }catch(_){}
   }
   let pre='';
   pre+='rawset(_G,"ProjectWZMLabBots",'+(LAB_CFG.bots||0)+');';
   pre+='rawset(_G,"ProjectWZMMatchMemoryReady",'+(globalThis.labCompactPoolState?'true':'false')+');';
   pre+='rawset(_G,"ProjectWZMRendererOptions",{'+options.join(',')+'});';
   /* 页面源码内联进 VM：不再写 /sdcard、不再 loadfile（FUSE 读盘会阻塞主线程） */
   pre+='rawset(_G,"ProjectWZMPageSource",'+JSON.stringify(LAB_PAGE_LUA)+');';
   pre+=(globalThis.labCrashLua||'');
   pre+=(globalThis.labSettingsLua||'');
   pre+=(globalThis.labSavedEquipmentLua||'');
   let dsha='';
   try{dsha=labDshaBuiltin();}catch(_){dsha='';}
   let body='';
   /* 语言包/掉落/规则原来每 4 tick 重推一次，现在注册成 VM 里的函数，由 tick 调 */
   /* 语言包自动下载这段（dsha 的 lang 三块）会在离线环境里把游戏带进「正在下载」状态，
      而大厅的「开始游戏」按钮在下载态下是被引擎自己禁用的 —— 实测点了完全没反应。
      这里在包装时先把它三块的开关锁死，只保留「全解锁 / 规则」两块。 */
   if(dsha)body+='if not rawget(_G,"__labDsha") then rawset(_G,"__labDsha",function()\n'
     +'do local l=rawget(_G,"ProjectWZMLocalCustomization") if type(l)=="table" then l.dshaLangScan=true l.dshaLangDone=true l.dshaLangErr=true end end\n'
     +dsha+'\nend) end\n';
   body+='if not rawget(_G,"__labBody310") then rawset(_G,"__labBody310",function()\n'+defaultLua+'\nend) end\n';
   body+='return __labBody310()';
   const text=pre+body;
   globalThis.labBootBytes=text.length;
   return Memory.allocUtf8String(text);
  }'''

TAIL_DELAY = r'''function labTickDelay(r,via){
 /* 稳态 0.4s 一次 getfield+pcall：几乎零成本，但把「状态被引擎重建」和
    「配装待写盘」两个窗口都压到 0.4s 以内（4.1b 是 0.3~3s 的 47KB 重推）。 */
 if(via==='pump')return 400;
 if(via==='request')return 400;
 r=String(r||'');
 if(r.indexOf('waiting-')===0){
  var n=(globalThis.labWaitN=(globalThis.labWaitN||0)+1);
  return n<=6?300:(n<=18?600:1500);
 }
 globalThis.labWaitN=0;
 if(r.indexOf('boot-ok:')===0)return 900;
 if(r.indexOf('local-play:phase=')===0)return 5000;
 if(r.indexOf('local-play:')===0||r.indexOf('local-create-match')===0)return 400;
 if(r.indexOf('map-choice-ready')===0)return 1500;
 if(r.indexOf('menu=MainMenuMobile')===0)return (r.indexOf('scene=true')>=0?3000:1000);
 return 800;
}'''

LUA_TAIL = r'''
-- ===========================================================================
-- 4.2：引导结束，切成「引擎自驱」
--   __labTick 由引擎自己的 UI 定时器调用（root:Wait(600)），常态逻辑在这里跑；
--   __labPump 由桥调用，只把待办（画质/陀螺仪/配装/日志）交给 JS。
--   两者都不再经过 loadstring：主体只解析过一次。
-- ===========================================================================
local function labTick()
 local ok,err=pcall(function()
  local manager=LUI.FlowManager.GetFlowManager(LUI.primaryRoot)
  local top=LUI.FlowManager.GetStackTop(manager)
  -- 菜单重新压栈时引擎会新建一个 fenced 菜单项。fence 不打穿，top.menu 永远是 nil，
  -- 表现就是「回到大厅是空场景」。4.1b 靠每次 LoadFile('MainMenuMobile') 触发 prepare()
  -- 兜住这个；4.2 不再重载菜单，改由 tick 直接打穿 fence（更便宜，也不重建菜单）。
  local function openFence(name)
   pcall(function() FenceGroups[name]=nil end)
   for _,mi in ipairs(manager.menuInfoStack or {}) do
    if mi.name==name and mi.fenceGroup and not rawget(mi.fenceGroup,'__labPass') then
     local g=mi.fenceGroup
     rawset(g,'Frame',function(self) self._state=LUI.FenceGroup.STATE.pass end)
     rawset(g,'Passes',function() return true end)
     rawset(g,'__labPass',true)
     rawset(_G,'__labFenceRepairs',(rawget(_G,'__labFenceRepairs') or 0)+1)
    end
   end
  end
  if top and top.name and top.menu==nil then openFence(top.name) end
  -- 空页面自救：引擎某个菜单没建起来就会一直 menu=nil（点任何无用按钮都可能掉进来）。
  -- 4.1b 是靠每 tick 重推脚本「顺手」把界面推回去；这里显式做：连续 ~5 秒没有 menu
  -- 就以递增间隔重新压一次大厅，压回来就清零。
  local phase=rawget(_G,'ProjectWZMMatchStart')
  local inMatch=type(phase)=='table' and phase.phase~='idle'
  if (not top) or top.menu==nil then
   if not inMatch then
    local n=(rawget(_G,'__labEmptyTicks') or 0)+1
    rawset(_G,'__labEmptyTicks',n)
    local name=(top and top.name) or 'MainMenuMobile'
    if n==8 or n==18 or n==40 then
     rawset(_G,'__labAutoLobby',(rawget(_G,'__labAutoLobby') or 0)+1)
     pcall(openFence,name)
     pcall(LUI.FlowManager.RequestAddMenu,'MainMenuMobile',false,false,0)
    elseif n>40 then
     rawset(_G,'__labEmptyTicks',0)
    end
   end
  else
   rawset(_G,'__labEmptyTicks',0)
  end
  local en=lab.ensureLobby
  if type(en)=='function' then
   local okL,st=pcall(en)
   rawset(_G,'__labLobbyState',okL and st or ('lobby-error:'..tostring(st)))
  end
  local dsha=rawget(_G,'__labDsha')
  if type(dsha)=='function' then pcall(dsha) end
  -- 注意：ProjectWZMMatchTick 不在 UI 定时器里调（见 __labPump）。
  -- 4.1b 是在桥接（lua_pcall 返回）上下文里调的；换成 root:Wait 回调后，
  -- 引擎的大厅状态机不会再切到「即将开始比赛」，点开始游戏等于没反应。
  local ready=DataSources.frontEnd.frontend3D.isSceneRenderable:GetValue(0)
  -- 3D 场景只在菜单真正回到前台时建一次；重复建会把渲染对象挂在已释放节点上
  if top and top.menu and top.onTop and not top.opening and ready and top.name=='MainMenuMobile' then
   if lab.lastVisibleMenu~=top.menu then
    pcall(MainMenuMobileUtils.Set3DScene,top.menu,0)
    pcall(MainMenuMobileUtils.DisplayMainOperators,top.menu,0)
    lab.lastVisibleMenu=top.menu
   end
   lab.pendingPreviewRefresh=false
  elseif top and top.menu then
   lab.lastVisibleMenu=nil
  end
  if not lab.operatorCount then lab.operatorCount=#OPERATOR.GetAllOperatorsDataTable(0) end
 end)
 if not ok then rawset(_G,'__labTickError',tostring(err)) end
end
rawset(_G,'__labTick',labTick)

local function labPump()
 -- tick 也必须由桥接驱动。之前只靠 root:Wait(600) 的 beat：
 -- 引擎换场景后 primaryRoot 被替换，arm() 仍然返回成功但回调永远不来，
 -- beat 静默死掉 → 栅栏没人打穿、大厅没人绑 → 直接黑屏。
 local pc=(rawget(_G,'__labPumpCount') or 0)+1
 rawset(_G,'__labPumpCount',pc)
 if pc%2==1 then
  local tk=rawget(_G,'__labTick')
  if type(tk)=='function' then pcall(tk) end
 end
 -- 开局状态机整体放回桥接上下文（4.1b 就是在这里跑的）：
 -- button:SetButtonDisabled(false) 会同步派发事件，在大厅菜单计时器里做这件事，
 -- 引擎会把开局排进队列然后没人处理 —— 表现就是「开始游戏点了没反应」。
 local mt=rawget(_G,'ProjectWZMMatchTick')
 if type(mt)=='function' then
  local okR,r=pcall(mt)
  if okR and r then return r end
 end
 if lab.pendingGyro then
  lab.pendingGyro=nil
  local sm=tonumber(rawget(_G,'ProjectWZMGyroSmooth')) or 1
  local sn=tonumber(rawget(_G,'ProjectWZMGyroSens')) or 1.25
  return 'gyro-cfg:'..string.format('{"smooth":%d,"amt":4.0,"sens":%.2f}',sm,sn)
 end
 if lab.pendingSensorHz then
  local h=lab.pendingSensorHz lab.pendingSensorHz=nil
  rawset(_G,'ProjectWZMSensorHz',h)
  return 'sensor-hz:'..tostring(h)
 end
 if lab.pendingRenderPct then
  local v=lab.pendingRenderPct lab.pendingRenderPct=nil
  return 'render-pct:'..tostring(v)
 end
 if lab.exportLogs then lab.exportLogs=nil return 'export-logs:' end
 if lab.pendingTextureQuality~=nil then
  local q=lab.pendingTextureQuality lab.pendingTextureQuality=nil
  return 'local-texture-quality:'..q
 end
 if lab.persistence then
  local pending=lab.persistence.drain()
  if pending then return pending end
 end
 -- 兜底：引擎定时器要是没在跑（菜单整体重建时 root 会换），这里补一次
 local beat=rawget(_G,'__labBeatCount') or 0
 if beat==(rawget(_G,'__labLastPumpBeat') or -1) then labTick() end
 rawset(_G,'__labLastPumpBeat',beat)
 return nil
end
rawset(_G,'__labPump',labPump)

local lobbyState=rawget(_G,'__labLobbyState')
if lab.mapChoiceButton then
 rawset(_G,'__labBoot310',true)
 return 'boot-ok:'..tostring(lab.selectedMap)..';lobby='..tostring(lobbyState)
end
return 'waiting-lobby:'..tostring(lobbyState)
'''

MATCH_PAGE_LUA = r'''  -- ================================================================ 对局页
  local cm = containers.match
  do
    -- 左卡：模式 + 地图合并成一张（原来两张卡各留一大片空白）
    mkTile(cm, -1080, -390, 760, 700, C_PANEL, 0.92)
    mkLabel(cm, '模式与地图', -1080, -382, 760, 50, 28, C_DIM)

    mkLabel(cm, '模式', -1054, -330, 160, 34, 21, C_DIM, LUI.Alignment.Left)
    button(cm, 'mode_br', '大逃杀', -1054, -292, 344, 92, function()
      if isMP(st.map) then st.map = BR_MAPS[1].ref; st.mode = 'br'; st.brCount = BR_COUNTS[BR_MAPS[1].ref] or 48 end
      commit(); syncAll()
    end, 28)
    button(cm, 'mode_mp', '多人对战', -690, -292, 344, 92, function()
      if not isMP(st.map) then st.map = MP_MAPS[1] and MP_MAPS[1].ref or 'mp_mgl_hardhat' end
      commit(); syncAll()
    end, 28)

    mkLabel(cm, '地图', -1054, -186, 160, 34, 21, C_DIM, LUI.Alignment.Left)

    local brBox, mpBox = fullscreen(), fullscreen()
    cm:addElement(brBox); cm:addElement(mpBox)
    group.brMap, group.mpMap = brBox, mpBox

    for i, m in ipairs(BR_MAPS) do
      local ref, idx = m.ref, i
      button(brBox, 'map_' .. ref, m.name, -1054 + (idx - 1) * 364, -146, 344, 92, function()
        st.map = ref; st.mode = 'br'; st.brCount = BR_COUNTS[ref] or 48; commit(); syncAll()
      end, 26)
    end
    mkLabel(brBox, '佛丹斯克需要先在资源管理里下载完成', -1054, 120, 708, 34, 18, C_HINT, LUI.Alignment.Left)

    for i, m in ipairs(MP_MAPS) do
      local ref = m.ref
      local col = (i - 1) % 2
      local row = math.floor((i - 1) / 2)
      button(mpBox, 'map_' .. ref, m.name, -1054 + col * 364, -146 + row * 104, 344, 92, function()
        st.map = ref; commit(); syncAll()
      end, 26)
    end

    mkLabel(cm, '人机难度影响命中率', -1054, 236, 708, 34, 18, C_HINT, LUI.Alignment.Left)

    -- 中卡：人机与规则（吃掉原来地图卡多出来的横向空间）
    mkTile(cm, -300, -390, 900, 700, C_PANEL, 0.92)
    mkLabel(cm, '人机与规则', -300, -382, 900, 50, 28, C_DIM)

    mkLabel(cm, '难度', -274, -330, 120, 34, 21, C_DIM, LUI.Alignment.Left)
    for i = 1, #BOT_NAMES do
      local idx = i - 1
      button(cm, 'bot_' .. idx, BOT_NAMES[i], -274 + idx * 216, -292, 196, 84, function()
        st.bots = idx; commit(); syncAll()
      end, 23)
    end

    local brRule, mpRule = fullscreen(), fullscreen()
    cm:addElement(brRule); cm:addElement(mpRule)
    group.brRule, group.mpRule = brRule, mpRule

    mkLabel(brRule, '队伍', -274, -186, 120, 34, 21, C_DIM, LUI.Alignment.Left)
    for i = 1, 3 do
      local s = i + 1
      button(brRule, 'squad_' .. s, SQUAD_NAMES[s], -274 + (i - 1) * 280, -148, 260, 84, function()
        st.squad = s; commit(); syncAll()
      end, 23)
    end
    mkLabel(brRule, '总人数', -274, -42, 120, 34, 21, C_DIM, LUI.Alignment.Left)
    local COUNTS = { 32, 48, 64, 120 }
    for i = 1, #COUNTS do
      local n = COUNTS[i]
      button(brRule, 'count_' .. n, tostring(n), -274 + (i - 1) * 216, -4, 196, 84, function()
        st.brCount = n; commit(); syncAll()
      end, 23)
    end
    mkLabel(brRule, '总人数不是实际刷怪数，人机由引擎按圈刷新', -274, 120, 848, 34, 18, C_HINT, LUI.Alignment.Left)

    mkLabel(mpRule, '人数', -274, -186, 120, 34, 21, C_DIM, LUI.Alignment.Left)
    for i = 1, #TEAM_SIZES do
      local s = TEAM_SIZES[i]
      button(mpRule, 'team_' .. s, s .. 'v' .. s, -274 + (i - 1) * 216, -148, 196, 84, function()
        st.teamSize = s; commit(); syncAll()
      end, 23)
    end
    mkLabel(mpRule, '玩法', -274, -42, 120, 34, 21, C_DIM, LUI.Alignment.Left)
    for i, m in ipairs(MP_MODES) do
      local ref = m.ref
      local col = (i - 1) % 3
      local row = math.floor((i - 1) / 3)
      button(mpRule, 'gm_' .. ref, m.name, -274 + col * 289, -4 + row * 92, 270, 76, function()
        st.mode = ref; commit(); syncAll()
      end, 21)
    end

    -- 右卡：本次对局（收窄，让中间卡拿空间）
    mkTile(cm, 620, -390, 460, 700, C_PANEL, 0.92)
    mkLabel(cm, '本次对局', 620, -382, 460, 50, 28, C_DIM)
    local summaryKeys = { '地图', '模式', '规模', '人数', '人机', '视角' }
    local summaryVals = {}
    for i = 1, #summaryKeys do
      local y = -320 + (i - 1) * 104
      mkLabel(cm, summaryKeys[i], 650, y, 140, 62, 23, C_DIM, LUI.Alignment.Left)
      summaryVals[i] = mkLabel(cm, '', 800, y, 250, 62, 27, C_TXT, LUI.Alignment.Right)
    end

    local function syncMatch()
      local mp = isMP(st.map)
      mark('mode_br', not mp)
      mark('mode_mp', mp)
      setVisible(group.brMap, not mp)
      setVisible(group.mpMap, mp)
      setVisible(group.brRule, not mp)
      setVisible(group.mpRule, mp)
      for i = 1, #BR_MAPS do mark('map_' .. BR_MAPS[i].ref, st.map == BR_MAPS[i].ref) end
      for i = 1, #MP_MAPS do mark('map_' .. MP_MAPS[i].ref, st.map == MP_MAPS[i].ref) end
      for i = 0, #BOT_NAMES - 1 do mark('bot_' .. i, st.bots == i) end
      for i = 1, 3 do mark('squad_' .. (i + 1), st.squad == i + 1) end
      for i = 1, #COUNTS do mark('count_' .. COUNTS[i], st.brCount == COUNTS[i]) end
      for i = 1, #TEAM_SIZES do mark('team_' .. TEAM_SIZES[i], st.teamSize == TEAM_SIZES[i]) end
      for i = 1, #MP_MODES do mark('gm_' .. MP_MODES[i].ref, st.mode == MP_MODES[i].ref) end
      summaryVals[1]:setText(mapName(st.map))
      summaryVals[2]:setText(mp and modeName(st.mode) or '大逃杀')
      summaryVals[3]:setText(mp and (st.teamSize .. 'v' .. st.teamSize) or (SQUAD_NAMES[st.squad] or '双人'))
      summaryVals[4]:setText(mp and tostring(st.teamSize * 2) or tostring(st.brCount))
      summaryVals[5]:setText(BOT_NAMES[st.bots + 1] or '新兵')
      summaryVals[6]:setText(st.third and '第三人称' or '第一人称')
    end
    syncers[#syncers + 1] = syncMatch
  end

'''

CRASH_PAGE_LUA = r'''
-- ============================================================================
-- 独立崩溃窗口：和「选择模式」页分开，从大厅顶部的横幅按钮进
-- ============================================================================
local function buildCrash(controller)
  local lab = rawget(_G, 'ProjectWZMLocalCustomization')
  local menu = MenuBuilder.BuildRegisteredType('uielement', controller or 0)
  menu.id = 'LabCrashLog'

  local bg = LUI.UIImage.new()
  bg:SetAnchorsAndPosition(0, 0, 0, 0, 0, 0, 0, 0)
  bg:SetRGBFromInt(C_BG)
  bg:SetAlpha(0.98)
  menu:addElement(bg)

  mkLabel(menu, '上次启动崩溃了', -880, -430, 900, 60, 40, C_WARN, LUI.Alignment.Left)
  mkLabel(menu, '详情可导出到 下载/WZM-logs.txt', -880, -372, 1400, 40, 22, C_HINT, LUI.Alignment.Left)

  local body = tostring(rawget(_G, 'ProjectWZMLastCrash') or '(没有内容)')
  local y = -300
  local n = 0
  for line in body:gmatch('[^\n]+') do
    n = n + 1
    if n > 14 then break end
    mkLabel(menu, line:sub(1, 110), -880, y, 1760, 42, 17, C_TXT, LUI.Alignment.Left)
    y = y + 44
  end
  if n == 0 then mkLabel(menu, '(没有内容)', -880, -300, 1760, 42, 18, C_TXT, LUI.Alignment.Left) end

  local function closePage()
    FenceGroups.MainMenuMobile = nil
    pcall(LUI.FlowManager.RequestAddMenu, 'MainMenuMobile', false, false, 0)
  end
  local function mkButton(id, text, x, y, w, h, fn)
    local e = LUI.UIButton.new()
    e.id = id
    e:SetAnchorsAndPosition(0.5, 0.5, 0.5, 0.5, px(x), px(x + w), px(y), px(y + h))
    local fill = LUI.UIImage.new()
    fill:SetAnchorsAndPosition(0, 0, 0, 0, 0, 0, 0, 0)
    fill:SetRGBFromInt(C_OFF)
    e:addElement(fill)
    mkLabel(e, text, -w / 2, -h / 2, w, h, 24, C_TXT)
    e:registerEventHandler('button_action', function() pcall(fn); return true end)
    e:registerEventHandler('button_action_disable', function() pcall(fn); return true end)
    menu:addElement(e)
    return e
  end
  mkButton('crash_export', '导出日志', -420, 330, 260, 84, function()
    rawset(_G, 'ProjectWZMCrashHint', '已导出：下载/WZM-logs.txt')
    if lab then lab.exportLogs = true end
  end)
  mkButton('crash_clear', '清除提示', -120, 330, 260, 84, function()
    if lab then lab.crashSeen = true end
    rawset(_G, 'ProjectWZMLastCrash', nil)
    closePage()
  end)
  mkButton('crash_close', '关闭', 180, 330, 260, 84, closePage)

  for _, ev in ipairs({ 'back', 'menu_back', 'ui_back', 'menu_backbutton', 'on_back' }) do
    pcall(function() menu:registerEventHandler(ev, function() closePage(); return true end) end)
  end
  return menu
end
M.buildCrash = buildCrash

'''

PAGE_CLOSE_OLD = """    pcall(MenuBuilder.LoadFile, 'MainMenuMobile')
    FenceGroups.MainMenuMobile = nil"""
PAGE_CLOSE_NEW = """    -- 4.2: 不再 LoadFile('MainMenuMobile')。实测 LoadFile 会连带触发一次前端 Lua 状态
    -- 重建（我们的钩子、待写盘的配装记录全没了），而 RequestAddMenu 本身就能把大厅推回来。
    -- fence 由 tick 兜（见 __labTick 里的 openFence）。
    FenceGroups.MainMenuMobile = nil"""

PAGE_COMMENT_OLD = """  /* 原生选择页源码（Lua）。随包内嵌，启动时写到 files/lab_modeselect.lua，
   Lua 侧 loadfile 加载并注册成菜单页；不依赖外部文件，改页面也不用重打包。 */"""

PAGE_COMMENT_NEW = """  /* 原生选择页源码（Lua）。随引导体一次性进 VM（ProjectWZMPageSource），
   运行时 loadstring 一次并缓存成 ProjectWZMPageModule；不再落盘、不再 loadfile。 */"""


def die(msg):
    sys.exit('make_d42: ' + msg)


def lua_literal_span(js, key='const defaultLua="'):
    i = js.index(key)
    j = i + len(key)
    while j < len(js):
        if js[j] == '\\':
            j += 2
            continue
        if js[j] == '"':
            break
        j += 1
    return i, j


def main():
    js = open(os.path.join(SRC, 'lab_startup.js'), encoding='utf-8').read()
    page = open(os.path.join(SRC, 'lab_modeselect.lua'), encoding='utf-8').read()

    # ---------------- 1. 取出 defaultLua（引导主体） -------------------
    i, j = lua_literal_span(js)
    key = 'const defaultLua="'
    lua = json.loads(js[i + len(key) - 1:j + 1])

    # ---------------- 2. 引导主体：已引导则直接走 pump ----------------------
    lua = ("if rawget(_G,'__labBoot310') then return __labPump() end\n"
           "-- 4.2: 本块只在引导阶段执行；引导完成后 __labPump 接管，主体不再重跑。\n") + lua

    # ---------------- 3. 页面从 loadfile 改成 VM 内 loadstring -------------
    old_load = (" local path=rawget(_G,'ProjectWZMPagePath')\n"
                " if type(path)~='string' then return nil end\n"
                " local f=loadfile(path)\n"
                " if not f then return nil end")
    if old_load not in lua:
        die('page loader block not found')
    lua = lua.replace(old_load,
                      " local src=rawget(_G,'ProjectWZMPageSource')\n"
                      " if type(src)~='string' then return nil end\n"
                      " local f=loadstring(src)\n"
                      " if not f then return nil end", 1)

    # ---------------- 4. 大厅绑定改成可重复调用（菜单重建后要重绑） ----------
    if 'lab.mapChoiceButton=trigger\n' not in lua:
        die('trigger bind anchor missing')
    lua = lua.replace('lab.mapChoiceButton=trigger\n',
                      'lab.mapChoiceButton=trigger\n lab.selectionTrigger=trigger\n', 1)
    old_refresh = (" local title=find(trigger,'Title');if title then title:setText(name)end\n"
                   " local subtitle=find(trigger,'Subtitle');if subtitle then subtitle:setText(mode..' | 选择模式')end")
    if old_refresh not in lua:
        die('refresh block not found')
    lua = lua.replace(old_refresh,
                      " local t=lab.selectionTrigger\n"
                      " if not t then return end\n"
                      " local title=find(t,'Title');if title then title:setText(name)end\n"
                      " local subtitle=find(t,'Subtitle');if subtitle then subtitle:setText(mode..' | 选择模式')end", 1)

    # ---------------- 5. 包成 ensureLobby（菜单重建后由 tick 重新绑定） ------
    start_anchor = ("local lab=ProjectWZMLocalCustomization\n"
                    "if not lab or not lab.autoReady then return 'waiting-local-lobby' end")
    if start_anchor not in lua:
        die('lobby block start not found')
    lua = lua.replace(start_anchor,
                      "local lab=ProjectWZMLocalCustomization\n"
                      "if lab and not lab.ensureLobby then\n"
                      "lab.ensureLobby=function()\n"
                      "local lab=ProjectWZMLocalCustomization\n"
                      "if not lab or not lab.autoReady then return 'waiting-local-lobby' end", 1)
    end_anchor = "refresh()\nreturn 'map-choice-ready:'..tostring(lab.selectedMap)\n"
    if end_anchor not in lua:
        die('lobby block end not found')
    lua = lua.replace(end_anchor,
                      "refresh()\nreturn 'map-choice-ready:'..tostring(lab.selectedMap)\n"
                      "end\n"
                      "end\n"
                      "if lab then\n"
                      " local lobbyOk,lobbyState=pcall(lab.ensureLobby)\n"
                      " if not lobbyOk then lobbyState='lobby-error:'..tostring(lobbyState) end\n"
                      " rawset(_G,'__labLobbyState',lobbyState)\n"
                      "end\n", 1)

    # ---------------- 6. 尾部：换成 __labTick / __labPump -------------------
    tail_at = lua.index('if lab and lab.pendingGyro then')
    if tail_at < 0:
        die('tail anchor not found')
    lua = lua[:tail_at] + LUA_TAIL

    # ---------------- 6b. 选模式按钮：先解禁用再绑，且不绑 disable 事件 ----------
    old_bind = ("trigger:registerEventHandler('button_action',openSelectionPage)\n"
                "trigger:registerEventHandler('button_action_disable',openSelectionPage)\n"
                "trigger:SetButtonDisabled(false)")
    if old_bind not in lua:
        die('trigger bind site not found')
    lua = lua.replace(old_bind,
                      "-- 4.2: 两个事件都要绑。引擎把这张卡当「禁用态」处理，\n"
                      "-- 只绑 button_action 会出现「点了没反应」；绑 disable 又会被状态变化\n"
                      "-- 触发一次自动打开，所以在 openSelectionPage 里用 beat 做去抖。\n"
                      "trigger:SetButtonDisabled(false)\n"
                      "trigger:registerEventHandler('button_action',openSelectionPage)\n"
                      "trigger:registerEventHandler('button_action_disable',openSelectionPage)\n"
                      "rawset(_G,'__labBindBeat',rawget(_G,'__labBeatCount') or 0)", 1)
    old_open = ("local function openSelectionPage()\n"
                " local ok,res=pcall(lab.openSelectionPage)")
    if old_open not in lua:
        die('openSelectionPage anchor not found')
    lua = lua.replace(old_open,
                      "local function openSelectionPage()\n"
                      " -- 去抖：页面已经开着、或刚绑定（引擎在按钮状态变化时也会派发事件）就忽略\n"
                      " local fm=LUI.FlowManager\n"
                      " local et=fm.GetStackTop(fm.GetFlowManager(LUI.primaryRoot))\n"
                      " if et and et.name=='labmodeselect' then return true end\n"
                      " local bb=rawget(_G,'__labBeatCount') or 0\n"
                      " if bb-(rawget(_G,'__labBindBeat') or -99)<2 then return true end\n"
                      " local ok,res=pcall(lab.openSelectionPage)", 1)

    # ---------------- 6c. 大厅上直接显示「上次崩溃」，不用进页面 --------------
    old_refresh_call = ("trigger:SetButtonDisabled(false)\n"
                        "trigger:registerEventHandler('button_action',openSelectionPage)\n"
                        "trigger:registerEventHandler('button_action_disable',openSelectionPage)\n"
                        "rawset(_G,'__labBindBeat',rawget(_G,'__labBeatCount') or 0)\n"
                        "refresh()")
    if old_refresh_call not in lua:
        die('refresh call site not found')
    lua = lua.replace(old_refresh_call,
                      "trigger:SetButtonDisabled(false)\n"
                      "trigger:registerEventHandler('button_action',openSelectionPage)\n"
                      "trigger:registerEventHandler('button_action_disable',openSelectionPage)\n"
                      "rawset(_G,'__labBindBeat',rawget(_G,'__labBeatCount') or 0)\n"
                      "-- 大厅上直接把「上次崩溃」显示一下（原来必须进页面日志页才看得到）\n"
                      "if not lab.crashShown then\n"
                      " lab.crashShown=true\n"
                      " local raw=tostring(rawget(_G,'ProjectWZMLastCrash') or '')\n"
                      " if raw~='' and not lab.crashSeen then\n"
                      "  pcall(function()\n"
                      "   local brief=raw:gsub('%s+',' '):sub(1,72)\n"
                      "   local t=LUI.UIText.new()\n"
                      "   t:SetAnchorsAndPosition(0.5,0.5,0,0,-720*_1080p,720*_1080p,60*_1080p,150*_1080p)\n"
                      "   t:SetFont(FONTS.GetFont(FONTS.PrimaryBold.File))\n"
                      "   t:SetFontSize(21*_1080p)\n"
                      "   t:SetAlignment(LUI.Alignment.Center)\n"
                      "   t:SetRGBFromInt(0xc7663a)\n"
                      "   t:setText('上次启动崩溃：'..brief..'\\n进「选择模式 → 日志」看详情')\n"
                      "   menu:addElement(t)\n"
                      "   menu:Wait(12000).onComplete=function() pcall(function() t:RemoveFromParent() end) end\n"
                      "  end)\n"
                      " end\n"
                      "end\n"
                      "refresh()", 1)

    # ---------------- 6c2. 对局页重排：模式+地图合并、人机与规则加宽、汇总卡收窄 ----
    a = page.index('  -- ================================================================ 对局页')
    b = page.index('  -- ================================================================ 画质页')
    page = page[:a] + MATCH_PAGE_LUA + page[b:]

    # ---------------- 6c3. 按钮文字垂直居中 + 顶部页签加大 ----------------
    old_lbl = "    local t = mkLabel(e, value, -w / 2, -h / 2, w, h, size or 27, C_TXT)"
    if old_lbl not in page:
        die('button label anchor not found')
    page = page.replace(old_lbl,
                        "    -- 文字垂直居中：UIText 是从文本框顶部画字形的，铺满整个按钮就会整体偏上。\n"
                        "    -- 给一个约 1.7 倍字号的小框，再把它在按钮里垂直居中。\n"
                        "    local th = (size or 27) * 1.7\n"
                        "    local t = mkLabel(e, value, -w / 2, -th / 2, w, th, size or 27, C_TXT)", 1)
    old_tab = "    local tw, tgap = 148, 10"
    if old_tab not in page:
        die('tab size anchor not found')
    page = page.replace(old_tab, "    local tw, tgap = 190, 12", 1)
    old_tab2 = ("      tabEls[t[1]] = button(menu, key, t[2], x0 + (i - 1) * (tw + tgap), -498, tw, 62,\n"
                "        function() showTab(t[1]) end, 23)")
    if old_tab2 not in page:
        die('tab button anchor not found')
    page = page.replace(old_tab2,
                        "      tabEls[t[1]] = button(menu, key, t[2], x0 + (i - 1) * (tw + tgap), -500, tw, 76,\n"
                        "        function() showTab(t[1]) end, 26)", 1)

    # 6c5/6c6 已撤销：开局路径恢复 4.1b 原样（menu:Wait 链 + 原始按钮绑定）

    # ---------------- 6c4. 渲染缩放接渲染器内部接口（GPU 常年 78% 忙，这是最直接的杠杆）----
    old_fsr = ("    row('fsr', '渲染缩放', 100, { '1', '2', '3', '4', '5', '6', '7' }, function(c)\n"
               "      local v = c - 1\n"
               "      dset(FSR, v); gfx.fsr = v\n"
               "    end, function()\n"
               "      return (tonumber(gfx.fsr) or 0) + 1\n"
               "    end)")
    if old_fsr not in page:
        die('fsr row not found')
    page = page.replace(old_fsr,
        "    -- 渲染缩放：走渲染器内部的缩放接口（JS 侧 labApplyRenderPct），不是 dvar 里的 fsr。\n"
        "    -- 实测 GPU 常年 ~78% 忙，这一项是帧率最直接的杠杆。\n"
        "    local PCTS = { 50, 90, 80, 70, 60 }\n"
        "    local PCT_LABELS = { '原生', '90%', '80%', '70%', '60%' }\n"
        "    row('fsr', '渲染缩放', 100, PCT_LABELS, function(c)\n"
        "      lab.pendingRenderPct = PCTS[c]\n"
        "      gfx.renderPct = PCTS[c]\n"
        "    end, function()\n"
        "      local cur = tonumber(gfx.renderPct) or 50\n"
        "      for i = 1, #PCTS do if PCTS[i] == cur then return i end end\n"
        "      return 1\n"
        "    end)", 1)

    # ---------------- 6d. 页面固定从「对局」页进（崩溃信息已经显示在大厅上）----
    old_tab = ("    tab      = (rawget(_G, 'ProjectWZMLastCrash') and not lab.crashSeen) and 'log' or 'match',")
    if old_tab not in page:
        die('page default tab not found')
    page = page.replace(old_tab,
                        "    -- 4.2: 崩溃信息直接显示在大厅上，页面固定从「对局」页进\n"
                        "    tab      = 'match',", 1)

    # ---------------- 6e. 独立崩溃窗口：opener + 大厅可点横幅 + 页面去掉日志页签 ----
    open_anchor = (" local ok,err=pcall(LUI.FlowManager.RequestAddMenu,PAGE_NAME,false,false,0)\n"
                   " if not ok then return 'page-open-failed:'..tostring(err) end\n"
                   " return 'page-opened'\n"
                   "end")
    if open_anchor not in lua:
        die('page opener anchor not found')
    lua = lua.replace(open_anchor, open_anchor + "\n"
                      "local CRASH_PAGE='labcrashlog'\n"
                      "rawset(_G,'ProjectWZMCrashPageName',CRASH_PAGE)\n"
                      "lab.openCrashPage=function()\n"
                      " local mod=labPageModule()\n"
                      " if not mod or type(mod.buildCrash)~='function' then return 'crash-page-missing' end\n"
                      " pcall(MenuBuilder.registerType,CRASH_PAGE,mod.buildCrash)\n"
                      " if not MenuBuilder.IsTypeRegistered(CRASH_PAGE) then return 'crash-register-failed' end\n"
                      " FenceGroups[CRASH_PAGE]=nil\n"
                      " local ok,err=pcall(LUI.FlowManager.RequestAddMenu,CRASH_PAGE,false,false,0)\n"
                      " if not ok then return 'crash-open-failed:'..tostring(err) end\n"
                      " return 'crash-opened'\n"
                      "end", 1)

    old_banner = ("   local t=LUI.UIText.new()\n"
                  "   t:SetAnchorsAndPosition(0.5,0.5,0,0,-720*_1080p,720*_1080p,60*_1080p,150*_1080p)\n"
                  "   t:SetFont(FONTS.GetFont(FONTS.PrimaryBold.File))\n"
                  "   t:SetFontSize(21*_1080p)\n"
                  "   t:SetAlignment(LUI.Alignment.Center)\n"
                  "   t:SetRGBFromInt(0xc7663a)\n"
                  "   t:setText('上次启动崩溃：'..brief..'\\n进「选择模式 → 日志」看详情')\n"
                  "   menu:addElement(t)\n"
                  "   menu:Wait(12000).onComplete=function() pcall(function() t:RemoveFromParent() end) end\n")
    if old_banner not in lua:
        die('lobby banner anchor not found')
    lua = lua.replace(old_banner,
                      "   local b=LUI.UIButton.new()\n"
                      "   b.id='LabCrashHint'\n"
                      "   b:SetAnchorsAndPosition(0.5,0.5,0,0,-560*_1080p,560*_1080p,64*_1080p,152*_1080p)\n"
                      "   local bgm=LUI.UIImage.new()\n"
                      "   bgm:SetAnchorsAndPosition(0,0,0,0,0,0,0,0)\n"
                      "   bgm:SetRGBFromInt(0x1a1210)\n"
                      "   bgm:SetAlpha(0.55)\n"
                      "   b:addElement(bgm)\n"
                      "   local tx=LUI.UIText.new()\n"
                      "   tx:SetAnchorsAndPosition(0,0,0,0,0,0,0,0)\n"
                      "   tx:SetFont(FONTS.GetFont(FONTS.PrimaryBold.File))\n"
                      "   tx:SetFontSize(20*_1080p)\n"
                      "   tx:SetAlignment(LUI.Alignment.Center)\n"
                      "   tx:SetRGBFromInt(0xc7663a)\n"
                      "   tx:setText('上次启动崩溃：'..brief..'\\n点这里看详情')\n"
                      "   b:addElement(tx)\n"
                      "   b:registerEventHandler('button_action',function() pcall(lab.openCrashPage) return true end)\n"
                      "   b:registerEventHandler('button_action_disable',function() pcall(lab.openCrashPage) return true end)\n"
                      "   menu:addElement(b)\n"
                      "   menu:Wait(20000).onComplete=function() pcall(function() b:RemoveFromParent() end) end\n", 1)

    old_tabs = ("  local TABS = { { 'match', '对局' }, { 'graphics', '画质' }, { 'advanced', '高级' } }\n"
                "  if rawget(_G, 'ProjectWZMLastCrash') and not lab.crashSeen then\n"
                "    TABS[#TABS + 1] = { 'log', '日志' }\n"
                "  end")
    if old_tabs not in page:
        die('page TABS anchor not found')
    page = page.replace(old_tabs,
                        "  -- 崩溃日志已经独立成窗口（大厅横幅进），这里只留三个页签\n"
                        "  local TABS = { { 'match', '对局' }, { 'graphics', '画质' }, { 'advanced', '高级' } }", 1)
    old_containers = ("  for _, t in ipairs(TABS) do\n"
                      "    local c = fullscreen()\n"
                      "    c.id = 'tabpage_' .. t[1]\n"
                      "    menu:addElement(c)\n"
                      "    containers[t[1]] = c\n"
                      "  end")
    if old_containers not in page:
        die('page containers anchor not found')
    page = page.replace(old_containers, old_containers + "\n"
                        "  -- 日志段代码还在，但页签已经挪到独立窗口；这里留一个不显示的容器\n"
                        "  do\n"
                        "    local c = fullscreen()\n"
                        "    c.id = 'tabpage_log'\n"
                        "    menu:addElement(c)\n"
                        "    containers.log = c\n"
                        "  end", 1)

    # ---------------- 7. 页面：返回大厅仍走 4.1b 的 LoadFile 路径 ------------------------
    if PAGE_CLOSE_OLD not in page:
        die('page close block not found')
    page = page.replace(PAGE_CLOSE_OLD, PAGE_CLOSE_NEW, 1)
    # 独立崩溃窗口：追加 buildCrash，并把它接在模块返回之前
    if 'M.build = build\nreturn M' not in page:
        die('page module tail not found')
    page = page.replace('M.build = build\nreturn M',
                        'M.build = build\n' + CRASH_PAGE_LUA + 'return M', 1)

    # ---------------- 8. JS：换桥 ------------------------------------------
    js = js.replace("const LAB_VER='4.1b';", "const LAB_VER='4.2';", 1)
    if "LAB_VER='4.2'" not in js:
        die('version anchor missing')

    js = js.replace(PAGE_COMMENT_OLD, PAGE_COMMENT_NEW, 1)

    old_write = ("const LAB_PAGE_PATH=dir+'lab_modeselect.lua';\n"
                 "function labWritePage(){\n"
                 " try{\n"
                 "  let cur=null;\n"
                 "  try{cur=File.readAllText(LAB_PAGE_PATH);}catch(_){}\n"
                 "  if(cur!==LAB_PAGE_LUA){const f=new File(LAB_PAGE_PATH,'w');f.write(LAB_PAGE_LUA);f.close();}\n"
                 " }catch(_){}\n"
                 "}\n")
    if old_write not in js:
        die('page writer not found')
    js = js.replace(old_write,
                    "/* 4.2: 页面源码不再落盘。它随引导体一次性进 VM（ProjectWZMPageSource），\n"
                    "   启动路径上完全不碰 /sdcard —— 那里同步读写会 FUSE 阻塞主线程（ANR/SIGABRT）。 */\n", 1)
    if 'setTimeout(labWritePage,1500);\n' not in js:
        die('page write timer missing')
    js = js.replace('setTimeout(labWritePage,1500);\n', '', 1)

    b_start = js.index('Interceptor.attach(b.add(0x47ded18),{onEnter(a){')
    b_tail = js.index('globalThis.labNext=Date.now()+800;}}', b_start)
    b_end = js.index('}});', b_tail) + len('}});')
    js = js[:b_start] + NEW_BRIDGE + js[b_end:]

    d_start = js.index('function labTickDelay(r){')
    d_end = js.index('}', js.index("return 800;", d_start)) + 1
    js = js[:d_start] + TAIL_DELAY + js[d_end:]

    ins = "   return DSHA_LUA+(labExtraLua?'\\n'+labExtraLua:'')+'\\n';\n  }"
    if ins not in js:
        die('labDshaBuiltin anchor missing')
    js = js.replace(ins, ins + '\n' + BOOT_SOURCE, 1)

    status_anchor = "    try{out.settings=!!globalThis.labSettingsLua;}catch(_){}"
    if status_anchor not in js:
        die('labStatus anchor missing')
    js = js.replace(status_anchor, status_anchor +
                   "\n   try{out.push=globalThis.labPush||null;out.booted=!!globalThis.labBooted;"
                   "out.bootBytes=globalThis.labBootBytes||0;}catch(_){}", 1)

    log_anchor = " labLog.buf.push(line);\n"
    if log_anchor not in js:
        die('log anchor missing')
    js = js.replace(log_anchor,
                    " try{if(/boot|ready|error|fail|crash|skip|unavailable|probe|armed/i.test(event))labAlog(event,line.slice(0,300));}catch(_){}\n"
                    + log_anchor, 1)
    alog = ("const LAB_ALOG=(function(){for(const m of ['liblog.so','libc.so']){try{const p=Process.getModuleByName(m)"
            ".getExportByName('__android_log_write');if(p)return new NativeFunction(p,'int',['int','pointer','pointer']);}catch(_){}}return null;})();\n"
            "function labAlog(tag,msg){if(!LAB_ALOG)return;try{LAB_ALOG(4,Memory.allocUtf8String('WZMLab'),"
            "Memory.allocUtf8String(String(msg).replace(/\\s+$/,'')));}catch(_){}}\n")
    if "const LAB_LOG=dir+'lab310.jsonl'" not in js:
        die('LAB_LOG anchor missing')
    js = js.replace("const LAB_LOG=dir+'lab310.jsonl'", alog + "const LAB_LOG=dir+'lab310.jsonl'", 1)

    # ---------------- 8a0. 帧率探针：数 eglSwapBuffers ----------------
    mem_anchor = "try{setInterval(function(){log('mem',{rss:labRss(),thr:labThreads()});},60000);}catch(_){}"
    if mem_anchor not in js:
        die('mem heartbeat anchor missing')
    js = js.replace(mem_anchor, mem_anchor + r'''
/* 帧率探针：直接数 eglSwapBuffers，比 dumpsys SurfaceFlinger 可靠（不依赖 layer 名），
   也不动渲染路径。5 秒一个窗口，60 秒记一条 fps。 */
/* 帧耗时探针。
   坑：游戏走 Vulkan 的**派发表**调用 present，直接挂 libvulkan 导出的
   vkQueuePresentKHR / vkQueueSubmit 一次都收不到（实测 0 次）。
   正确做法：挂 vkGet[Instance|Device]ProcAddr，拿它返回的真实函数指针再挂。 */
globalThis.labFT={n:0,ring:[],last:0,fps:0,avg:0,p95:0,maxft:0,jank:0,hung:false};
globalThis.labFps=globalThis.labFT;
function labHookPresent(p,api){
 /* 坑一：vkGetInstanceProcAddr(instance=NULL,"vkQueuePresentKHR") 会返回 0，
    之前把 0 当成已挂上，后面真指针反而被 `||labFTPresent` 挡掉 → 一帧都收不到。
    所以：非空、落在某个模块的可执行段里、attach 成功，三条都满足才算挂上。 */
 if(!p)return false;
 try{ if(p.isNull())return false; }catch(_){return false;}
 if(globalThis.labFTPresent&&!globalThis.labFTPresent.isNull()&&globalThis.labFTPresent.equals(p))return true;
 if(!Process.findModuleByAddress(p))return false;
 try{
  if(globalThis.labFTListener){try{globalThis.labFTListener.detach();}catch(_){}}
  globalThis.labFTListener=Interceptor.attach(p,{onEnter(){
   try{const v=globalThis.labVrs;if(v){v.frame++;v.passes.clear();}}catch(_){}
   try{labGpuFrameEnd();}catch(_){}
   const t=Date.now(),f=globalThis.labFT;
   if(f.last){const d=t-f.last;if(d>0&&d<5000){f.ring.push(d);if(f.ring.length>180)f.ring.shift();}}
   f.last=t;f.n++;
  }});
  globalThis.labFTPresent=p;
  log('fps-present-hooked',{api:api,addr:p.toString()});
  return true;
 }catch(e){log('fps-present-error',{api:api,e:String(e).slice(0,80)});return false;}
}
/* 诊断开关。默认关闭：这些钩子每帧要过 ~1000 次（draw 450 + bind 400 + pass 31 + dispatch 120），
   Interceptor 的进出开销是实打实的 CPU 成本。发布版必须关掉，只留 present（每帧 1 次）。*/
globalThis.labDiag=false;
globalThis.labDraw={total:0};
/* 渲染通道回溯采样：定位引擎里「谁在开 render pass」。
   拿到调用者地址 → 映射到 functions_310.csv → 再用 Ghidra 反编译那个函数。
   Adreno 是 TBDR，每个 pass 结束都要写回 tile buffer，pass 数是第一优化对象。 */
globalThis.labRP={n:0,samples:{}};
function labHookRenderPass(p){
 /* VRS 需要每个 pass 设一次着色率，所以 diag 关掉时这个钩子仍要挂着 */
 if(!globalThis.labDiag&&!(globalThis.labVrs&&globalThis.labVrs.on))return false;
 if(!p)return false;
 try{if(p.isNull())return false;}catch(_){return false;}
 /* 引擎真正调用的是驱动直取的指针（0x733...），不是 loader 的跳板；
    只挂第一次见到的那个指针会一次都收不到。所以每个不同指针都要挂。 */
 if(!labNewPtr('beginpass',p))return true;
 globalThis.labRPHooked=true;
 try{
  Interceptor.attach(p,{onEnter(a){
   labVrsApply(a[0]);
   try{if(globalThis.labGpu.enabled){labGpuFrameStart(a[0]);labGpuWriteTs(a[0],0x10000);}}catch(_){}
   if(!globalThis.labDiag)return;
   const s=globalThis.labRP;s.n++;
   if(s.n%8)return;
   try{
    const bt=Thread.backtrace(this.context,Backtracer.FUZZY);
    for(let i=0;i<bt.length&&i<6;i++){const k=bt[i].toString();s.samples[k]=(s.samples[k]||0)+1;}
   }catch(_){}
  }});
  log('rp-sampler-on',{});
  return true;
 }catch(e){log('rp-sampler-err',{e:String(e).slice(0,60)});return false;}
}
/* ---- 设备能力探测：VRS（可变着色率）与扩展列表 ----
   延迟管线的 fragment 开销可以靠 VRS 直接砍，但要先确认驱动支持且引擎建了扩展。
   VkDeviceCreateInfo: +48 enabledExtensionCount, +56 ppEnabledExtensionNames
   VkExtensionProperties: 260 字节（char[256] + uint32）*/
globalThis.labVk={devExts:[],supported:[],probed:false};
/* ---- VRS：可变着色率 ----
   延迟管线里 fragment 着色（G-buffer 写 + 光照）是 GPU 的大头。VRS 让相邻像素共享
   一次着色（2x2 = 1/4 次），画面中心仍可按需满率。这条不碰 shader、不碰混淆代码，
   只在命令缓冲层面改状态，属于驱动级优化。
   - vkEnumerateDeviceExtensionProperties 走 vkGetInstanceProcAddr，只能从 gdpa 拿指针
   - 引擎没建这个扩展时，在 vkCreateDevice 的 pCreateInfo 里补上（驱动支持才补）*/
globalThis.labVrs={supported:false,enabled:false,applied:0,on:true,req:false,
 limit:26,frame:0,passes:new Map(),extCoarse:null,extFine:null,comb:null};
/* 预分配参数结构：每帧要调 30 次左右，不能在回调里 alloc（GC 抖动会反噬帧时间）*/
function labVrsInitBuffers(){
 const s=globalThis.labVrs;
 if(s.extCoarse)return;
 s.extCoarse=Memory.alloc(8);s.extCoarse.writeS32(0,2);s.extCoarse.writeS32(4,2);
 s.extFine=Memory.alloc(8);s.extFine.writeS32(0,1);s.extFine.writeS32(4,1);
 s.comb=Memory.alloc(8);s.comb.writeS32(0,0);s.comb.writeS32(4,0);
}
globalThis.labPtrSet={};
function labNewPtr(tag,p){
 try{
  if(!p||p.isNull())return false;
  const k=tag+':'+p.toString();
  if(globalThis.labPtrSet[k])return false;
  globalThis.labPtrSet[k]=1;
  return true;
 }catch(_){return false;}
}
function labHookEnumExt(p){
 if(!labNewPtr('enum',p))return;
 try{
  Interceptor.attach(p,{onEnter(a){
   try{
    const arrPtr=a[3];
    if(!arrPtr||arrPtr.isNull())return;
    const n=a[2].readU32();
    const out=[];
    for(let i=0;i<n&&i<400;i++){
     try{
      const np=arrPtr.add(i*260).readPointer();
      if(np.isNull())continue;
      const s=np.readUtf8String();
      if(s)out.push(s);
     }catch(_){}
    }
    if(!out.length)return;
    globalThis.labVk.supported=out;
    const vrs=out.indexOf('VK_KHR_fragment_shading_rate')>=0;
    globalThis.labVrs.supported=vrs;
    log('vk-supported',{n:out.length,vrs:vrs});
   }catch(_){}
  }});
 }catch(_){}
}
function labHookCreateDevice(p){
 if(!labNewPtr('dev',p))return;
 try{
  Interceptor.attach(p,{onEnter(a){
   try{
    const ci=a[1];
    const offN=ci.add(48), offArr=ci.add(56);
    const n=offN.readU32();
    const arr=offArr.readPointer();
    const out=[];
    for(let i=0;i<n&&i<128;i++){try{out.push(arr.add(i*8).readPointer().readUtf8String());}catch(_){}}
    globalThis.labVk.devExts=out;
    log('vk-device-exts',{n:n,vrs:out.indexOf('VK_KHR_fragment_shading_rate')>=0});
    /* 驱动支持但引擎没开 → 补进去 */
    if(globalThis.labVrs.supported&&out.indexOf('VK_KHR_fragment_shading_rate')<0){
     const name='VK_KHR_fragment_shading_rate';
     const str=Memory.allocUtf8String(name);
     const na=Memory.alloc((n+1)*8);
     for(let i=0;i<n;i++)na.add(i*8).writePointer(arr.add(i*8).readPointer());
     na.add(n*8).writePointer(str);
     offN.writeU32(n+1);
     offArr.writePointer(na);
     globalThis.labVrs.enabled=true;
     log('vk-vrs-injected',{});
    }else if(out.indexOf('VK_KHR_fragment_shading_rate')>=0){
     globalThis.labVrs.enabled=true;
    }
   }catch(e){log('vk-device-err',{e:String(e).slice(0,60)});}
  },onLeave(rv){
   try{
    if(rv&&!rv.isNull()){globalThis.labVkDevice=rv;labFetchVrsPtr(rv);}
   }catch(_){}
  }});
 }catch(_){}
}
function labFetchVrsPtr(device){
 try{
  const m=Process.getModuleByName('libvulkan.so');
  const gdpa=m.getExportByName('vkGetDeviceProcAddr');
  const fn=new NativeFunction(gdpa,'pointer',['pointer','pointer']);
  const p=fn(device,Memory.allocUtf8String('vkCmdSetFragmentShadingRateKHR'));
  if(p&&!p.isNull()){globalThis.labVrs.setPtr=p;log('vk-vrs-ptr',{p:p.toString()});}
  else log('vk-vrs-noptr',{});
 }catch(e){log('vk-vrs-err',{e:String(e).slice(0,70)});}
}
/* ---- 每个 render pass 的 GPU 耗时（时间戳查询）----
   这是唯一能真正定位「哪个 pass 贵」的办法：Adreno 不支持 VRS，
   也没有别的手段从外部测 pass 级 GPU 时间。默认关闭，只在诊断时开。
   时间戳必须在 render pass 之外写：begin 之前、end 之后各写一个。 */
globalThis.labGpu={enabled:false,pool:null,pools:[null,null],cur:0,maxTs:96,idx:0,active:false,
 idxByPool:[0,0],frames:0,sum:[],cnt:[],p:{},pending:0,lastRc:0};
function labGpuPtrs(){
 const g=globalThis.labGpu;
 /* ptr(0) 在 JS 里是真值，只判真假会把「没取到」当成「取到了」，后面永远不再解析。 */
 function okp(x){return x&&!x.isNull();}
 if(!okp(g.pCreate)||!okp(g.pReset)||!okp(g.pTs)||!okp(g.pGet))return false;
 return true;
}
function labGpuResolve(){
 /* 引擎自己从不取这几个函数（它不用 query pool），所以只能我们自己向 device 要指针。 */
 const g=globalThis.labGpu,dev=globalThis.labVkDevice;
 if(!dev)return false;
 try{
  const m=Process.getModuleByName('libvulkan.so');
  const gd=m.getExportByName('vkGetDeviceProcAddr');
  const fn=new NativeFunction(gd,'pointer',['pointer','pointer']);
  const map=[['pCreate','vkCreateQueryPool'],['pReset','vkCmdResetQueryPool'],['pTs','vkCmdWriteTimestamp'],['pGet','vkGetQueryPoolResults']];
  for(let i=0;i<map.length;i++){
   const k=map[i][0];
   if(g[k]&&!g[k].isNull())continue;
   try{
    const p=fn(dev,Memory.allocUtf8String(map[i][1]));
    if(p&&!p.isNull())g[k]=p;
   }catch(_){}
  }
  return !!(g.pCreate&&!g.pCreate.isNull()&&g.pTs&&!g.pTs.isNull());
 }catch(_){return false;}
}
function labGpuInit(){
 const g=globalThis.labGpu;
 if(g.pool)return true;
 if(!globalThis.labVkDevice)return false;
 if(!labGpuPtrs()&&!labGpuResolve()){if(!g.warned){g.warned=1;log('gpuprof-no-ptr',{});}return false;}
 try{
  const qi=Memory.alloc(40);
  /* VK_STRUCTURE_TYPE_QUERY_POOL_CREATE_INFO = 10（不是 18，18 是 PIPELINE_VERTEX_INPUT_STATE）*/
  qi.writeS32(0,10);qi.add(4).writeS32(0);
  qi.add(8).writePointer(ptr(0));
  qi.add(16).writeU32(0);
  qi.add(20).writeS32(2);
  qi.add(24).writeU32(g.maxTs);
  qi.add(28).writeU32(0);
  const out=Memory.alloc(16);
  const fn=new NativeFunction(g.pCreate,'int',['pointer','pointer','pointer','pointer']);
  /* 两个 pool 交替用：读上一帧的时候，这一帧还能继续记录，不必等待。 */
  const rc=fn(globalThis.labVkDevice,qi,ptr(0),out);
  if(rc!==0){log('gpuprof-create-fail',{rc:rc});return false;}
  g.pools[0]=out.readPointer();
  out.writePointer(ptr(0));
  const rc2=fn(globalThis.labVkDevice,qi,ptr(0),out);
  if(rc2!==0){log('gpuprof-create-fail2',{rc:rc2});return false;}
  g.pools[1]=out.readPointer();
  g.pool=g.pools[0];
  g.sum=new Array(g.maxTs).fill(0);
  g.cnt=new Array(g.maxTs).fill(0);
  log('gpuprof-ready',{pool:g.pool.toString()});
  return true;
 }catch(e){log('gpuprof-init-err',{e:String(e).slice(0,60)});return false;}
}
function labGpuFrameStart(cmd){
 const g=globalThis.labGpu;
 if(!g.enabled)return;
 if(g.active)return;
 if(!g.pool&&!labGpuInit())return;
 try{
  g.cur=1-g.cur;
  g.pool=g.pools[g.cur];
  const fn=new NativeFunction(g.pReset,'void',['pointer','pointer','uint','uint']);
  fn(cmd,g.pool,0,g.maxTs);
  g.idx=0;g.active=true;
  labGpuWriteTs(cmd,0x10000);
 }catch(_){}
}
function labGpuFrameEnd(){
 const g=globalThis.labGpu;
 if(!g.enabled||!g.pool||!g.active)return;
 g.active=false;
 /* 读「另一个」pool：它对应上一帧，GPU 肯定已经跑完，读它不需要等待，
    也不会和当前帧正在记录的 pool 打架。 */
 const other=1-g.cur;
 const n=g.idxByPool[other];
 if(n<3)return;
 try{
  /* WITH_AVAILABILITY(4)：每个查询返回 {结果, 可用标志} 两个 64 位值。
     不加这个标志，驱动可能直接阻塞渲染线程等结果 —— 实测会把整个游戏卡死。*/
  const buf=Memory.alloc(n*16+64);
  const fn=new NativeFunction(g.pGet,'int',['pointer','pointer','uint','uint','pointer','pointer','ulong','uint']);
  const rc=fn(globalThis.labVkDevice,g.pools[other],0,n,n*16,buf,16,2|4);
  if(rc!==0){g.lastRc=rc;return;}
  const ts=[];
  for(let i=0;i<n;i++){
   const avail=buf.add(i*16+8).readU64().valueOf();
   if(!avail){g.lastRc=99;return;}
   ts.push(buf.add(i*16).readU64().valueOf());
  }
  const per=[];
  for(let i=1;i<n;i++){
   const d=ts[i]-ts[i-1];
   if(d<0||d>2e9)continue;
   const idx=i-1;
   g.sum[idx]+=d;g.cnt[idx]++;
   per.push(d/1e6);
  }
  g.frames++;
  g.lastRc=0;
  if(g.frames===1||g.frames%30===0){
   const out=[];
   for(let i=0;i<g.maxTs;i++)if(g.cnt[i]>0)out.push({i:i,ms:+(g.sum[i]/g.cnt[i]/1e6).toFixed(2),n:g.cnt[i]});
   g.p=out;
  }
 }catch(_){}
}
function labGpuWriteTs(cmd,stage){
 const g=globalThis.labGpu;
 if(!g.enabled||!g.pool||g.idx>=g.maxTs)return;
 try{
  const fn=new NativeFunction(g.pTs,'void',['pointer','int','pointer','int']);
  fn(cmd,stage,g.pool,g.idx);
  g.idx++;
  g.idxByPool[g.cur]=g.idx;
 }catch(_){}
}
function labVrsApply(cmd){
 const s=globalThis.labVrs;
 if(!s.setPtr||!cmd)return;
 /* 每个命令缓冲记录「本帧第几个 pass」。UI/后处理通常在最后几个 pass，
   那里必须回到 1x1，否则文字和 HUD 会糊。*/
 let idx=0;
 try{const k=cmd.toString();idx=s.passes.get(k)||0;s.passes.set(k,idx+1);}catch(_){return;}
 if(!s.on)return;
 try{
  labVrsInitBuffers();
  const ext=idx<s.limit?s.extCoarse:s.extFine;
  new NativeFunction(s.setPtr,'void',['pointer','pointer','pointer'])(cmd,ext,s.comb);
  s.applied++;
 }catch(_){}
}
function labHookEndPass(p){
 if(!labNewPtr('endpass',p))return;
 try{
  Interceptor.attach(p,{onEnter(a){
   try{if(globalThis.labGpu.enabled)labGpuWriteTs(a[0],0x10000);}catch(_){}
  }});
 }catch(_){}
}
function labProbeVk(){
 let m=null;try{m=Process.getModuleByName('libvulkan.so');}catch(_){return false;}
 if(!m)return false;
 /* 直接挂导出符号。引擎多半是 dlsym 拿 vkCreateDevice，不经 vkGetInstanceProcAddr，
    只挂 gdpa 会漏（实测 gdpa 里一次都没看到 vkCreateDevice）。 */
 if(!globalThis.labExportHooked){
  globalThis.labExportHooked=true;
  try{labHookCreateDevice(m.getExportByName('vkCreateDevice'));}catch(_){}
  try{labHookEnumExt(m.getExportByName('vkEnumerateDeviceExtensionProperties'));}catch(_){}
  log('vk-export-hooked',{});
 }
 if(globalThis.labProbeDev)return true;
 try{
  const p=m.getExportByName('vkCreateDevice');
  Interceptor.attach(p,{onEnter(a){
   try{
    const ci=a[1];
    const n=ci.add(48).readU32();
    const arr=ci.add(56).readPointer();
    const out=[];
    for(let i=0;i<n&&i<64;i++){try{out.push(arr.add(i*8).readPointer().readUtf8String());}catch(_){}}
    globalThis.labVk.devExts=out;
    log('vk-device-exts',{n:out.length,vrs:out.indexOf('VK_KHR_fragment_shading_rate')>=0});
   }catch(_){}
  }});
  const q=m.getExportByName('vkEnumerateDeviceExtensionProperties');
  Interceptor.attach(q,{onEnter(a){
   try{
    const arrPtr=a[3];
    if(!arrPtr||arrPtr.isNull())return;
    const n=a[2].readU32();
    const out=[];
    for(let i=0;i<n&&i<300;i++){
     try{
      const np=arrPtr.add(i*260).readPointer();
      if(np.isNull())continue;
      out.push(np.readUtf8String());
     }catch(_){}
    }
    if(out.length){globalThis.labVk.supported=out;log('vk-supported',{n:out.length,vrs:out.indexOf('VK_KHR_fragment_shading_rate')>=0});}
   }catch(_){}
  }});
  globalThis.labProbeDev=true;
  return true;
 }catch(e){return false;}
}
/* ---- 管线重复绑定统计（不改行为，只测量）----
   实测每帧 ~400 次 bindPipeline 对 ~450 次 draw，若连续重复率高，
   就有很大的 CPU 侧命令录制浪费；先量化再决定要不要拦截。 */
globalThis.labBind={total:0,dup:0};
function labHookBindPipe(p){
 if(!globalThis.labDiag)return false;
 if(!p||p.isNull())return false;
 if(globalThis.labBindHooked)return true;
 globalThis.labBindHooked=true;
 try{
  const m=new Map();
  Interceptor.attach(p,{onEnter(a){
   const d=globalThis.labBind;d.total++;
   try{
    const cmd=a[0].toString(),key=a[1].toString()+':'+a[2].toInt32();
    if(m.get(cmd)===key)d.dup++;else m.set(cmd,key);
   }catch(_){}
  }});
  return true;
 }catch(e){return false;}
}
function labCountHook(name,p){
 if(!globalThis.labDiag)return false;
 if(!p)return false;
 try{if(p.isNull())return false;}catch(_){return false;}
 if(globalThis.labDraw['h_'+name])return true;
 try{
  Interceptor.attach(p,{onEnter(){const d=globalThis.labDraw;d[name]=(d[name]||0)+1;d.total++;}});
  globalThis.labDraw['h_'+name]=1;
  globalThis.labDraw[name]=0;
  log('vkc-hooked',{fn:name});
  return true;
 }catch(e){return false;}
}
function labTryVulkan(){
 let m=null;
 try{m=Process.getModuleByName('libvulkan.so');}catch(_){return false;}
 if(!m)return false;
 for(const nm of ['vkGetDeviceProcAddr','vkGetInstanceProcAddr']){
  const flag='labGdpa_'+nm;
  if(globalThis[flag])continue;
  try{
   const p=m.getExportByName(nm);
   if(!p)continue;
   globalThis[flag]=true;
   Interceptor.attach(p,{
    onEnter(a){
     this.nm=null;try{this.nm=a[1].readUtf8String();}catch(_){}
     /* 设备创建在我们加载之前就完成了（vkCreateDevice 的 export 钩子一次没响），
        所以只能从 vkGetDeviceProcAddr 的第一个参数捡 VkDevice。 */
     try{
      /* 只有 vkGetDeviceProcAddr 的 a[0] 是 VkDevice；vkGetInstanceProcAddr 的是 VkInstance，
         混用会拿 instance 当 device 传给 vkGetDeviceProcAddr → 直接崩。 */
      if(nm==='vkGetDeviceProcAddr'&&a[0]&&!a[0].isNull()&&a[1])globalThis.labVkDevice=a[0];
     }catch(_){}
    },
    onLeave(r){
     try{
      /* 设备句柄一出现就试着自己取 vkCmdSetFragmentShadingRateKHR；
         引擎虽然建了扩展但从不取这个命令（实测 applied 一直是 0）。 */
      if(!globalThis.labVrs.setPtr&&globalThis.labVkDevice){
       const t=Date.now();
       if(!globalThis.labVrsTried||t-globalThis.labVrsTried>400){globalThis.labVrsTried=t;labFetchVrsPtr(globalThis.labVkDevice);}
      }
      if(!this.nm)return;
      if(/PresentKHR|AcquireNextImage/.test(this.nm)){
       if(!labHookPresent(r,this.nm))log('fps-present-skip',{api:this.nm,rv:r?r.toString():'null'});
       return;
      }
      /* 渲染帧构成：数引擎真正下发的 Vulkan 命令（走派发表，只能靠 gdpa 拿真指针）。 */
      if(this.nm==='vkEnumerateDeviceExtensionProperties'){labHookEnumExt(r);return;}
      if(this.nm==='vkCreateDevice'){labHookCreateDevice(r);return;}
      if(this.nm==='vkCmdSetFragmentShadingRateKHR'){if(r&&!r.isNull())globalThis.labVrs.setPtr=r;log('vk-vrs-ptr',{rv:r?r.toString():'null'});return;}
      if(this.nm==='vkCmdEndRenderPass'){labHookEndPass(r);return;}
      if(this.nm==='vkCreateQueryPool'||this.nm==='vkCmdResetQueryPool'||this.nm==='vkCmdWriteTimestamp'||this.nm==='vkGetQueryPoolResults'){
       /* gdpa 可能返回 0（驱动不支持/名字不同）。ptr(0) 在 JS 里是真值，必须先判空，
          否则后面 new NativeFunction(0) 直接 access violation。*/
       if(r&&!r.isNull()){
        const g=globalThis.labGpu;
        if(this.nm==='vkCreateQueryPool')g.pCreate=r;
        else if(this.nm==='vkCmdResetQueryPool')g.pReset=r;
        else if(this.nm==='vkCmdWriteTimestamp')g.pTs=r;
        else g.pGet=r;
        log('gpuprof-ptr',{fn:this.nm,addr:r.toString()});
       }else log('gpuprof-ptr-null',{fn:this.nm});
       return;
      }
      if(this.nm==='vkCmdBindPipeline')labHookBindPipe(r);
      if(/^vkCmd(BeginRenderPass|NextSubpass)/.test(this.nm))labHookRenderPass(r);
      else if(/^vkCmd(Draw|DrawIndexed|DrawIndirect|BeginRenderPass|BindPipeline|Dispatch|CopyBufferToImage)/.test(this.nm))labCountHook(this.nm,r);
     }catch(_){}
    }
   });
   log('fps-gdpa-hooked',{fn:nm});
  }catch(_){}
 }
 return true;
}
try{
 labProbeVk();
 labTryVulkan();
 let labFpTries=0;
 const labFpT=setInterval(function(){
  labFpTries++;
  if(globalThis.labFTPresent||labFpTries>60){clearInterval(labFpT);return;}
  const had=globalThis.labGdpa_vkGetDeviceProcAddr;
  labTryVulkan();
  if(!had&&globalThis.labGdpa_vkGetDeviceProcAddr)log('fps-vulkan-late',{try:labFpTries});
 },1000);
}catch(_){}
try{setInterval(function(){
 const f=globalThis.labFT;
 if(f.ring.length<3)return;
 const a=f.ring.slice().sort((x,y)=>x-y);
 const n=a.length;
 const avg=a.reduce((x,y)=>x+y,0)/n;
 f.avg=Math.round(avg);
 f.p95=a[Math.min(n-1,Math.floor(n*0.95))];
 f.maxft=a[n-1];
 f.fps=Math.round(1000/avg);
 f.jank=a.filter(d=>d>33.4).length;
},5000);}catch(_){}
try{setInterval(function(){
 const f=globalThis.labFps,now=Date.now(),dt=now-f.t0;
 if(dt<=0)return;
 const fps=Math.round(f.n*1000/dt);
 f.n=0;f.t0=now;
 if(fps>0){f.last=fps;f.hist.push(fps);if(f.hist.length>30)f.hist.shift();}
},5000);}catch(_){}
try{setInterval(function(){
 const f=globalThis.labFT;
 if(!f||!f.n)return;
 log('frametime',{fps:f.fps,avg:f.avg,p95:f.p95,max:f.maxft,jank:f.jank,n:f.n,hung:!!globalThis.labFTPresent});
},60000);}catch(_){}''', 1)

    # ---------------- 8a. 配装持久化：还原顺序 + 计数 + status 字段 ----------
    NEW_RESTORE = r'''  /* 还原顺序按 path 深度升序（父节点先、叶子后）。以前按写入顺序还原，
     父节点的一次 set 会把先还原好的叶子冲掉 —— 这是「配装不对」的来源之一。 */
  const restoreOrder=()=>Array.from(records.values()).sort((a,b)=>a.path.length-b.path.length);
  const refreshRestore=()=>{globalThis.labSavedEquipmentLua='if not rawget(_G,"ProjectWZMSavedEquipment") then rawset(_G,"ProjectWZMSavedEquipment",'+lua(restoreOrder())+') end\n';};
  globalThis.labEquipmentCount=()=>records.size;'''
    ra = js.index('const refreshRestore=()=>{')
    re_ = js.index('\n', ra)
    js = js[:ra] + NEW_RESTORE + js[re_:]
    st = js.index('    try{out.settings=!!globalThis.labSettingsLua;}catch(_){}')
    eol = js.index('\n', st)
    js = js[:eol] + '\n   try{out.equipment=globalThis.labEquipmentCount?globalThis.labEquipmentCount():null;}catch(_){}' + js[eol:]
    eol2 = js.index('\n', js.index('try{out.equipment='))
    js = js[:eol2] + "\n   try{const f=globalThis.labFT;out.fps=f?f.fps:null;out.ft=f?{avg:f.avg,p95:f.p95,max:f.maxft,jank:f.jank,frames:f.n}:null;out.presentHooked=!!globalThis.labFTPresent;}catch(_){}" + js[eol2:]
    eol9 = js.index('\n', js.index('out.presentHooked'))
    js = js[:eol9] + '\n   try{out.draw=globalThis.labDraw||null;}catch(_){}' + js[eol9:]
    eol10 = js.index('\n', js.index('out.draw=globalThis.labDraw'))
    js = js[:eol10] + '\n   try{out.vk=globalThis.labVk||null;out.bind=globalThis.labBind||null;out.vrs=globalThis.labVrs?{supported:labVrs.supported,enabled:labVrs.enabled,applied:labVrs.applied,on:labVrs.on}:null;out.gpu=globalThis.labGpu?{enabled:labGpu.enabled,frames:labGpu.frames,pool:!!labGpu.pool,p:labGpu.p}:null;}catch(_){}' + js[eol10:]

    # ---------------- 8b. 回填页面源码（4.1 的 LAB_PAGE_LUA 是 d41 的旧页面）----
    pi, pj = lua_literal_span(js, 'const LAB_PAGE_LUA="')
    page_key = 'const LAB_PAGE_LUA="'
    js = js[:pi + len(page_key)] + json.dumps(page, ensure_ascii=False)[1:-1] + js[pj:]
    if 'M.buildCrash' not in js:
        die('page source not embedded')
    if 'tabpage_log' not in js:
        die('page tab change missing after embed')

    # ---------------- 8d. Android 10 兼容：关掉 attachThreadObserver ----------------
    old_obs = ("  function observe() {\n"
               "    if (typeof Process.attachThreadObserver !== 'function') return false;")
    if old_obs not in js:
        die('observe anchor missing')
    js = js.replace(old_obs,
        "  function sdkInt() {\n"
        "    /* Android 10 及以下调用 Process.attachThreadObserver 会去读只执行(X-only)代码页，\n"
        "       直接 SIGSEGV（实测 vivo V1962A / Android 10 必崩，且没有 JS 层异常可捕获）。\n"
        "       这类机器退回 /proc/self/task 定时扫描（scan() 本来就有这条路径）。 */\n"
        "    try {\n"
        "      var pp = Process.getModuleByName('libc.so').getExportByName('__system_property_get');\n"
        "      var ppf = new NativeFunction(pp, 'int', ['pointer', 'pointer']);\n"
        "      var pb = Memory.alloc(16);\n"
        "      if (ppf(Memory.allocUtf8String('ro.build.version.sdk'), pb) > 0) return parseInt(pb.readCString(), 10) || 0;\n"
        "    } catch (e) {}\n"
        "    return 0;\n"
        "  }\n"
        "  function observe() {\n"
        "    if (typeof Process.attachThreadObserver !== 'function') return false;\n"
        "    var sd = sdkInt();\n"
        "    if (sd > 0 && sd < 30) { S.observer = null; return false; }", 1)

    # ---------------- 8c. 开局全链路改成 tick/pump 驱动（menu:Wait 在本构建里会静默丢）----
    # B) start() 里 hosting→create 不再用菜单计时器
    old_h = ' menu:Wait(1200).onComplete=function() state.phase="create" end'
    if old_h not in lua:
        die('hosting wait missing')
    lua = lua.replace(old_h, ' state.phase="hosting"\n state.hostT=0', 1)
    # C) "start" 分支：规则内联执行，不再包在 menu:Wait(250) 里
    old_c1 = (' elseif state.phase=="start" then\n'
              '  state.phase="loading"\n'
              '  menu:Wait(250).onComplete=function()\n')
    if old_c1 not in lua:
        die('start branch missing')
    lua = lua.replace(old_c1,
                      ' elseif state.phase=="start" then\n'
                      '  state.phase="arming"\n'
                      '  state.armT=0\n', 1)
    old_c2 = ('   -- Let the host publish the newly enabled recipe before starting the map.\n'
              '   menu:Wait(1500).onComplete=function() MP_COMMON.StartPrivateMatch(0) end\n'
              '  end\n'
              '  return "local-play:match-start-queued"')
    if old_c2 not in lua:
        die('start tail missing')
    lua = lua.replace(old_c2,
                      '  -- 真正起图放到 __labPump（桥接上下文），见 startPending。\n'
                      '  return "local-play:rules-applied"', 1)
    # A) tick 里推进 hosting / arming
    anchor = "  local dsha=rawget(_G,'__labDsha')"
    if anchor not in lua:
        die('tick dsha anchor missing')
    lua = lua.replace(anchor,
                      '  -- 开局阶段推进（都在 tick 内，tick 由桥接的 pump 驱动）\n'
                      '  local ms=rawget(_G,\'ProjectWZMMatchStart\')\n'
                      '  if type(ms)==\'table\' then\n'
                      '   if ms.phase==\'hosting\' then\n'
                      '    ms.hostT=(ms.hostT or 0)+1\n'
                      '    if ms.hostT>=2 then ms.phase=\'create\' end\n'
                      '   elseif ms.phase==\'arming\' then\n'
                      '    ms.armT=(ms.armT or 0)+1\n'
                      '    if ms.armT>=3 then ms.phase=\'startPending\' end\n'
                      '   end\n'
                      '  end\n' + anchor, 1)
    # D) pump 里真正起图
    old_d = ' local mt=rawget(_G,\'ProjectWZMMatchTick\')'
    if old_d not in lua:
        die('pump matchtick anchor missing')
    lua = lua.replace(old_d,
                      ' local ms0=rawget(_G,\'ProjectWZMMatchStart\')\n'
                      ' if type(ms0)==\'table\' and ms0.phase==\'startPending\' then\n'
                      '  ms0.phase=\'loading\'\n'
                      '  local ok,err=pcall(MP_COMMON.StartPrivateMatch,0)\n'
                      '  return \'local-play:started:\'..tostring(ok)..\':\'..tostring(err)\n'
                      ' end\n'
                      + old_d, 1)

    # ---------------- 8d. 人机分配：我方固定「特别小组」，人数 = teamSize-1 ----------------
    old_bots = ('    -- Native allocation: Friendly maps to team 2, Enemy to team 1.\n'
                '    -- The local host spawns on team 1: five bots + host versus six bots.\n'
                '    local bn=tonumber(rawget(_G,"ProjectWZMLabBots")) or 0\n'
                '    if bn<1 then bn=tonumber(state.teamSize) or 6 end\n'
                '    if bn<1 then bn=1 elseif bn>15 then bn=15 end\n'
                '    n(Lobby,"e91bda4a0c29fab")(Lobby.BotTeams.FFA,0)\n'
                '    n(Lobby,"e91bda4a0c29fab")(Lobby.BotTeams.Friendly,bn)\n'
                '    n(Lobby,"e91bda4a0c29fab")(Lobby.BotTeams.Enemy,bn>1 and bn-1 or 0)\n')
    if old_bots not in lua:
        die('bot allocation anchor not found')
    lua = lua.replace(old_bots,
                      '    -- 4.3: 主机固定在我方「特别小组」（BotTeams.Friendly），我方人机 = teamSize-1，\n'
                      '    -- 加上自己正好 teamSize；对面「战术核心」（BotTeams.Enemy）给满 teamSize。\n'
                      '    -- 旧写法是 Friendly 给满、Enemy 少一个，主机落在 Friendly 时就变成\n'
                      '    -- (teamSize+1) v (teamSize-1)，也就是玩家看到的 4v6 / 6v4 错位。\n'
                      '    local bn=tonumber(state.teamSize) or 6\n'
                      '    if bn<2 then bn=2 elseif bn>15 then bn=15 end\n'
                      '    n(Lobby,"e91bda4a0c29fab")(Lobby.BotTeams.FFA,0)\n'
                      '    n(Lobby,"e91bda4a0c29fab")(Lobby.BotTeams.Friendly,bn-1)\n'
                      '    n(Lobby,"e91bda4a0c29fab")(Lobby.BotTeams.Enemy,bn)\n', 1)

    # ---------------- 8e. 页面：去掉灰底/小字，返回挪到左上角（原生位置）----------------
    old_head = ("  -- ---------------------------------------------------------------- 骨架\n"
                "  local bg = LUI.UIImage.new()\n"
                "  bg:SetAnchorsAndPosition(0, 0, 0, 0, 0, 0, 0, 0)\n"
                "  bg:SetRGBFromInt(C_BG)\n"
                "  bg:SetAlpha(0.97)\n"
                "  menu:addElement(bg)\n"
                "\n"
                "  mkLabel(menu, '本地对局', -1080, -502, 520, 66, 46, C_ON, LUI.Alignment.Left)\n"
                "  mkLabel(menu, '选好模式 / 地图 / 人机后点「完成」，回到大厅点「开始游戏」',\n"
                "    -1080, -438, 1500, 40, 23, C_DIM, LUI.Alignment.Left)\n")
    if old_head not in page:
        die('page header anchor not found')
    new_head = ("  -- ---------------------------------------------------------------- 骨架\n"
                "  -- 4.3: 不再盖整块灰底。WZM 原生页就是「大厅 3D 场景 + 一层很淡的压暗」，\n"
                "  -- 所以这里只留 30% 黑色遮罩，背景直接用游戏默认大厅。\n"
                "  local bg = LUI.UIImage.new()\n"
                "  bg:SetAnchorsAndPosition(0, 0, 0, 0, 0, 0, 0, 0)\n"
                "  bg:SetRGBFromInt(0x000000)\n"
                "  bg:SetAlpha(0.55)\n"
                "  menu:addElement(bg)\n"
                "\n"
                "  -- 左上角返回：箭头用两根旋转色条拼出来（不依赖图标字体，任何机型都不会缺字），\n"
                "  -- 文字用 WZM 主字体，位置/配色和大厅原生返回一致。\n"
                "  -- 子元素坐标是相对按钮中心（不是屏幕），这里按中心 (-980,-490) 换算。\n"
                "  local backHit = LUI.UIButton.new()\n"
                "  backHit.id = 'LabBackTop'\n"
                "  backHit:SetAnchorsAndPosition(0.5, 0.5, 0.5, 0.5, px(-1100), px(-860), px(-530), px(-450))\n"
                "  local function backBar(y0, y1, rot)\n"
                "    local b = LUI.UIImage.new()\n"
                "    b:SetAnchorsAndPosition(0.5, 0.5, 0.5, 0.5, px(-118), px(-78), px(y0), px(y1))\n"
                "    b:SetRGBFromInt(C_ON)\n"
                "    pcall(function() b:SetZRotation(rot) end)\n"
                "    backHit:addElement(b)\n"
                "  end\n"
                "  backBar(-13, -7, -45)\n"
                "  backBar(7, 13, 45)\n"
                "  local backTxt = LUI.UIText.new()\n"
                "  backTxt:SetAnchorsAndPosition(0.5, 0.5, 0.5, 0.5, px(-66), px(80), px(-26), px(26))\n"
                "  backTxt:SetFont(FONTS.GetFont(FONTS.PrimaryBold.File))\n"
                "  backTxt:SetFontSize(px(32))\n"
                "  backTxt:SetAlignment(LUI.Alignment.Left)\n"
                "  backTxt:SetRGBFromInt(C_TXT)\n"
                "  backTxt:setText('返回')\n"
                "  backHit:addElement(backTxt)\n"
                "  menu:addElement(backHit)\n"
                "\n"
                "  mkLabel(menu, '本地对局', -860, -502, 520, 66, 46, C_ON, LUI.Alignment.Left)\n")
    page = page.replace(old_head, new_head, 1)

    old_back_btn = "  button(menu, 'back', '返回', 610, 392, 215, 88, closePage, 30)\n"
    if old_back_btn not in page:
        die('bottom back button anchor not found')
    page = page.replace(old_back_btn,
                        "  -- 4.3: 「返回」挪到左上角（原生位置），底部只留「完成」。\n"
                        "  pcall(function()\n"
                        "    backHit:registerEventHandler('button_action', function() closePage(); return true end)\n"
                        "    backHit:registerEventHandler('button_action_disable', function() closePage(); return true end)\n"
                        "  end)\n", 1)

    # ---------------- 8f. 页面改成「原生页当底」：mobilegmsmenu 自带返回+标题+背景 ----
    import re as _re
    NATIVE_BASE = (
        "  -- ---------------------------------------------------------------- 骨架\n"
        "  -- 4.3: 直接用引擎注册的原生页当底。mobilegmsmenu 自带「原生背景 + 返回按钮 + 标题」，\n"
        "  -- 这样既不会露出大厅 3D 角色，也不用自己画返回。\n"
        "  local okNative, navMenu = pcall(MenuBuilder.BuildRegisteredType, 'mobilegmsmenu', {})\n"
        "  if okNative and navMenu then menu = navMenu end\n"
        "  -- 不要改 id：原生返回按钮是靠自己 id 找菜单栈来关闭的，改了就点了没反应。\n"
        "\n"
        "  local function findById(root, id)\n"
        "    local function rec(e, d)\n"
        "      if d > 5 then return nil end\n"
        "      local c = nil\n"
        "      pcall(function() c = e:getFirstChild() end)\n"
        "      local n = 0\n"
        "      while c and n < 64 do\n"
        "        n = n + 1\n"
        "        local cid = nil\n"
        "        pcall(function() cid = c.id end)\n"
        "        if cid == id then return c end\n"
        "        local r = rec(c, d + 1)\n"
        "        if r then return r end\n"
        "        local nx = nil\n"
        "        pcall(function() nx = c:getNextSibling() end)\n"
        "        c = nx\n"
        "      end\n"
        "      return nil\n"
        "    end\n"
        "    return rec(root, 1)\n"
        "  end\n"
        "\n"
        "  -- 原生页里「模式选择」的内容全部移除，只留背景和头部\n"
        "  for _, nid in ipairs({ 'GameModeCardGrid', 'JoinWithCodeButton', 'MobileGMSSquadSizeGroup',\n"
        "                         'MobileGMSGameModeDescription', 'ConfirmButton', 'TabsPlaceholder',\n"
        "                         'GradientRight', 'GridFadeMask', 'MobileGenericHeader' }) do\n"
        "    local e = findById(menu, nid)\n"
        "    if e then pcall(function() e:RemoveFromParent() end) end\n"
        "  end\n"
        "  local nativeTitle = findById(menu, 'MenuTitle')\n"
        "  if nativeTitle then pcall(function() nativeTitle:setText('本地对局') end) end\n"
        "  local nativeBack = findById(menu, 'MobileBackButton')\n"
        "  local nativeInfo = findById(menu, 'Icon')\n"
        "  if nativeInfo then pcall(function() nativeInfo:SetAlpha(0) end) end\n")
    NATIVE_BACK = (
        "  -- 原生返回按钮自己会把大厅推回来；这里只做我们的收尾（刷新卡片文案等）。\n"
        "  local function afterNativeBack()\n"
        "    lab.mapChoiceButton = nil\n"
        "    FenceGroups.MainMenuMobile = nil\n"
        "    if type(lab.refreshSelection) == 'function' then pcall(lab.refreshSelection) end\n"
        "  end\n"
        "  -- 原生返回在「自定义注册页」里不会自己关菜单（实测只高亮），\n"
        "  -- 所以直接复用「完成」那条已验证的关闭路径。\n"
        "  if nativeBack then\n"
        "    pcall(function()\n"
        "      nativeBack:registerEventHandler('button_action', function() afterNativeBack(); closePage(); return true end)\n"
        "      nativeBack:registerEventHandler('button_action_disable', function() afterNativeBack(); closePage(); return true end)\n"
        "    end)\n"
        "  end\n")
    page, _n1 = _re.subn(r"  -- -{10,} 骨架\n.*?  mkLabel\(menu, '本地对局',[^\n]*\n", NATIVE_BASE, page, count=1, flags=_re.S)
    if _n1 != 1:
        die('native base transform failed')
    page, _n2 = _re.subn(r"  -- 4\.3: 「返回」挪到左上角.*?\n  end\)\n", NATIVE_BACK, page, count=1, flags=_re.S)
    if _n2 != 1:
        die('native back transform failed')
    if 'local YOFF = 72' not in page:
        page = page.replace("local function px(v) return v * _1080p end",
                            "local function px(v) return v * _1080p end\n\n"
                            "-- 4.3: 页面用原生页当底，头部大约占 88px，整页内容统一下移避让。\n"
                            "local YOFF = 72", 1)
    page = page.replace("px(y), px(y + h))", "px(y + YOFF), px(y + h + YOFF))")

    # 8f-2: 按钮内文字是相对按钮定位，不能再吃 YOFF；页签留在原生头部右侧不参与下移；底部按钮上移。
    page = page.replace(
        "    local t = mkLabel(e, value, -w / 2, -th / 2, w, th, size or 27, C_TXT)",
        "    -- 按钮内文字相对按钮定位，不能再吃 YOFF（否则会比按钮低 88px）\n"
        "    local t = LUI.UIText.new()\n"
        "    t:SetAnchorsAndPosition(0.5, 0.5, 0.5, 0.5, px(-w / 2), px(w / 2), px(-th / 2), px(th / 2))\n"
        "    t:SetFont(FONTS.GetFont(FONTS.PrimaryBold.File))\n"
        "    t:SetFontSize(px(size or 27))\n"
        "    t:SetAlignment(LUI.Alignment.Center)\n"
        "    t:SetRGBFromInt(C_TXT)\n"
        "    t:setText(value)\n"
        "    e:addElement(t)", 1)
    page = page.replace("tabEls[t[1]] = button(menu, key, t[2], x0 + (i - 1) * (tw + tgap), -500, tw, 76,",
                        "tabEls[t[1]] = button(menu, key, t[2], x0 + (i - 1) * (tw + tgap), -542, tw, 76,", 1)
    page = page.replace(", 392, ", ", 322, ")

    # 页面改动必须再回填一次：8b 的回填在更前面，那时 page 还是旧内容。
    _pi, _pj = lua_literal_span(js, 'const LAB_PAGE_LUA="')
    _key = 'const LAB_PAGE_LUA="'
    js = js[:_pi + len(_key)] + json.dumps(page, ensure_ascii=False)[1:-1] + js[_pj:]
    if 'afterNativeBack' not in js:
        die('new page not embedded')
    if '选好模式 / 地图 / 人机后点' in js:
        die('old page still embedded')

    # ---------------- 9. 回填引导主体（重新定位字面量，前面的编辑已经改变下标） ----
    i, j = lua_literal_span(js)
    escaped = json.dumps(lua, ensure_ascii=False)
    js = js[:i + len(key)] + escaped[1:-1] + js[j:]

    # ---------------- 10. 写盘 --------------------------------------------
    os.makedirs(DST, exist_ok=True)
    open(os.path.join(DST, 'lab_boot.lua'), 'w', encoding='utf-8', newline='\n').write(lua)
    open(os.path.join(DST, 'lab_page.lua'), 'w', encoding='utf-8', newline='\n').write(page)
    open(os.path.join(DST, 'lab_startup.js'), 'w', encoding='utf-8', newline='\n').write(js)
    print('d42 ok  js=%d  boot.lua=%d  page.lua=%d' % (len(js), len(lua), len(page)))


if __name__ == '__main__':
    sys.stdout.reconfigure(encoding='utf-8')
    main()
