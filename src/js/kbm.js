/* labkbm — 对局内键鼠（移植 otherwzm 202612132246；细节 docs/KBM-PORT.md）。
 * 默认关闭，由设置页「启用键鼠」控制；install 前只定义 globalThis.labKbm，不 attach、不读盘、不起定时器。
 * 硬约束：controller 0 必须同时回答「已连接」和「输入类型 2」，否则无手柄手机永远不进手柄路径；
 * 判对局用 globalThis.labInMatch（fps_cap 写入），不用其它状态槽；静态证据与待办见 KBM-PORT.md。 */
    if(!globalThis.labKbmArmed){
     globalThis.labKbmArmed=1;
     globalThis.labKbm=(function(){
      'use strict';
      var L='wzm-kbm';
      /* libgame.so 的虚拟地址（IMG 相对）。全部已登记进 abi/3.10-cn.json，verify_offsets 核首字。 */
       var A={touch:0x48a827c,keydown:0x48a82e0,keyup:0x48a8338,pad:0x2afc904,stat:0x4893c38,look:0x20e2924,type:0x139eb70,prompt:0x1f6e05c,focus:0x48a8058};
      /* 上游 KBM_ACT（shims_window.c 的同一张表、同一顺序）：[动作名, 默认键, 类型, XInput 位] */
      var ACT=[
       ['move_forward','W,Up','lyn',0],['move_back','S,Down','lyp',0],['move_left','A,Left','lxn',0],['move_right','D,Right','lxp',0],
       ['fire','Mouse1','rt',0],['aim','Mouse2','lt',0],
       ['jump','Space','btn',0x1000],['crouch','C,Ctrl','btn',0x2000],['sprint','Shift','btn',0x0040],
       ['reload','R','btn',0x4000],['switch_weapon','E,1,2,WheelUp,WheelDown','btn',0x8000],
       ['tactical','Q,Mouse4','btn',0x0100],['lethal','G,Mouse5','btn',0x0200],['melee','V,F,Mouse3','btn',0x0080],
       ['menu','Escape','btn',0x0010],['map','Tab,M','btn',0x0020],
       ['dpad_up','T','btn',0x0001],['dpad_down','B','btn',0x0002],['dpad_left','Z','btn',0x0004],['dpad_right','X','btn',0x0008],
       ['free_mouse','Alt','free',0]];
      var ALIAS={lshift:'shift',rshift:'shift',control:'ctrl',lctrl:'ctrl',rctrl:'ctrl',lalt:'alt',ralt:'alt',esc:'escape','return':'enter',del:'delete'};
      function canon(n){ n=String(n==null?'':n).trim().toLowerCase(); return ALIAS[n]||n; }
      /* Android KeyEvent keycode -> 规范键名（AOSP 公开常量，不是游戏偏移） */
      var KC=(function(){
       var m={},i;
       for(i=0;i<26;i++)m[29+i]=String.fromCharCode(97+i);
       for(i=0;i<10;i++){ m[7+i]=String(i); m[144+i]='num'+i; }
       for(i=0;i<12;i++)m[131+i]='f'+(i+1);
       var o={62:'space',66:'enter',160:'enter',61:'tab',111:'escape',67:'backspace',112:'delete',59:'shift',60:'shift',
         113:'ctrl',114:'ctrl',57:'alt',58:'alt',115:'capslock',19:'up',20:'down',21:'left',22:'right',124:'insert',122:'home',
         123:'end',92:'pageup',93:'pagedown',74:';',70:'=',55:',',69:'-',56:'.',76:'/',68:'`',71:'[',73:'\\',72:']',75:"'"};
        for(var k in o)m[k]=o[k];
        return m;
       })();
        /* 设置页「点按循环」的候选键（src/lua/part_settings.lua 的 STG_KBM_KEYS 必须与本表逐项一致，
           tests/python/test_settings_kbm.py 会两边对账）：数值键码 <-> 键名。
           键盘用 Android KeyEvent 的公开 keycode（AOSP 常量，不是游戏偏移）；鼠标键没有 KeyEvent，
           用本项目私有码 900/901（gfx 白名单 [-1,1000]，与任何 Android keycode 都不冲突）；
           None = -1 = 不绑定。gfx 只收数值，所以页面写 keycode，键名由本表反查。 */
        var KEY=[[900,'Mouse1'],[901,'Mouse2'],[51,'W'],[29,'A'],[47,'S'],[32,'D'],[62,'Space'],
                 [113,'Ctrl'],[59,'Shift'],[34,'F'],[35,'G'],[50,'V'],[61,'Tab'],
                 [19,'Up'],[20,'Down'],[21,'Left'],[22,'Right'],[31,'C'],[46,'R'],[33,'E'],[8,'1'],[9,'2'],
                 [45,'Q'],[111,'Escape'],[41,'M'],[48,'T'],[30,'B'],[54,'Z'],[52,'X'],[57,'Alt'],
                 [902,'Mouse3'],[903,'Mouse4'],[904,'Mouse5'],[905,'WheelUp'],[906,'WheelDown'],[-1,'None'],[1000,'Default']];
        var KEYN={},KEYC={},KI;
        for(KI=0;KI<KEY.length;KI++){ KEYN[KEY[KI][0]]=KEY[KI][1]; KEYC[canon(KEY[KI][1])]=KEY[KI][0]; }
        /* keycode -> 显示名；未登记的码（含 -1）返回 null，由调用方决定显示什么。 */
        function keyName(code){ var v=KEYN[Number(code)]; return (typeof v==='string')?v:null; }
        /* 显示名 -> keycode；'None' 是 -1，其它未登记的名字返回 null（不猜）。 */
        function keyCode(name){ var v=KEYC[canon(name)]; return (typeof v==='number')?v:null; }
        var SHOW={space:'Space',shift:'Shift',ctrl:'Ctrl',alt:'Alt',tab:'Tab',escape:'Escape',enter:'Enter',backspace:'Backspace',
       capslock:'CapsLock',up:'Up',down:'Down',left:'Left',right:'Right',insert:'Insert','delete':'Delete',home:'Home',end:'End',
       pageup:'PageUp',pagedown:'PageDown',wheelup:'WheelUp',wheeldown:'WheelDown'};
      /* 规范键名 -> 写进设置的名字（与 PC 版一致："W" / "Space" / "Mouse1" / "Num5" / "F3"） */
      function show(n){
       if(SHOW[n])return SHOW[n];
       if(/^mouse[1-5]$/.test(n))return 'Mouse'+n.slice(5);
       if(/^num[0-9]$/.test(n))return 'Num'+n.slice(3);
       return String(n).toUpperCase();
      }
      /* 规范键名 -> HUD 里的提示（"[Q]" / "[LMB]"）。只在 prompt 类功能里用。 */
      function prompt(n){
       var t={mouse1:'LMB',mouse2:'RMB',mouse3:'MMB',mouse4:'MOUSE 4',mouse5:'MOUSE 5',wheelup:'WHEEL UP',wheeldown:'WHEEL DOWN',pageup:'PG UP',pagedown:'PG DN',capslock:'CAPS'}[n];
       return '['+(t||show(n).toUpperCase())+']';
      }
      /* kbm.c 的 struct KM 偏移（与下面的 C 源码逐字对应，改动必须两边一起改） */
       var KMO={on:0,buttons:4,lx:8,ly:12,lt:16,rt:20,msx:24,msy:32,kdeg:40,ads:44,ky:48,inv:52,aiming:56,prompt:60,look:64,
        seen:68,img:72,n_look:80,n_refresh:84,n_add:88,n_prompt:92,n_stat:96,n_merge:100,txt:128,n_type:608,last_type:612,size:616};
      /* 上游 kbm.c 原文（未改一个字）。本机没有 arm64 工具链，离线只能保证「原文内嵌 + 失败要说清原因」，
         不能保证它编译通过；CModule 编译失败时 install 返回 cmodule-failed:<原因>，默认路径不依赖它。 */
      var KBM_C="/*__C_INCLUDE__:kbm.c__*/";
      var S={state:'off',why:'off',mem:null,cm:null,hooks:[],timer:0,held:new Set(),blocked:{},wheelUp:0,wheelDn:0,until:{},
        msx:0,msy:0,used:false,focused:false,menuOpen:false,aimOn:false,aimWas:false,active:false,lastActive:false,errs:0,
        binds:null,bindsGen:-1,txtGen:-1,gen:1,n:0,abs:null,kdev:-1,mdev:-1,
       cfg:{keyboard_mouse:0,mouse_sensitivity:1,mouse_sensitivity_y:1,mouse_ads_scale:0.6,invert_y:0,aim_toggle:0,kbm_prompts:0},
       keybinds:null};
      /* ---------------- 纯逻辑（tests/js/kbm_test.js 直接调，不碰 Frida） ---------------- */
      function num(k,d){ var v=S.cfg[k]; return (typeof v==='number'&&isFinite(v))?v:d; }
      function bindText(a){
       var kb=S.keybinds;
       var v=(kb&&typeof kb==='object'&&!Array.isArray(kb))?kb[a[0]]:undefined;
       return (typeof v==='string'&&v!=='')?v:a[1];
      }
      /* 每个动作的键名数组。空项与 'none' 丢掉，最多 4 个（上游同一上限）。 */
      function parseBinds(text){
       var out=[],i,p;
       var parts=String(text==null?'':text).split(',');
       for(i=0;i<parts.length;i++){ p=canon(parts[i]); if(p&&p!=='none'&&out.indexOf(p)<0)out.push(p); }
       return out.slice(0,4);
      }
      function binds(){
        if(S.binds&&S.bindsGen===S.gen)return S.binds;
        var out=[],i;
        for(i=0;i<ACT.length;i++)out.push(parseBinds(bindText(ACT[i])));
        S.binds=out; S.bindsGen=S.gen;
        return out;
       }
       /* 控制器键号（1..19）-> 提示文字，写进 kbm.c 的 km.txt（上游 kbTexts）。
          键号表同上游 PADK：1=A 2=B 3=X 4=Y 5=LB 6=RB 7=View 8=Menu 11=LS 12=RS 16..19=十字键，
          14/15 是扳机（aiming/fire 走摇杆/扳机字段，不占按钮位）。km.prompt=0 时 C 侧不读这块。 */
       function texts(){
        if(!S.mem)return;
        var PADK={1:0x1000,2:0x2000,3:0x4000,4:0x8000,5:0x0100,6:0x0200,7:0x0010,8:0x0020,11:0x0040,12:0x0080,
                  16:0x0001,17:0x0002,18:0x0004,19:0x0008};
        var bs=S.binds||binds(),i,k,a,names,txt,kind,bit,at,bytes,ch;
        for(k=0;k<20;k++){
         txt=''; kind=(k===14)?'lt':(k===15)?'rt':'btn'; bit=PADK[k]||0;
         if(k===14||k===15||bit){
          for(i=0;i<ACT.length&&!txt;i++){
           a=ACT[i];
           if(a[2]!==kind||(kind==='btn'&&a[3]!==bit))continue;
           names=bs[i]||[];
           if(names.length)txt=prompt(names[0]);
          }
         }
         at=S.mem.add(KMO.txt+24*k); bytes=[];
         for(i=0;i<txt.length&&i<23;i++){ ch=txt.charCodeAt(i)&0x7f; bytes.push(ch); }
         bytes.push(0);
         at.writeByteArray(bytes);
        }
        S.txtGen=S.bindsGen;
       }
      /* 键位 -> 手柄状态（纯函数）。held 可以是 Set 或数组；o={now,wheelUp,wheelDn,until}。
         返回 {buttons(XInput 位), lx, ly(Android 方向：右/下为正), lt, rt}。 */
      function padState(held,binds_,o){
       o=o||{};
       var now=Number(o.now)||0, until=o.until||{}, hs=(held&&typeof held.has==='function')?held:new Set(held||[]);
       function down(n){
        if(n==='wheelup')return now<Number(o.wheelUp||0);
        if(n==='wheeldown')return now<Number(o.wheelDn||0);
        return hs.has(n)||now<Number(until[n]||0);
       }
       var bt=0,lx=0,ly=0,lt=0,rt=0,i,j,names,hit;
       for(i=0;i<ACT.length;i++){
        names=binds_[i]||[]; hit=false;
        for(j=0;j<names.length;j++)if(down(names[j])){ hit=true; break; }
        if(!hit)continue;
        switch(ACT[i][2]){
         case 'btn': bt|=ACT[i][3]; break;
         case 'lxn': lx-=1; break; case 'lxp': lx+=1; break;
         case 'lyn': ly-=1; break; case 'lyp': ly+=1; break;
         case 'lt': lt=1; break; case 'rt': rt=1; break;
        }
       }
       lx=Math.max(-1,Math.min(1,lx)); ly=Math.max(-1,Math.min(1,ly));
       if(lx&&ly){ lx*=0.7071; ly*=0.7071; }
       return {buttons:bt|0,lx:lx,ly:ly,lt:lt,rt:rt};
      }
      /* 鼠标 1:1 视角（纯函数）。上游 kdeg = 0.022*4.5*sens（1.0 = 0.1 度/count），瞄准乘 ads，
         垂直再乘 y 灵敏度与 invert。返回 [pitch, yaw]（度），与 cl+0x42c / cl+0x430 的单位一致。 */
      function look(dx,dy,o){
       o=o||{};
       var sens=Number(o.sens), ky=Number(o.sensY), ads=Number(o.ads);
       if(!isFinite(sens)||sens<=0)sens=1;
       if(!isFinite(ky))ky=1;
       if(!isFinite(ads)||ads<=0)ads=0.6;
       var k=0.022*4.5*sens*(o.aiming?ads:1);
       return [Number(dy||0)*k*ky*(o.invert?-1:1), -Number(dx||0)*k];
      }
      function hasFree(bs){
       for(var i=0;i<ACT.length;i++)if(ACT[i][2]==='free')return (bs[i]||[]).some(function(n){ return S.held.has(n); });
       return false;
      }
      /* 按下至少算 60 ms（30 fps 下两帧）：比游戏下一次手柄轮询还短的敲击会丢（上游 Retroid 实测）。 */
      var MIN_MS=60;
      function press(n,down){
       if(down){ if(!S.held.has(n)){ S.held.add(n); S.until[n]=Date.now()+MIN_MS; } }
       else if(S.held.delete(n)){ var left=(S.until[n]||0)-Date.now(); if(left>0&&S.timer)setTimeout(function(){ push(); },left+5); }
      }
      /* Android 在窗口失焦或设备拔出时不一定补 keyup。保留 held 会让 W 永久前进、
         Alt(free_mouse) 永久跳过 active（之后键鼠完全没反应）。所有这类边界都清输入态。 */
      /* otherwzm 202612280205 [padstuck]: a press taken by a menu or started before focus was
         lost must not become a gameplay press when the condition changes. Android repeats a
         held key without another onKeyDown, so remember those names until key-up or a fresh
         repeatCount=0 press. C keeps the synthetic controller; clearing memory in push()
         releases every button, stick and trigger at the next poll. */
      function clearHeld(blockRepeats){
       if(blockRepeats!==false)S.held.forEach(function(n){ S.blocked[n]=1; });
       S.held.clear(); S.until={}; S.wheelUp=0; S.wheelDn=0; S.abs=null;
       S.aimOn=false; S.aimWas=false; S.used=false;
      }
      function resetInput(){ clearHeld(false); S.blocked={}; S.msx=0; S.msy=0; S.kdev=-1; S.mdev=-1; }
      /* Cursor policy is independent of S.used: hide as soon as KBM is enabled, the match is
         running and this window owns focus. Free-mouse or a menu releases it. */
      function cursorWanted(on,inMatch,focused,menu,free){return !!(on&&inMatch&&focused&&!menu&&!free);}
      function acceptsInput(){
       return num('keyboard_mouse',0)!==0&&!!globalThis.labInMatch&&S.focused&&!S.menuOpen&&!hasFree(binds());
      }
      /* Returns true only when this event owns a synthetic controller state. Keys seen while
         a menu is open or the window is unfocused still reach the game unchanged. */
      function keyInput(name,down,rep){
       if(!down){
        var had=S.held.has(name);
        delete S.blocked[name];
        if(had)press(name,false);
        return had;
       }
       if(rep>0&&S.blocked[name])return false;
       if(rep===0)delete S.blocked[name];
       if(!acceptsInput()){ S.blocked[name]=1; return false; }
       press(name,true);
       if(!S.used)S.used=true;
       return true;
      }
      /* Button state is repeated on every mouse move; a button held across a menu/focus boundary
         stays blocked until an event reports it up. */
      function mouseButtons(state){
       var live=acceptsInput(),owned=false;
       for(var i=0;i<5;i++){
        var n='mouse'+(i+1),down=(state&(1<<i))!==0;
        if(!down){ delete S.blocked[n]; press(n,false); }
        else if(!live){ if(!S.held.has(n))S.blocked[n]=1; }
        else if(!S.blocked[n]){ press(n,true); owned=true; }
       }
       return owned;
      }
      /* Command edge for a UI pause/menu. Holding a key through the transition never activates
         its gameplay binding; a new press after closing the menu can. */
      function setMenu(open){
       open=!!open;
       if(S.menuOpen===open)return S.menuOpen;
       S.menuOpen=open; clearHeld(); push();
       return S.menuOpen;
      }
      function syncCursor(wantHide){
       if(!S.mem)return;
       var hidden=!!(KBCAP.on||KBCAP.ptr===0);
       if(wantHide===hidden)return;
       var env=envNow();
       if(env)kbPointer(env,wantHide);
      }
      /* ---------------- 与 C 侧的共享状态 ---------------- */
      function push(){
       if(!S.mem)return;
       var now=Date.now(), bs=binds(), cfg=S.cfg;
       if(S.txtGen!==S.bindsGen)texts();
       var on=num('keyboard_mouse',0)!==0, free=hasFree(bs);
       var screen=cursorWanted(on,!!globalThis.labInMatch,S.focused,S.menuOpen,free);
       var active=screen&&S.used;
       S.active=active;
       var st=active?padState(S.held,bs,{now:now,wheelUp:S.wheelUp,wheelDn:S.wheelDn,until:S.until})
                  :{buttons:0,lx:0,ly:0,lt:0,rt:0};
       if(num('aim_toggle',0)!==0){
        var aim=st.lt>0;
        if(aim&&!S.aimWas)S.aimOn=!S.aimOn;
        S.aimWas=aim; st.lt=S.aimOn?1:0;
       }else S.aimOn=false;
       var m=S.mem;
       m.add(KMO.buttons).writeS32(st.buttons);
       m.add(KMO.lx).writeFloat(st.lx); m.add(KMO.ly).writeFloat(st.ly);
       m.add(KMO.lt).writeFloat(st.lt); m.add(KMO.rt).writeFloat(st.rt);
       m.add(KMO.aiming).writeS32(st.lt>0?1:0);
       m.add(KMO.kdeg).writeFloat(0.022*4.5*num('mouse_sensitivity',1));
       m.add(KMO.ky).writeFloat(num('mouse_sensitivity_y',1));
       m.add(KMO.ads).writeFloat(num('mouse_ads_scale',0.6));
       m.add(KMO.inv).writeS32(num('invert_y',0)!==0?1:0);
       m.add(KMO.look).writeS32(1);
       m.add(KMO.seen).writeS32(S.used?1:0);
       /* 键位提示：默认关（kbm_prompts=0）。0x1f6e05c 的返回值替换还没在本机验证过；打开后 C 侧
          只在该函数返回时换字符串，失败模式局限在提示文字。 */
       m.add(KMO.prompt).writeS32((active&&num('kbm_prompts',0)!==0)?1:0);
       m.add(KMO.on).writeS32(active?1:0);
       /* Release/write the controller fields before JNI work: on focus loss the zero state
          must be visible to the next poll even if a window call fails. */
       syncCursor(screen);
       if(active!==S.lastActive){
        S.lastActive=active;
        if(S.n++<20)log(L,{msg:active?'keyboard+mouse playing (controller merge, 1:1 look)':'keyboard+mouse idle'});
       }
      }
      /* ---------------- JNI（只用公开的 JNIEnv 函数表下标，不是游戏偏移） ---------------- */
      var JC=new Map(), CS={}, MID={key:{},motion:{}}, NP=null;
      function np(){ if(NP===null)NP=ptr(0); return NP; }
      function cs(s){ return CS[s]||(CS[s]=Memory.allocUtf8String(s)); }
      function JI(env){
       var t=env.readPointer(), key=t.toString(), f=JC.get(key);
       if(f)return f;
       var P='pointer', O={exceptions:'propagate'};
       function g(i,r,a){ return new NativeFunction(t.add(i*8).readPointer(),r,a,O); }
       f={FindClass:g(6,P,[P,P]),ExceptionClear:g(17,'void',[P]),PushLocalFrame:g(19,'int',[P,'int']),
          PopLocalFrame:g(20,P,[P,P]),NewGlobalRef:g(21,P,[P,P]),DeleteGlobalRef:g(22,'void',[P,P]),
          DeleteLocalRef:g(23,'void',[P,P]),AllocObject:g(27,P,[P,P]),NewObjectA:g(30,P,[P,P,P,P]),
          GetObjectClass:g(31,P,[P,P]),GetMethodID:g(33,P,[P,P,P,P]),CallObjectMethodA:g(36,P,[P,P,P,P]),
          CallBooleanMethodA:g(39,'uint8',[P,P,P,P]),CallIntMethodA:g(51,'int',[P,P,P,P]),
          CallFloatMethodA:g(57,'float',[P,P,P,P]),CallVoidMethodA:g(63,'void',[P,P,P,P]),
          GetStaticMethodID:g(113,P,[P,P,P,P]),CallStaticObjectMethodA:g(116,P,[P,P,P,P]),
          NewStringUTF:g(167,P,[P,P]),ExceptionCheck:g(228,'uint8',[P]),NewDirectByteBuffer:g(229,P,[P,P,'int64']),
          RegisterNatives:g(215,'int',[P,P,P,'int'])};
       JC.set(key,f); return f;
      }
      /* 对象自己那一路方法的 id（缓存；类还在，id 就一直有效） */
      function mid(env,obj,cache,name,sig){
       if(cache[name])return cache[name];
       var f=JI(env), cls=f.GetObjectClass(env,obj), m=f.GetMethodID(env,cls,cs(name),cs(sig));
       if(f.ExceptionCheck(env))f.ExceptionClear(env);
       f.DeleteLocalRef(env,cls);
       if(m.isNull())throw Error('no method '+name);
       cache[name]=m; return m;
      }
      /* 指针捕获：上游 otherwzm build 202612150935 的 [kbmcap] / [kbmcap3] / [kbmcap4]。
         原实现是 View.OnCapturedPointerListener 的子类，用内存 dex 加载；GameActivity 的
         输入 native 回调给了我们 activity 对象，所以这里通过 JNI 在 activity 的窗口上请求
         capture。捕获后 Android 只发相对位移（隐藏光标、不会再撞屏幕边缘），菜单/释放鼠标
         时 release，光标恢复。实现与验证见 docs/KBM-PORT.md §11。 */
      var target={thiz:null,handle:null};
      function keepTarget(env,thiz,h){
       if(!thiz||thiz.isNull())return;
       S.focused=true;   /* real input reached the focused activity even if the enable happened after its focus-gain callback */
       if(target.thiz&&target.handle&&h&&
          (target.handle.equals?target.handle.equals(h):target.handle.toString()===h.toString()))return;
       var f=JI(env);
       if(target.thiz){try{f.DeleteGlobalRef(env,target.thiz);}catch(e){}}
       target.thiz=f.NewGlobalRef(env,thiz); target.handle=h;
      }
      var JA=null,JVM=null,JGVM=null;
      /* 任何线程的 JNIEnv（没有就 attach 成 daemon）；只用于 stop / 超时释放捕获。 */
      function envNow(){
       try{
        if(!JGVM){
         JA=Process.getModuleByName('libart.so').getExportByName('JNI_GetCreatedJavaVMs');
         JGVM=new NativeFunction(JA,'int',['pointer','int','pointer'],{exceptions:'propagate'});
        }
        if(!JVM){
         var vb=Memory.alloc(8),vc=Memory.alloc(4);
         if(JGVM(vb,1,vc)!==0||vc.readS32()<1)return null;
         JVM=vb.readPointer();
        }
        var t=JVM.readPointer(),out=Memory.alloc(8),O={exceptions:'propagate'};
        var ge=new NativeFunction(t.add(6*8).readPointer(),'int',['pointer','pointer','int'],O);
        if(ge(JVM,out,0x10006)===0)return out.readPointer();
        var at=new NativeFunction(t.add(7*8).readPointer(),'int',['pointer','pointer','pointer'],O);
        return at(JVM,out,ptr(0))===0?out.readPointer():null;
       }catch(e){return null;}
      }
      var KBCAP={dex:null,dexLen:0,cls:null,loader:null,obj:null,cb:null,nm:null,on:false,at:0,fail:0,err:'',
        logN:0,off:false,view:null,n:0,ok:false,miss:0,ptr:-1};
      /* 772 字节 dex：public final class wzm.KbmCapture implements View.OnCapturedPointerListener,
         native boolean onCapturedPointer(View, MotionEvent)；与上游 build 202612150935 同一份。 */
      var KBCAP_DEX='ZGV4CjAzOAAGhFR2pauCLHVFpl8WwwT3aj1FuA9OedoEAwAAcAAAAHhWNBIAAAAAAAAAAHACAAAMAAAAcAAAAAcAAACgAAAAAgAAALwAAAAAAAAAAAAAAAMAAADUAAAAAQAAAOwAAAD4AQAADAEAADgBAABAAQAAUQEAAG0BAACcAQAAsQEAAMUBAADXAQAA2gEAAN0BAADiAQAA9QEAAAIAAAADAAAABAAAAAUAAAAGAAAABwAAAAgAAAAHAAAABQAAAAAAAAAJAAAABgAAADABAAADAAAAAAAAAAQAAAAAAAAABAABAAoAAAAEAAAAEQAAAAMAAAAoAQAAAQAAAAAAAABfAgAAAAAAAAEAAQABAAAAJAEAAAQAAABwEAAAAAAOAAQADgABAAAAAQAAAAIAAAACAAAABjxpbml0PgAPS2JtQ2FwdHVyZS5qYXZhABpMYW5kcm9pZC92aWV3L01vdGlvbkV2ZW50OwAtTGFuZHJvaWQvdmlldy9WaWV3JE9uQ2FwdHVyZWRQb2ludGVyTGlzdGVuZXI7ABNMYW5kcm9pZC92aWV3L1ZpZXc7ABJMamF2YS9sYW5nL09iamVjdDsAEEx3em0vS2JtQ2FwdHVyZTsAAVYAAVoAA1pMTAARb25DYXB0dXJlZFBvaW50ZXIAaH5+RDh7ImJhY2tlbmQiOiJkZXgiLCJjb21waWxhdGlvbi1tb2RlIjoicmVsZWFzZSIsImhhcy1jaGVja3N1bXMiOmZhbHNlLCJtaW4tYXBpIjoyNiwidmVyc2lvbiI6IjguNS4zNSJ9AAAAAQEBgYAEjAICgQIAAAAADAAAAAAAAAABAAAAAAAAAAEAAAAMAAAAcAAAAAIAAAAHAAAAoAAAAAMAAAACAAAAvAAAAAUAAAADAAAA1AAAAAYAAAABAAAA7AAAAAEgAAABAAAADAEAAAMgAAABAAAAJAEAAAEQAAACAAAAKAEAAAIgAAAMAAAAOAEAAAAgAAABAAAAXwIAAAAQAAABAAAAcAIAAA==';
      var winM={};
      function argb(){ if(!KBARG)KBARG=Memory.alloc(16); return KBARG; }
      var KBARG=null,capErrN=0;
      function capErr(e){ if(capErrN++<5)log(L,{pointerCapture:String((e&&e.message)||e).slice(0,120)}); }
      function kbCapOn(){ return !KBCAP.off; }
      function kbB64(str){
       var A='ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/',t={},i;
       for(i=0;i<64;i++)t[A[i]]=i;
       var out=new Uint8Array(Math.floor(str.replace(/=+$/,'').length*3/4)),o=0,acc=0,bits=0;
       for(i=0;i<str.length;i++){
        var ch=str[i]; if(ch==='=')break;
        acc=((acc<<6)|t[ch])&0xffffff; bits+=6;
        if(bits>=8){ bits-=8; out[o++]=(acc>>bits)&255; }
       }
       return out.buffer;
      }
      function kbCapSetup(env){
       if(KBCAP.obj)return true;
       if(KBCAP.fail>=3||!target.thiz)return false;
       var f=JI(env);
       f.PushLocalFrame(env,32);
       try{
        function ex(what,v){ if(f.ExceptionCheck(env)){f.ExceptionClear(env);throw Error(what);} if(v!==undefined&&v.isNull())throw Error(what+' null'); return v; }
        if(!KBCAP.dex){ var raw=kbB64(KBCAP_DEX); KBCAP.dex=Memory.alloc(raw.byteLength); KBCAP.dex.writeByteArray(raw); KBCAP.dexLen=raw.byteLength; }
        var buf=ex('buffer',f.NewDirectByteBuffer(env,KBCAP.dex,KBCAP.dexLen));
        var ccls=ex('Class',f.FindClass(env,cs('java/lang/Class')));
        var gcl=ex('getClassLoader',f.GetMethodID(env,ccls,cs('getClassLoader'),cs('()Ljava/lang/ClassLoader;')));
        var tobj=ex('target class',f.GetObjectClass(env,target.thiz));
        var parent=ex('parent loader',f.CallObjectMethodA(env,tobj,gcl,np()));
        var imc=ex('InMemoryDexClassLoader',f.FindClass(env,cs('dalvik/system/InMemoryDexClassLoader')));
        var ctor=ex('loader ctor',f.GetMethodID(env,imc,cs('<init>'),cs('(Ljava/nio/ByteBuffer;Ljava/lang/ClassLoader;)V')));
        var args=Memory.alloc(16); args.writePointer(buf); args.add(8).writePointer(parent);
        var loader=ex('new loader',f.NewObjectA(env,imc,ctor,args));
        var lcc=ex('ClassLoader',f.FindClass(env,cs('java/lang/ClassLoader')));
        var lc=ex('loadClass',f.GetMethodID(env,lcc,cs('loadClass'),cs('(Ljava/lang/String;)Ljava/lang/Class;')));
        args.writePointer(ex('name',f.NewStringUTF(env,cs('wzm.KbmCapture'))));
        var cls=ex('load wzm.KbmCapture',f.CallObjectMethodA(env,loader,lc,args));
        if(!KBCAP.cb)KBCAP.cb=new NativeCallback(function(e,thiz,view,ev){
         try{return kbCaptured(e,ev)?1:0;}catch(err){capErr(err);return 0;}
        },'uint8',['pointer','pointer','pointer','pointer']);
        var nm=Memory.alloc(24);
        nm.writePointer(cs('onCapturedPointer'));
        nm.add(8).writePointer(cs('(Landroid/view/View;Landroid/view/MotionEvent;)Z'));
        nm.add(16).writePointer(KBCAP.cb);
        KBCAP.nm=nm;
        if(f.RegisterNatives(env,cls,nm,1)!==0){ ex('RegisterNatives'); throw Error('RegisterNatives'); }
        var o=ex('AllocObject',f.AllocObject(env,cls));
        KBCAP.loader=f.NewGlobalRef(env,loader); KBCAP.cls=f.NewGlobalRef(env,cls); KBCAP.obj=f.NewGlobalRef(env,o);
        if(KBCAP.logN++<20)log(L,{msg:'pointer capture ready'});
        return true;
       }catch(e){
        KBCAP.fail++; KBCAP.err=String((e&&e.message)||e);
        if(KBCAP.logN++<20)log(L,{msg:'pointer capture unavailable',why:KBCAP.err});
        return false;
       }finally{ f.PopLocalFrame(env,np()); }
      }
      function kbCapAlive(env){
       if(!KBCAP.view)return false;
       try{
        var f=JI(env), v=KBCAP.view;
        var r=f.CallBooleanMethodA(env,v,mid(env,v,winM,'hasPointerCapture','()Z'),np());
        if(f.ExceptionCheck(env)){ f.ExceptionClear(env); return false; }
        return r!==0;
       }catch(e){ capErr(e); return false; }
      }
      function kbCapSet(env,want,again){
       var now=Date.now();
       if(want===KBCAP.on){
        if(!want||now-KBCAP.at<=1000)return;
        if(kbCapAlive(env)){ KBCAP.at=now; return; }   /* 捕获真的还在；不要每秒重复 request */
       }
       if(want&&(!kbCapOn()||!kbCapSetup(env)))return;
       if(!want){
        /* Release the view that actually owns capture. Recomputing findFocus() here used to lose
           the old view after focus moved; capture then stayed held and Android kept the cursor hidden. */
        if(!KBCAP.view){ KBCAP.on=false; return; }
        try{
         var rf=JI(env);
         rf.CallVoidMethodA(env,KBCAP.view,mid(env,KBCAP.view,winM,'releasePointerCapture','()V'),np());
         if(rf.ExceptionCheck(env)){ rf.ExceptionClear(env); return; }
         rf.DeleteGlobalRef(env,KBCAP.view); KBCAP.view=null; KBCAP.on=false; KBCAP.at=now;
         if(KBCAP.logN++<20)log(L,{msg:'pointer released'});
        }catch(e){ capErr(e); }
        return;
       }
       if(!target.thiz)return;
       var f=JI(env);
       f.PushLocalFrame(env,16);
       try{
        var w=f.CallObjectMethodA(env,target.thiz,mid(env,target.thiz,winM,'getWindow','()Landroid/view/Window;'),np());
        if(f.ExceptionCheck(env)||w.isNull()){ f.ExceptionClear(env); return; }
        var d=f.CallObjectMethodA(env,w,mid(env,w,winM,'getDecorView','()Landroid/view/View;'),np());
        if(f.ExceptionCheck(env)||d.isNull()){ f.ExceptionClear(env); return; }
        var v=f.CallObjectMethodA(env,d,mid(env,d,winM,'findFocus','()Landroid/view/View;'),np());
        if(f.ExceptionCheck(env)){ f.ExceptionClear(env); v=np(); }
        if(want&&v.isNull()){
         var z=Memory.alloc(8); z.writeU8(1);
         f.CallVoidMethodA(env,d,mid(env,d,winM,'setFocusable','(Z)V'),z); if(f.ExceptionCheck(env))f.ExceptionClear(env);
         f.CallVoidMethodA(env,d,mid(env,d,winM,'setFocusableInTouchMode','(Z)V'),z); if(f.ExceptionCheck(env))f.ExceptionClear(env);
         f.CallBooleanMethodA(env,d,mid(env,d,winM,'requestFocus','()Z'),np()); if(f.ExceptionCheck(env))f.ExceptionClear(env);
         v=f.CallObjectMethodA(env,d,mid(env,d,winM,'findFocus','()Landroid/view/View;'),np());
         if(f.ExceptionCheck(env)){ f.ExceptionClear(env); v=np(); }
        }
        var views=v.isNull()?[d]:[v,d];
        if(want){
         argb().writePointer(KBCAP.obj);
         for(var i=0;i<views.length;i++){
          f.CallVoidMethodA(env,views[i],mid(env,views[i],winM,'setOnCapturedPointerListener','(Landroid/view/View$OnCapturedPointerListener;)V'),argb());
          if(f.ExceptionCheck(env))f.ExceptionClear(env);
         }
         f.CallVoidMethodA(env,views[0],mid(env,views[0],winM,'requestPointerCapture','()V'),np());
        }
        if(f.ExceptionCheck(env)){ f.ExceptionClear(env); return; }
        if(want)KBCAP.ok=false;   /* 每次新请求都要重新挂 2.5 s 安全阀，首次成功不能让它永久失效 */
        var again2=want&&KBCAP.on;
        KBCAP.on=want; KBCAP.at=now;
        if(KBCAP.view){ f.DeleteGlobalRef(env,KBCAP.view); KBCAP.view=null; }
        if(want){
         KBCAP.view=f.NewGlobalRef(env,views[0]);
         var n0=KBCAP.n,t0=now;
         if(!KBCAP.ok)setTimeout(function(){ try{ if(KBCAP.on&&KBCAP.at===t0&&KBCAP.n===n0&&!KBCAP.ok)kbCapGiveUp(); }catch(e){capErr(e);} },2500);
        }
        if(KBCAP.logN++<20)log(L,{msg:want?(again2?'pointer capture asked again':'pointer captured (match)'):'pointer released'});
       }finally{ f.PopLocalFrame(env,np()); }
      }
      function kbCapGiveUp(){
       var last=++KBCAP.miss>=3;
       if(last)KBCAP.off=true;
       var env=envNow();
       if(env&&KBCAP.view){
        var f=JI(env);
        f.CallVoidMethodA(env,KBCAP.view,mid(env,KBCAP.view,winM,'releasePointerCapture','()V'),np());
        if(f.ExceptionCheck(env))f.ExceptionClear(env);
       }
       KBCAP.on=false;
       if(KBCAP.logN++<20)log(L,{msg:last?'pointer capture: no movement in 2.5 s, off for this session':'pointer capture: no movement in 2.5 s'});
      }
      function kbCaptured(env,ev){
       if(!S.mem)return false;
       KBCAP.n++;
       if(!KBCAP.ok){ KBCAP.ok=true; KBCAP.miss=0; if(KBCAP.logN++<20)log(L,{msg:'pointer capture: movement arrives'}); }
       push();
       if(!S.active){ kbPointer(env,false); return true; }
       return onMotion(env,ev,true);
      }
      /* hide=true 进对局时请求捕获/隐藏光标；捕获生效时箭头常驻（Android 自己藏），
         退出捕获后恢复正常箭头。PointerIcon TYPE_NULL=0 / TYPE_ARROW=1000。 */
      function kbPointer(env,hide,again){
       if(!target.thiz)return;
       try{ kbCapSet(env,!!hide&&kbCapOn(),again); }catch(e){ capErr(e); }
       var want=(hide&&!KBCAP.on)?0:1000;
       if(KBCAP.ptr===want)return;
       var f=JI(env);
       f.PushLocalFrame(env,16);
       try{
        var w=f.CallObjectMethodA(env,target.thiz,mid(env,target.thiz,winM,'getWindow','()Landroid/view/Window;'),np());
        if(f.ExceptionCheck(env)||w.isNull()){ f.ExceptionClear(env); return; }
        var v=f.CallObjectMethodA(env,w,mid(env,w,winM,'getDecorView','()Landroid/view/View;'),np());
        if(f.ExceptionCheck(env)||v.isNull()){ f.ExceptionClear(env); return; }
        var pc=f.FindClass(env,cs('android/view/PointerIcon'));
        if(f.ExceptionCheck(env)||pc.isNull()){ f.ExceptionClear(env); return; }
        var gs=f.GetStaticMethodID(env,pc,cs('getSystemIcon'),cs('(Landroid/content/Context;I)Landroid/view/PointerIcon;'));
        if(f.ExceptionCheck(env)||gs.isNull()){ f.ExceptionClear(env); return; }
        argb().writePointer(target.thiz); argb().add(8).writeS64(want);
        var icon=f.CallStaticObjectMethodA(env,pc,gs,argb());
        if(f.ExceptionCheck(env)||icon.isNull()){ f.ExceptionClear(env); return; }
        argb().writePointer(icon);
        f.CallVoidMethodA(env,v,mid(env,v,winM,'setPointerIcon','(Landroid/view/PointerIcon;)V'),argb());
        if(f.ExceptionCheck(env)){ f.ExceptionClear(env); return; }
        KBCAP.ptr=want;
       }catch(e){ capErr(e); }finally{ f.PopLocalFrame(env,np()); }
      }
      var A8=null;
      function a8(){ if(!A8)A8=Memory.alloc(16); return A8; }
      /* 键盘：真 Android KeyEvent（GameActivity 的 onKeyDown/onKeyUp 原生入口）。true = 已吃掉。 */
      function onKey(env,ev,down){
       if(!S.mem)return false;
       var f=JI(env);
       var src=f.CallIntMethodA(env,ev,mid(env,ev,MID.key,'getSource','()I'),np());
       if((src&0x101)!==0x101||(src&0x400))return false;   /* 键盘，且不是手柄 */
       var dev=-1;
       try{ dev=f.CallIntMethodA(env,ev,mid(env,ev,MID.key,'getDeviceId','()I'),np());
        if(f.ExceptionCheck(env)){ f.ExceptionClear(env); dev=-1; } }catch(_){ dev=-1; }
       if(dev>=0){
        if(S.kdev<0)S.kdev=dev;
        else if(S.kdev!==dev){
         /* A release from the previous keyboard belongs to its press, not the new device's
            held set. A new press transfers ownership and discards only the old device's state. */
         if(!down)return false;
         clearHeld(false); S.kdev=dev;
        }
       }
       var code=f.CallIntMethodA(env,ev,mid(env,ev,MID.key,'getKeyCode','()I'),np());
       var rep=down?f.CallIntMethodA(env,ev,mid(env,ev,MID.key,'getRepeatCount','()I'),np()):0;
       if(f.ExceptionCheck(env)){ f.ExceptionClear(env); return false; }
       var name=KC[code];
       if(!name)return false;
       var owned=keyInput(name,down,rep);
       if(!owned)return false;   /* 菜单/未开局及菜单内按住的重复键不转成对局操作，也不触发 C 状态写入 */
       push();
       if(!S.active)return false;
       var bs=binds();
       for(var i=0;i<bs.length;i++)if(bs[i].indexOf(name)>=0)return true;
       return false;                 /* 没绑定的键还留给游戏 */
      }
      /* 鼠标：真 Android MotionEvent（onTouchEvent 原生入口，SOURCE_MOUSE / SOURCE_MOUSE_RELATIVE）。 */
      function onMotion(env,ev,rel){
       if(!S.mem)return false;
       var f=JI(env);
       var src=f.CallIntMethodA(env,ev,mid(env,ev,MID.motion,'getSource','()I'),np());
       if((src&0x2002)!==0x2002&&(src&0x20004)!==0x20004)return false;
       var dev=-1;
       try{ dev=f.CallIntMethodA(env,ev,mid(env,ev,MID.motion,'getDeviceId','()I'),np());
        if(f.ExceptionCheck(env)){ f.ExceptionClear(env); dev=-1; } }catch(_){ dev=-1; }
       if(dev>=0){ if(S.mdev>=0&&S.mdev!==dev)clearHeld(false); S.mdev=dev; }
       var act=f.CallIntMethodA(env,ev,mid(env,ev,MID.motion,'getActionMasked','()I'),np());
       var bstate=f.CallIntMethodA(env,ev,mid(env,ev,MID.motion,'getButtonState','()I'),np());
       var ax=mid(env,ev,MID.motion,'getAxisValue','(I)F'), ar=a8();
       function axis(i){ ar.writeS32(i); return f.CallFloatMethodA(env,ev,ax,ar); }
       var rx=axis(27), ry=axis(28), vs=(act===8)?axis(9):0;   /* AXIS_RELATIVE_X/Y, AXIS_VSCROLL */
       if(f.ExceptionCheck(env)){ f.ExceptionClear(env); return false; }
       if(act===3){ clearHeld(); push(); kbPointer(env,false); return false; }   /* ACTION_CANCEL：系统收回触摸/捕获，旧 held 已不可信 */
       /* 鼠标位移：优先相对轴；老 Android / 注入事件没有相对轴时退回绝对坐标求差（上游 kbMotion），
          SOURCE_MOUSE_RELATIVE 的 x/y 本身就是位移。 */
       var dx=rx, dy=ry, relSrc=!!rel||(src&0x20004)===0x20004;
       if(!dx&&!dy&&(relSrc||act===7||act===2)){
        var mx=f.CallFloatMethodA(env,ev,mid(env,ev,MID.motion,'getX','()F'),np());
        var my=f.CallFloatMethodA(env,ev,mid(env,ev,MID.motion,'getY','()F'),np());
        if(f.ExceptionCheck(env)){ f.ExceptionClear(env); return false; }
        if(relSrc){ dx=mx; dy=my; S.abs=null; }
        else { if(S.abs){ dx=mx-S.abs[0]; dy=my-S.abs[1]; } S.abs=[mx,my]; }
       }else S.abs=null;
       var owned=mouseButtons(bstate);
       var now=Date.now();
       if(act===8&&vs){ if(vs>0)S.wheelUp=now+120; else S.wheelDn=now+120; }
       if(!S.used&&acceptsInput()&&(owned||dx||dy))S.used=true;
       push();
       if(!S.active){
        kbPointer(env,false);
        return false;
       }
       if(dx||dy){
        S.msx+=dx; S.msy+=dy;
        S.mem.add(KMO.msx).writeDouble(S.msx);
        S.mem.add(KMO.msy).writeDouble(S.msy);
       }
       kbPointer(env,true,!relSrc);
       return true;
      }
      /* ---------------- 生命周期 ---------------- */
      function fail(why){ S.state='failed'; S.why=why; log(L,{error:why}); return {ok:false,why:why}; }
       function applySettings(s){
        if(!s||typeof s!=='object')return S.cfg;
        for(var k in S.cfg)if(Object.prototype.hasOwnProperty.call(s,k)&&typeof s[k]==='number'&&isFinite(s[k]))S.cfg[k]=s[k];
        /* 键位页写的是数值键码（gfx 只收数字）：kbm_<action> = Android keycode / 900-901 / -1(None)。
           数字键先铺底，下面的 s.keybinds（上游的 "W,Up" 全表格式）再整表覆盖。 */
        var kv=null,i,a,code,nm,kk;
        for(i=0;i<ACT.length;i++){
         a=ACT[i][0]; code=s['kbm_'+a];
         if(typeof code!=='number'||!isFinite(code))continue;
         if(!kv){
          kv={};
          if(S.keybinds&&typeof S.keybinds==='object')
           for(kk in S.keybinds)if(Object.prototype.hasOwnProperty.call(S.keybinds,kk))kv[kk]=S.keybinds[kk];
         }
         /* 1000 is the settings page's "reset this action" sentinel, not a key. Deleting the override
            restores the full multi-key default (e.g. switch_weapon's E,1,2,WheelUp,WheelDown). */
         if(code===1000){delete kv[a];continue;}
         nm=(code<0)?'none':keyName(code);
         if(nm)kv[a]=nm;
        }
        if(kv)S.keybinds=kv;
        if(s.keybinds&&typeof s.keybinds==='object'&&!Array.isArray(s.keybinds)){
         S.keybinds={};
         for(var j in s.keybinds)if(Object.prototype.hasOwnProperty.call(s.keybinds,j)&&typeof s.keybinds[j]==='string')S.keybinds[j]=s.keybinds[j];
       }else if(s.keybinds===null)S.keybinds=null;
       S.gen++; binds();
       if(S.mem)push();
       return S.cfg;
      }
      function install(){
       if(S.mem)return {ok:true,why:'already'};
       resetInput();
       S.focused=true;   /* enabling from the in-game settings menu: assume focused until ga_onWindowFocusChangedNative says otherwise */
       KBCAP.off=false; KBCAP.miss=0; KBCAP.fail=0;
       if(typeof Process==='undefined'||typeof Memory==='undefined'||typeof Interceptor==='undefined')return fail('no-frida');
       var mod=Process.findModuleByName('libgame.so');
       if(!mod)return fail('no-libgame');
       if(typeof CModule!=='function')return fail('no-cmodule');
       var img=mod.base, mem=Memory.alloc(KMO.size), cm=null;
       mem.writeByteArray(new Uint8Array(KMO.size));
       mem.add(KMO.img).writePointer(img);
       try{ cm=new CModule(KBM_C,{km:mem}); }
       catch(e){ return fail('cmodule-failed: '+String((e&&e.message)||e).slice(0,160)); }
       var need=['kbm_pad_leave','kbm_stat_enter','kbm_stat_leave','kbm_look_enter','kbm_look_leave','kbm_type_enter','kbm_type_leave','kbm_key_enter','kbm_key_leave'];
       var miss=[],i;
       for(i=0;i<need.length;i++)if(!cm[need[i]])miss.push(need[i]);
       if(miss.length)return fail('cmodule-missing: '+miss.join(','));
      var hooks=[];
      function attach(at,spec){ hooks.push(Interceptor.attach(img.add(at),spec)); }
       try{
       attach(A.pad,{onLeave:cm.kbm_pad_leave});
       attach(A.stat,{onEnter:cm.kbm_stat_enter,onLeave:cm.kbm_stat_leave});
        attach(A.look,{onEnter:cm.kbm_look_enter,onLeave:cm.kbm_look_leave});
         attach(A.type,{onEnter:cm.kbm_type_enter,onLeave:cm.kbm_type_leave});
        attach(A.prompt,{onEnter:cm.kbm_key_enter,onLeave:cm.kbm_key_leave});
        attach(A.keydown,{onEnter:function(a){ keepTarget(a[0],a[1],a[2]); this.took=onKey(a[0],a[3],true); },
                          onLeave:function(r){ if(this.took)r.replace(1); }});
        attach(A.keyup,{onEnter:function(a){ keepTarget(a[0],a[1],a[2]); this.took=onKey(a[0],a[3],false); },
                        onLeave:function(r){ if(this.took)r.replace(1); }});
        attach(A.touch,{onEnter:function(a){ keepTarget(a[0],a[1],a[2]); this.took=onMotion(a[0],a[3],false); },
                        onLeave:function(r){ if(this.took)r.replace(1); }});
        attach(A.focus,{onEnter:function(a){ try{ if(a[3].toInt32()===0){ S.focused=false; clearHeld(); push(); } else { S.focused=true; push(); } }catch(_){} }});
       }catch(e){
        for(i=0;i<hooks.length;i++){ try{hooks[i].detach();}catch(e2){ log(L,{detach:String(e2).slice(0,80)}); } }
        return fail('attach-failed: '+String((e&&e.message)||e).slice(0,160));
       }
       S.mem=mem; S.cm=cm; S.hooks=hooks; S.why='ready'; S.state='ready';
       S.timer=setInterval(function(){ if(S.errs<50){ try{ push(); }catch(e){ S.errs++; log(L,{push:String(e).slice(0,120)}); } } },100);
       S.bindsGen=-1; S.txtGen=-1; texts();
       push();
       log(L,{msg:'keyboard+mouse armed',img:img.toString(),hooks:hooks.length});
       return {ok:true,why:'ready'};
      }
      function stop(){
       if(!S.mem&&!S.hooks.length&&S.state==='off')return {ok:true,why:'off'};
       if(target.thiz&&KBCAP&&(KBCAP.on||KBCAP.ptr===0)){
        try{ var env=envNow(); if(env)kbPointer(env,false); }catch(e){ capErr(e); }
       }
       if(S.timer){ clearInterval(S.timer); S.timer=0; }
       for(var i=0;i<S.hooks.length;i++){ try{S.hooks[i].detach();}catch(e){ log(L,{detach:String(e).slice(0,80)}); } }
       S.hooks=[]; S.mem=null; S.cm=null; S.state='off'; S.why='off'; S.active=false; S.lastActive=false; S.focused=false;
        S.txtGen=-1;
       resetInput();
       log(L,{msg:'keyboard+mouse off'});
       return {ok:true,why:'off'};
      }
       /* 唯一的入口：显式打开才 attach。默认（labKbmOn 不是 true、也没传 enable、或设置里
          keyboard_mouse=0）什么都不做。设置页打开键盘后由 labgfx 的 kbmSync 传 enable:true。 */
      function boot(opts){
       opts=opts||{};
       if(opts.settings)applySettings(opts.settings);
       var want=(opts.enable!==undefined)?!!opts.enable:(globalThis.labKbmOn===true);
       if(!want){ S.state='off'; S.why='off'; return {ok:false,why:'off'}; }
       if(num('keyboard_mouse',0)===0){ S.state='off'; S.why='disabled-in-settings'; return {ok:false,why:'disabled-in-settings'}; }
        return install();
      }
      function status(){
        var m=S.mem;
        return {state:S.state,why:S.why,armed:!!S.mem,hooks:S.hooks.length,active:S.active,used:S.used,focused:S.focused,
                capture:!!KBCAP.on,pointerType:KBCAP.ptr,
                held:Array.from(S.held),blocked:Object.keys(S.blocked),cfg:S.cfg,binds:binds(),errs:S.errs,
                nMerge:m?m.add(KMO.n_merge).readS32():0,nStat:m?m.add(KMO.n_stat).readS32():0,
                nType:m?m.add(KMO.n_type).readS32():0,gameType:m?m.add(KMO.last_type).readS32():0};
      }
        return {boot:boot,install:install,stop:stop,status:status,applySettings:applySettings,setMenu:setMenu,
                ACT:ACT,canon:canon,show:show,prompt:prompt,KC:KC,KEY:KEY,keyName:keyName,keyCode:keyCode,
                parseBinds:parseBinds,binds:binds,acceptsInput:acceptsInput,keyInput:keyInput,mouseButtons:mouseButtons,
                 texts:texts,
                padState:padState,look:look,press:press,push:push,A:A,KMO:KMO,clearHeld:clearHeld,cursorWanted:cursorWanted};
     })();
    }
