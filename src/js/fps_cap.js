    /* labfps：让「帧率上限」真正生效（老外 wzm_android.js:1615-1665 的运行期块；证据见 docs/reverse/FPS-CAP.md）。
       目标帧率唯一来源 = settings 的 fps_limit（夹到 30..120）：冷启动的 gfx 由 labgfx
       （settings_runtime.js）统一读一次盘后传进来（labGfxBootGfx / labFps.apply；
       还没到就走 labFpsPendingGfx）—— 本块自己不再读 local-settings.json，每拍不读盘。
       0x209f6f0 调用前把 img+0x567e3e4 写成本值、x19 也改成它；只在返回地址 == base+0x1449cec 时动手，
       引擎别处调用同一函数一律不碰。不再改 0x29afb6c（setScreenRefreshRate）：真机实测把刷新率也压到
       fps_limit（60）会让面板从 120 Hz 切到 60 Hz，退局回大厅时多一次显示模式切换，大厅 UI 明显变慢
       （2026-12-14 设备实测 mActiveSfDisplayMode 被压到 60；只留帧率目标、面板仍 120 Hz）。
       frame_gen 本轮只读：暴露 globalThis.labFrameGenOn，插帧在 vk 层，另立任务。
       装载失败只 log 一次、不重试；偏移/版本不符时 state='error' 并保留原值。 */
    /* 对局标记（跨 UI VM）：桥看到 local-play:started 就置位，回到大厅（正常 boot-ok）清掉，
       并把标记追加到下次重建的预载 Lua。局内 UI VM 重建时 CONDITIONS.InGame 还可能为 false，
       这个标记是唯一可靠的“当前在对局里”。 */
    try{
     if(typeof result==='string'){
      if(result.indexOf('local-play:started:true')===0)globalThis.labInMatch=1;   /* false:<err> 不能置对局标记 */
      /* 局内最小泵也返回 boot-ok:in-match：它不是“回到大厅”，不能清标记，
         否则键鼠合入条件 active 永远为假（真机就是键盘鼠标完全没反应）。 */
      else if(result.indexOf('boot-ok:')===0&&result!=='boot-ok:in-match'){
       globalThis.labInMatch=0;
       /* 之前只往 labSettingsLua 里追加 __labInMatch=1、从不撤回：回大厅后新 UI VM 会拿着这个
          过期的 1 误判成局内（lab_boot 装最小泵，不恢复页面 → 模式按钮失效、人物不显示，
          要等下一次 VM 重建才恢复）。回大厅时把这一句撤掉。 */
       if(typeof globalThis.labSettingsLua==='string')globalThis.labSettingsLua=globalThis.labSettingsLua.replace(';rawset(_G,"__labInMatch",1)','');
      }
     }
     if(globalThis.labInMatch&&typeof globalThis.labSettingsLua==='string'&&globalThis.labSettingsLua.indexOf('__labInMatch')<0)
      globalThis.labSettingsLua+=';rawset(_G,"__labInMatch",1)';
    }catch(e){}
    if(!globalThis.labFpsArmed){
     globalThis.labFpsArmed=1;
     globalThis.labFps={state:'pending',target:120,frameGen:false,error:''};
     (function(){
      const L='wzm-fps';
      const MIN=30,MAX=120,DEF=120;
      const S=globalThis.labFps;
      const clamp=function(v){v=Math.trunc(Number(v)||0);if(v<=0||v>MAX)v=DEF;if(v<MIN)v=MIN;return v;};
      /* 冷启动的 gfx 由 labgfx 统一读一次后给过来；它还没到就先用默认值，
         之后 apply() 会把存档值改上。本块不读盘。 */
      const init=globalThis.labGfxBootGfx;
      if(init&&typeof init==='object'){
       S.target=clamp(init.fps_limit===undefined?DEF:init.fps_limit);
       S.frameGen=!!Number(init.frame_gen||0);
      }
      globalThis.labFpsTarget=S.target;
      globalThis.labFrameGenOn=S.frameGen;
      log(L,{state:'init',target:S.target,frameGen:S.frameGen,src:init?'labgfx':'default'});
      /* gfx（JSON 对象；键 fps_limit / frame_gen）。由 clean_base 的单一 settings 路由调用；不在这里读盘。 */
      S.apply=function(g){
       if(!g)return;
       if(g.fps_limit!==undefined){const v=clamp(g.fps_limit);if(v!==S.target){S.target=v;globalThis.labFpsTarget=v;log(L,{target:v});}}
       if(g.frame_gen!==undefined){const on=!!Number(g.frame_gen);if(on!==S.frameGen){S.frameGen=on;globalThis.labFrameGenOn=on;log(L,{frameGen:on});}}
      };
      /* 钩子只在 JS 定时器线程装一次：Interceptor.attach 会暂停其它线程，泵的 NativeCallback 里装容易卡死。 */
      setTimeout(function(){
       try{
        if(typeof Interceptor==='undefined'||typeof Interceptor.attach!=='function')throw Error('Interceptor unavailable');
        const B=Process.getModuleByName('libgame.so').base;
        const CALL=B.add(0x209f6f0),RA=B.add(0x1449cec),T=B.add(0x567e3e4);
        var logs=0;
        Interceptor.attach(CALL,{onEnter:function(){
         if(!this.returnAddress.equals(RA))return;
         const want=S.target;
         const game=T.readS32();
         if(game!==want&&logs++<20)log(L,{game:game,set:want});
         T.writeS32(want);
         this.context.x19=ptr(want);
        }});
        S.state='hooked';
        log(L,{state:'hooked',target:S.target,frameGen:S.frameGen});
       }catch(e){
        S.state='error';
        S.error=String(e&&e.message||e).slice(0,160);
        log(L,{hookError:S.error});
       }
      },0);
     })();
    }
    if(globalThis.labFpsPendingGfx){try{globalThis.labFps.apply(globalThis.labFpsPendingGfx);}catch(_){}globalThis.labFpsPendingGfx=null;}
