/* oldmap_install.js —— LAB_OLDMAP 门控下的四段 JS（拼进泵分派里的受控块）。
 *
 * 本文件是这四段的唯一来源：tools/clean_base.py 的 _oldmap_segment() 直接读它（:273-286），
 * splice_js(oldmap=True) 按下面的 __SEG__ 标记切片后拼进泵函数体（labjs → labom →
 * labompatch → labominstall，:461-464）。改这里就等于改产物；构建/门禁照旧走
 * python tools/check.py 与 tools/pack.py，不要手改 unpacked/harness/*。
 * 段的边界是一行 __SEG__:<常量名>__ 标记（标记本身不进入段内容）：
 *   段 = 标记之后、直到下一个标记之前的全部字节，含段首/段尾换行，与 clean_base 的切片逐字节一致。
 * 证据等级：各段注释逐条标了 static 来源与 runtime 记录（设备结论见 CHANGELOG）。
 */
/*__SEG__:JS_LABJS__*/
    /* 受控 JS 拼接点（tools/clean_base.py 的 splice_js 生成；别手改，重复运行不会重复插）：
       Lua 侧通过现有消息通道（泵返回值）发 'labjs:<文本>'，这里把它追加写进
       /sdcard/Android/media/com.activision.callofduty.wzm310x/labjs.txt。
       分派照抄上一行 settings-save；落盘也照它：泵里只进内存缓冲，200 ms 内的多拍
       合并成一次 open('a')+write —— 泵在引擎线程上，不在泵里做 FUSE 写。 */
    if(status===0&&result.startsWith('labjs:')){
     try{
      if(!globalThis.labJsSink)globalThis.labJsSink=(function(){
       const path='/sdcard/Android/media/com.activision.callofduty.wzm310x/labjs.txt';
       let buf='',timer=0,writes=0;
       function flush(){
        timer=0;
        if(!buf)return;
        const t=buf;buf='';
        try{const f=new File(path,'a');f.write(t);f.close();globalThis.labJsWrites=++writes;}
        catch(e){globalThis.labJsError=String(e).slice(0,120);log('labjs-write-error',{e:String(e).slice(0,120)});}
       }
       return {path:path,push:function(s){buf+=s;if(!timer)timer=setTimeout(flush,200);}};
      })();
      globalThis.labJsSink.push(String(result.slice(6))+String.fromCharCode(10));
      result='labjs-ack';
     }catch(e){result='labjs-error:'+String(e).slice(0,60);}
    }
/*__SEG__:JS_OLDPMAPS__*/
    /* B1：经典地图已装探测（tools/clean_base.py 的 splice_js 生成；别手改）。 */
    if(!globalThis.labOmProbe){
     globalThis.labOmProbe=(function(){
      const REFS=['mp_mgl_shipment_iw9','mp_mgl_luxury','mp_scrapyard_mobile','mp_mgl_favela_alt','mp_mgl_nuketown'];
      /* Nuketown reuses Hardhat's engine entry: its 4.0.0 zone and Hardhat's stream pack are the install witness. */
      const NK_FILES=['mp_mgl_nuketown.ff','ww_mp_mgl_hardhat.xpak','ww_mp_mgl_hardhat-00000.xsub'];
      /* 三个 root：前两个是引擎真正会读的位置（老外装在私有的 files/zone）；
         第三个是 /sdcard/Android/media/<pkg>/zone，adb 可直接写，用来离线验证这段探测本身。 */
      const ROOTS=['/data/user/0/com.activision.callofduty.wzm310x/files/',
                   '/sdcard/Android/data/com.activision.callofduty.wzm310x/files/',
                   '/sdcard/Android/media/com.activision.callofduty.wzm310x/'];
      let acc=null,accErr='';
      try{acc=new NativeFunction(Process.getModuleByName('libc.so').getExportByName('access'),'int',['pointer','int']);}
      catch(e){accErr=String(e).slice(0,120);}
      const stash={};
      function exists(p){
       if(acc){try{const s=stash[p]||(stash[p]=Memory.allocUtf8String(p));if(acc(s,0)===0)return true;}catch(e){}}
       try{const f=new File(p,'r');f.close();return true;}catch(e){return false;}
      }
      function sizeOf(p){try{const f=new File(p,'rb');f.seek(0,File.SEEK_END);const n=Number(f.tell());f.close();return n;}catch(e){return -1;}}
      /* otherwzm js.js:63-73,10290: Bitvela (3.9.0 conversion) ships its own shaders. A legacy/stub
         techsets file of ~9 KB hangs at match start; only the real >=1 MiB _default zone is safe to offer. */
      const BITVELA='mp_mgl_favela_alt',BITVELA_TS='techsets_mp_mgl_favela_alt_default.ff',BITVELA_MIN=1048576;
      const report={t:0,acc:!!acc,accErr:accErr,roots:ROOTS,found:[],packs:{},hits:{},blocked:{},bitvelaTs:-1,variant:''};
      function probe(){
  /* labOmExists 的路径缓存必须在每次探测前清空，否则新装的图会被旧的「不存在」结果挡住。 */
  {const _c=globalThis.labOmExistsCache;if(_c)_c.clear();}
       report.t=Date.now();
       report.found.length=0;
       report.packs={};report.hits={};
       report.blocked={};report.bitvelaTs=-1;report.variant='';
       report.variant=globalThis.labOmShaderVariant||'';
       if(!report.variant)try{report.variant=File.readAllText(ROOTS[1]+'wzm_shadervariant.txt').trim();}catch(e){}
       for(const r of REFS){
        const names=r==='mp_mgl_nuketown'?NK_FILES:[r+'.ff','srv_'+r+'.ff',r+'.xpak'];
        let ok=false,hit='';
        for(const rt of ROOTS){
         if(!names.every(function(n){return exists(rt+'zone/'+n);}))continue;
         if(r===BITVELA){
          const n=sizeOf(rt+'zone/'+BITVELA_TS);report.bitvelaTs=n;
          if(n<BITVELA_MIN){report.blocked[r]='BITVELA_SHADERS_INCOMPLETE';continue;}
          /* runtime（otherwzm 2026-12-28）：nonbindless 设备加载该图自带 shader 会 DEVICE_LOST。
             变体在 shader zone 首次打开时才知道；写入标记，确认前及 nonbindless 时不开放。 */
          if(!report.variant){report.blocked[r]='BITVELA_VARIANT_UNKNOWN';continue;}
          if(report.variant.indexOf('nonbindless')>=0){report.blocked[r]='BITVELA_NONBINDLESS';continue;}
         }
         ok=true;hit=rt;break;
        }
        if(ok){delete report.blocked[r];report.found.push(r);report.packs[r]=true;report.hits[r]=hit;}
       }
       globalThis.ProjectWZMOldMapsFound=report.found.slice();
       globalThis.ProjectWZMOldMapsBlocked=Object.assign({},report.blocked);
       globalThis.labOmProbeReport=report;
       return report;
      }
      return {probe:probe,report:report};
     })();
     setTimeout(function(){try{globalThis.labOmProbe.probe();}catch(e){}},1500);
    }
/*__SEG__:JS_OLDMAP_PATCH__*/
    /* otherwzm wzm_android.js 2026-12-28 [oldmap] OMV：记录引擎实际请求的 techsets shader 变体。
       与地图安装器分开挂接，因为只有贫民窟时它还不能进入已装地图运行块；下次启动由探针决定是否开放。
       static：加载函数 0xfca1e0 的第一个参数是 techsets zone 名。runtime：其它实现验证过变体可在该调用取得。 */
    if(!globalThis.labOmVariantHooked&&globalThis.labOmOn!==false&&typeof Interceptor==='object'&&Interceptor.attach){
     globalThis.labOmVariantHooked=1;
     setTimeout(function(){
      try{
       const VFILE='/sdcard/Android/data/com.activision.callofduty.wzm310x/files/wzm_shadervariant.txt';
       const VB=Process.getModuleByName('libgame.so').base;
       const h=Interceptor.attach(VB.add(0xfca1e0),{onEnter(a){
        try{
         const n=(a[0].readCString(64)||'').replace(/[^\x20-\x7e][\s\S]*$/,'');
         const m=/^techsets_code_(?:post_gfx|reloadable)_([a-z0-9]+)$/.exec(n);
         if(!m)return;
         h.detach();
         if(m[1]===globalThis.labOmShaderVariant)return;
         const variant=m[1];globalThis.labOmShaderVariant=variant;
         /* File I/O must stay off the engine's zone loader. */
         setTimeout(function(){
          try{File.writeAllText(VFILE,variant);log('wzm-oldmap',{msg:'shader variant '+variant});}
          catch(e){log('wzm-oldmap',{error:'shader marker: '+String(e).slice(0,120)});}
         },0);
        }catch(e){try{h.detach();}catch(_){}log('wzm-oldmap',{error:'shader variant: '+String(e).slice(0,120)});}
       }});
      }catch(e){log('wzm-oldmap',{error:'shader variant hook: '+String(e).slice(0,120)});}
     },0);
    }

    /* B4：经典地图运行期补丁（老外 js:3740-3912；方案见 docs/reverse/OLDMAP-RUNTIME-PORT.md §2）。
       只在 B1 判定「至少一张图已装」时挂钩：ProjectWZMOldMapsFound 为空时这一段每拍
       只做一次属性读，零 hook、零定时器。总开关 globalThis.labOmOn（默认 true）。 */
    if(!globalThis.labOmPatchArmed&&globalThis.labOmOn!==false){
     var labOmFound=globalThis.ProjectWZMOldMapsFound;
     if(labOmFound&&labOmFound.length){
      globalThis.labOmPatchArmed=1;
      /* Runtime hooks are fixed at boot. A map installed later becomes active after the restart promised by the UI. */
      globalThis.labOmRuntimeRefs=labOmFound.slice();
      setTimeout(function(){
       const MEDIA='/sdcard/Android/media/com.activision.callofduty.wzm310x/';
       let st=globalThis.labOmPatch;
       if(!st)st=globalThis.labOmPatch={refs:[],phase:'init',err:'',tick:null,stats:null,setNuketown:null,cm:null,OM:null,ENT:null,OO:null,TSN:null,NKL:null};
       try{
        const refs=(globalThis.ProjectWZMOldMapsFound||[]).slice();
        st.refs=refs;
        if(!refs.length)throw Error('no converted map');
        if(typeof CModule!=='function'||typeof Interceptor.replaceFast!=='function')throw Error('CModule/replaceFast unavailable');
        let CFG={};try{CFG=JSON.parse(File.readAllText(MEDIA+'labOm.json'))||{};}catch(_){CFG={};}
        const B=Process.getModuleByName('libgame.so').base;
        /* 老外 dir 只有 files/zone；我们的 B1 允许三个 root，用命中的那个（否则用引擎私有目录）。 */
        const ROOT=(function(){try{const r=globalThis.labOmProbeReport;const h=(r&&r.hits)?(r.hits[refs[0]]||''):'';if(h)return h;}catch(_){}return '/data/user/0/com.activision.callofduty.wzm310x/files/';})();
        const libc=Process.getModuleByName('libc.so');
        let acc=null;try{acc=new NativeFunction(libc.getExportByName('access'),'int',['pointer','int']);}catch(_){}
        /* 内联 exists（labOm 前缀）：libc access 优先，File 兜底（和 B1 同一套判定）。 */
        /* P6：zone/ 的存在性判定原先**每次调用**都走一次 libc access() —— 那是 FUSE 往返，且发生在引擎线程
           （进图/回大厅的窗口里）。这里按路径缓存：同一路径只判一次。
           失效方式：probe() 每次跑都把缓存清空，所以装完新图/再探测后仍然重新判，语义不变。证据等级 static。 */
        const OMEX=(globalThis.labOmExistsCache=globalThis.labOmExistsCache||new Map());
        function labOmExists(p){
         const c=OMEX.get(p);
         if(c!==undefined)return c;
         let r;
         if(acc){try{r=acc(Memory.allocUtf8String(p),0)===0;}catch(_){r=undefined;}}
         if(r===undefined){try{const f=new File(p,'r');f.close();r=true;}catch(_){r=false;}}
         OMEX.set(p,r);
         return r;
        }
        /* 内联 dvScan/dvWrite（labOm 前缀）：engine dvar 注册表 img+0x626ccd8，0x36fc 桶（foreign js:717，static）。 */
        /* 单桶定位 Umbra 的 dvar 节点（static）：ABI dvar_bucket_table=0x626ccd8 / dvar_node_array=0x62543d0 /
           dvar_init_word=0x6413140；hash 0xa4a924fe160f08c6 % 0x36fc = 254（常量，audit_oldmap_relay.py 每次重算）；
           节点 +0x08 = 链内 next、+0x15 = 类型。桶链与就绪判据照 br_infil.js:51-66 的既有写法。
           为什么不做全表扫：0x36fc 个桶 + 每节点 readU64().toString(16) + Map，跑在引擎线程的泵里；
           而同一 hash 只会落在它自己的桶上。节点指针也不跨节拍缓存 —— 注册表重建后旧指针就是 use-after-free。 */
        const DV_TAB=B.add(0x626ccd8),DV_BUCKET=254,DV_KEY=uint64('0xa4a924fe160f08c6');
        function labOmDvReady(){
         /* 0x14408e0 把 init_word+2 置 1，并按 0x30e0 项填满池指针；头尾都非空 = 填充已完成。 */
         if(B.add(0x6413140).add(2).readU8()!==1)return false;
         if(B.add(0x62543d0).readPointer().isNull())return false;
         return !B.add(0x62543d0+0x30df*8).readPointer().isNull();
        }
        /* P1a 的观测出口：单桶定位本身没有日志，出问题时只能靠这几个计数判「桶号错」还是「节点不在」。放在 globalThis 上是为了让 stats() 能读到。证据等级 static。*/
         const DVN=(globalThis.labOmDv=globalThis.labOmDv||{ready:0,found:0,miss:0,walk:0});
         function labOmDvFind(){
         if(!labOmDvReady()){DVN.ready++;return null;}
         let p=DV_TAB.add(DV_BUCKET*8).readPointer(),g=0;
         while(!p.isNull()&&g++<64){
          DVN.walk++;if(p.readU64().compare(DV_KEY)===0){DVN.found++;return p;}
          p=p.add(8).readPointer();
         }
         DVN.miss++;
         return null;
        }
        function labOmDvWrite(d,val){
         const ty=d.add(0x15).readU8(),cur=d.add(0x28),lat=d.add(0x38);
         if(ty===1){const f=Math.fround(Number(val));if(cur.readFloat()===f)return 0;
          if(lat.readU32()===cur.readU32())lat.writeFloat(f);cur.writeFloat(f);return 1;}
         if(ty===0){const nv=Number(val)?1:0;if(cur.readU8()===nv)return 0;
          if(lat.readU8()===cur.readU8())lat.writeU8(nv);cur.writeU8(nv);return 1;}
         if(ty===5||ty===9){const nv=Math.trunc(Number(val));
          if(ty===9){const cnt=d.add(0x18).readU32();if(nv<0||nv>=cnt)return -2;}
          else if(nv<d.add(0x18).readS32()||nv>d.add(0x1c).readS32())return -2;
          if(cur.readS32()===nv)return 0;
          if(lat.readU32()===cur.readU32())lat.writeS32(nv);cur.writeS32(nv);return 1;}
         return -3;
        }
        const zero=(n)=>{const p=Memory.alloc(n);p.writeByteArray(new Uint8Array(n).buffer);return p;};
        const OM=zero(192),OO=zero(16),ENT=zero(0x80*8),TSN=zero(32),NKL=zero(16);   /* OM: 0 entries answered, 1 bad material pointers, 2 decals filled, 3 decals skipped, 4 last bad pointer, 5 techsets names swapped */
        const NK_ON=refs.indexOf('mp_mgl_nuketown')>=0;
        TSN.writeUtf8String('mp_mgl_crash2');
        refs.forEach((r,i)=>{ENT.add(0x80*i).writeUtf8String('zone/'+r+'.ff');ENT.add(0x80*i+0x50).writeU8(1);});
        const cm=new CModule(`/*__C_INCLUDE__:oldmap_hooks.c__*/`,{OM,ENT,OO,TSN,NKL});
        NKL.writeU32(Number(globalThis.labNkWant)===1?1:0);
        OO.writePointer(Interceptor.replaceFast(B.add(0x194c58c),cm.om_decal));
        Interceptor.replaceFast(B.add(0xfc1420),cm.om_matidx);   /* computes the index itself (the original is only that division) */
        Interceptor.attach(B.add(0x1580c00),{onEnter:cm.om_entry_enter,onLeave:cm.om_entry_leave});
        if(String(CFG.oldmap_techsets)!=='0')Interceptor.attach(B.add(0xfe6a84),{onEnter:cm.om_ts_enter});   /* "oldmap_techsets": "0" = off */
        if(String(CFG.oldmap_cones)!=='1')Interceptor.attach(B.add(0xfd7938),{onEnter:cm.om_ls_enter,onLeave:cm.om_ls_leave});   /* "oldmap_cones": "1" keeps the converted cones */
        if(String(CFG.oldmap_allsurf)!=='0')Interceptor.attach(B.add(0x199a694),{onEnter:cm.om_vis_enter});   /* "oldmap_allsurf": "0" = off */
        if(String(CFG.oldmap_ncs)!=='0')Interceptor.attach(B.add(0x1450070),{onEnter:cm.om_ncs_probe});   /* [ncs] guests on converted maps; "oldmap_ncs": "0" = off */
        if(NK_ON){
         Interceptor.attach(B.add(0x1229f14),{onEnter:cm.om_nk_phys});
         if(B.add(0x2dd85e4).readU32()===0xd10283ff)Interceptor.attach(B.add(0x2dd85e4),{onEnter:cm.om_parts_enter});
        }
        /* Language zones: a missing "<lang>_<ref>" of a converted map is opened from eng_<ref> instead.
           "oldmap_langfallback": "0" turns it off. */
        let nz=0;const LZ={},LZlogged={},LANGFB=String(CFG.oldmap_langfallback)!=='0';
        const NKZ=Memory.allocUtf8String('mp_mgl_nuketown');
        Interceptor.attach(B.add(0xfca1e0),{onEnter(a){try{const n=(a[0].readCString(64)||'').replace(/[^\x20-\x7e][\s\S]*$/,'');
         if(NK_ON&&n==='mp_mgl_hardhat'&&NKL.readU32()){a[0]=NKZ;if(!LZlogged.nk){LZlogged.nk=1;log('wzm-oldmap',{msg:'Hardhat zone loads as Nuketown'});}return;}
         if(n.indexOf('techsets_mp_mgl_favela_alt_')===0&&n!=='techsets_mp_mgl_favela_alt_default'&&refs.indexOf('mp_mgl_favela_alt')>=0&&!labOmExists(ROOT+'zone/'+n+'.ff')){
          a[0]=LZ.bitvelaTs||(LZ.bitvelaTs=Memory.allocUtf8String('techsets_mp_mgl_favela_alt_default'));
          if(!LZlogged[n]){LZlogged[n]=1;log('wzm-oldmap',{msg:'zone '+n+' missing: using Bitvela default techsets'});}
          return;
         }
         if(LANGFB)for(const r of refs){
          if(n.length<=r.length+1||n.slice(-(r.length+1))!=='_'+r)continue;
          const lang=n.slice(0,n.length-r.length-1);
          if(!/^[a-z]{2,4}$/.test(lang)||lang==='eng'||lang==='ww'||lang==='srv')break;
          if(labOmExists(ROOT+'zone/'+n+'.ff')||!labOmExists(ROOT+'zone/eng_'+r+'.ff'))break;
          a[0]=LZ[r]||(LZ[r]=Memory.allocUtf8String('eng_'+r));
          if(!LZlogged[n]){LZlogged[n]=1;log('wzm-oldmap',{msg:'language zone '+n+' not converted: opened eng_'+r+' instead'});}
          break;
         }
         if(nz>=60)return;
         if(n.indexOf('techsets_')===0||refs.some(r=>n.indexOf(r)>=0)){nz++;log('wzm-oldmap',{zone:n,exists:labOmExists(ROOT+'zone/'+n+'.ff')});}}catch(_){}}});
        st.LZ=LZ;
        st.cm=cm;st.OM=OM;st.ENT=ENT;st.OO=OO;st.TSN=TSN;st.NKL=NKL;   /* GC roots：CModule/内存不能被回收 */
        st.setNuketown=function(on){NKL.writeU32(on?1:0);return {nkLive:NKL.readU32(),nkPhysFixed:NKL.add(8).readU64().toNumber()};};
        st.stats=function(){const u=(i)=>OM.add(8*i).readU64().toNumber();
         let g=null;try{g=globalThis.labGpuBatch&&globalThis.labGpuBatch.stats?globalThis.labGpuBatch.stats():null;}catch(_){}
         return{entries:u(0),badMaterialPtrs:u(1),lastBadPtr:'0x'+OM.add(32).readU64().toString(16),decalsFilled:u(2),decalsSkipped:u(3),techsetsSwapped:u(5),live:u(6),maxHi:u(7),ncsAnswered:u(11),matNotReady:u(12),matNull:u(13),matOverCap:u(14),visOverCap:u(15),nkLive:NKL.readU32(),nkPhysFixed:NKL.add(8).readU64().toNumber(),nkPartFixed:u(16),nkPart:u(17),nkPartWas:u(18),nkPartNow:u(19),nkPartCalls:u(20),dv:globalThis.labOmDv||null,
          clamp:g?g.clamp:null,clampCount:g?g.clampCount:0,clamped:g?g.clamped:0,clampRejected:g?g.clampRejected:0,clampAllocFailures:g?g.clampAllocFailures:0};};
        let forced=false,saved=1,nextU=0,nextL=0,nextS=0,luxLast='',stLast='';
        st.tick=function(){try{
         const now=Date.now();
         if(now>=nextU){nextU=now+500;
          if(String(CFG.oldmap_umbra)!=='1'){
           const live=OM.add(48).readU64().toNumber();
           if(live===1){
            /* 每节拍重新定位（就绪判据 + 单桶），不缓存节点指针。 */
            const un=labOmDvFind();
            if(un){const cur=un.add(0x28).readS32();
             if(!forced){saved=cur;forced=true;}
             if(cur!==0&&labOmDvWrite(un,0)>0)log('wzm-oldmap',{msg:'Umbra portal culling off for the converted map',was:cur});}
           }else if(live===2&&forced){
            const un=labOmDvFind();
            forced=false;
            if(un&&labOmDvWrite(un,saved)>0)log('wzm-oldmap',{msg:'Umbra portal culling restored',value:saved});
           }else if(live!==2){
            if(live===0)forced=false;
           }
          }
         }
         if(now>=nextL){nextL=now+5000;
          const u=(i)=>OM.add(8*i).readU64();const cones=u(8).toNumber(),calls=u(9).toNumber(),r=u(10);
          const t=cones+'/'+(calls>0);
          if(t!==luxLast){luxLast=t;log('wzm-oldmap',{msg:'Luxury fixes',conesOff:cones,allSurfacesCalls:calls,lastRange:r.and(0xffffffff).toNumber()+'..'+r.shr(32).toNumber()});}
         }
         if(now>=nextS){nextS=now+10000;
          const s=st.stats();
          /* 材质索引回退是「乱码/贴图错」的头号嫌疑：分桶与 clamped 一样只在首次/倍增时记一条，
             完整 lastBadPtr/计数在日志对象里，不增加每拍工作。 */
          const t=JSON.stringify([s.techsetsSwapped,s.entries>0,Math.floor(Math.log2(1+s.badMaterialPtrs)),Math.floor(Math.log2(1+s.matNotReady)),Math.floor(Math.log2(1+s.matNull)),Math.floor(Math.log2(1+s.matOverCap)),s.decalsFilled,s.decalsSkipped,s.clamp,s.clampCount>0,Math.floor(Math.log2(1+s.clamped)),s.clampRejected,s.ncsAnswered,s.visOverCap>0,s.nkLive,s.nkPhysFixed>0,s.nkPartFixed]);
          if(t!==stLast){stLast=t;log('wzm-oldmap',s);}
         }
        }catch(e){st.err=String(e).slice(0,160);}};
st.phase='hooked';
        log('wzm-oldmap',{msg:refs.length+' converted map(s) installed for the Multiplayer list',maps:refs});
       }catch(e){
        st.phase='error';st.err=String(e&&e.message||e).slice(0,200);
        try{log('wzm-oldmap',{error:st.err});}catch(_){}
       }
      },0);
     }
    }
    if(globalThis.labOmPatch&&globalThis.labOmPatch.tick){
     /* 这里原来是空 catch —— labOmPatch.tick 一旦抛错就完全静默（每拍都抛也看不出来）。
        不动 try 的存在，只把失败记进 st 并只打一次日志（泵里每拍都跑，不能刷屏）。证据等级 static。 */
     try{globalThis.labOmPatch.tick();}
     catch(e){const p=globalThis.labOmPatch;if(p&&!p.patchErr){p.patchErr=String(e&&e.message||e).slice(0,160);
      log('wzm-oldmap',{msg:'labOmPatch.tick threw (was silent)',error:p.patchErr});}}
    }
/*__SEG__:JS_OLDMAP_INSTALL__*/
    /* 第四段 JS（B2+B3）：经典地图安装器 —— 老外 OMI 段的移植（拼接仍是 clean_base.py 的 splice_js 做的）。
       逐字来源：work/tmp/foreign_new/wzm_android.js 2817-2940（"[oldmap] install on the phone"）。
       只做三处适配，其余照抄（名字、顺序、失败路径都不动）：
         A. bundle.omc -> 本段内联的 OMC（C 源码与 work/tmp/foreign_new/omc.txt 逐字节相同，
            只在两处下载里各加两行「低速中止」，解决的是「连着但一个字节也不来」的卡死）。
         B. on('oldmapinst')（老外的 wzm_safe.json 测试开关）-> 我们的触发：泵把页面标记交回来时发
            'labominstall:<ref>'；globalThis.labOmOn===false 时整段停用。
         C. UPD_BASE（GitHub 直链）-> labOmUrls()：gh-proxy 镜像优先、直连兜底的顺序表，
            设备上 /sdcard/Android/media/<pkg>/labmirror.txt 写 0/1/2 换首选（2 = 直连）。
       另外两处是我们这边必须有的，不是改老外逻辑：
         D. omFetch()：老外只发一条 G 行，连不上就挂到 curl 的 600 s 超时；这里按 labOmUrls()
            逐条重发，命中即停（C 侧见到同尺寸同 SHA-1 的文件直接返回，不会重复下载）。
         E. tick(L)：每 500 ms 把进度推给 UI Lua（_G.ProjectWZMOldMapState），并把已装清单
            （_G.ProjectWZMOldMapsFound）推给 lab_boot 的 mergeMapPacks —— 不推这份清单，
            装完的地图不会进多人列表，页面也一直显示「未安装」。
       证据等级：static（老外发布源码；本包 libgame.so 与 ref/libs 同 sha256，偏移照搬）。 */
    if(!globalThis.labOmInstall){
     globalThis.labOmInstall=(function(){
      'use strict';
      /* 路径：老外的 dir —— 游戏自己的 files/。装进去的 zone 引擎下一局直接读。 */
      var D='/sdcard/Android/data/com.activision.callofduty.wzm310x/files/';
      var MEDIA='/sdcard/Android/media/com.activision.callofduty.wzm310x/';
      /* 自家仓库优先（含过滤后的地图目录与配方包）；外方最新 release 仅作可用性兜底。 */
      var SELF='https://raw.githubusercontent.com/BroNekoX/Open-WZM-Next-3.10/main/maps/';
      var UPSTREAM='https://github.com/Warzone-Mobile-Recompiled/wzm-releases/releases/latest/download/';
      var REPOS=[SELF,UPSTREAM];
      var MIRRORS=['https://gh-proxy.com/','https://gh-proxy.org/',''];
      function labOmMirrorIdx(){
       var m=globalThis.labOmMirror;
       if(typeof m==='number'&&m>=0&&m<MIRRORS.length)return m;
       /* 设备端开关：/sdcard/Android/media/<pkg>/labmirror.txt 写 0/1/2（0=gh-proxy.com，1=gh-proxy.org，2=直连） */
       try{
        var t=String(File.readAllText(MEDIA+'labmirror.txt')||'').replace(/\s+/g,'');
        var k=+t;
        if(k>=0&&k<MIRRORS.length)return k;
       }catch(_e){}
       return 0;
      }
      /* 首选镜像排第一，其余镜像兜底，直连永远最后 */
      function labOmPrefs(){
       var k=labOmMirrorIdx(),out=[MIRRORS[k]],i;
       for(i=0;i<MIRRORS.length;i++)if(i!==k&&MIRRORS[i]!=='')out.push(MIRRORS[i]);
       if(MIRRORS[k]!=='')out.push('');
       return out;
      }
      function labOmUrls(name){
       var out=[],prefs=labOmPrefs(),i,j;
       for(i=0;i<prefs.length;i++)for(j=0;j<REPOS.length;j++)out.push(prefs[i]+REPOS[j]+name);
       return out;
      }
      var LC=Process.getModuleByName('libc.so');
      var LB=Process.getModuleByName('libgame.so').base;
      function cfn(n,r,a){return new NativeFunction(LC.getExportByName(n),r,a);}
      var c_access=cfn('access','int',['pointer','int']);
      var c_rename=cfn('rename','int',['pointer','pointer']);
      var c_mkdir=cfn('mkdir','int',['pointer','int']);
      var c_unlink=cfn('unlink','int',['pointer']);
      var c_statvfs=cfn('statvfs','int',['pointer','pointer']);
      var c_stat=cfn('stat','int',['pointer','pointer']);
      var c_opendir=cfn('opendir','pointer',['pointer']);
      var c_readdir=cfn('readdir','pointer',['pointer']);
      var c_closedir=cfn('closedir','int',['pointer']);
      var omStBuf=Memory.alloc(256);
      /* libgame 自带的 libcurl：老外 curl 对象的同一组偏移 */
      var curl={
       init:new NativeFunction(LB.add(0x48abcf8),'pointer',[]),
       setP:new NativeFunction(LB.add(0x48df7a4),'int',['pointer','int','pointer']),
       setL:new NativeFunction(LB.add(0x48df7a4),'int',['pointer','int','int64']),
       perform:new NativeFunction(LB.add(0x48abe0c),'int',['pointer'])
      };
      var OODLE=LB.add(0x545d7c4);   /* OodleLZ_Decompress：14 参数，包装 0x22f4918 传 0x6d0d8 字节解码内存 */
      function exists(p){return c_access(Memory.allocUtf8String(p),0)===0;}
      function readText(p){try{return File.readAllText(p);}catch(_e){return null;}}
      function readJSON(p){var t=readText(p);if(t===null)return null;try{return JSON.parse(t);}catch(_e){return null;}}
      function writeFile(p,data){   /* 老外 writeFile：先写 .tmp 再 rename，半截文件顶不掉旧文件 */
       var t=p+'.tmp';
       var f=new File(t,'wb');f.write(data);f.flush();f.close();
       if(c_rename(Memory.allocUtf8String(t),Memory.allocUtf8String(p))!==0)throw Error('rename failed: '+p);
      }
      /* 运行时状态（老外的 OMI）。
         errRef = 这次失败属于哪个 ref 的请求。omRefNow 在没有 busy 时只能退回 doneRef.ref（上一次装完的图），
         没有 errRef 时页面把失败画到那一行，而真正失败的这一行永远停在 pending。 */
      var OMI={index:null,err:'',errRef:'',busy:null,last:{},cm:null,plan:null,weights:null,total:0,local:false,loading:false,stat:{},room:null};
      var doneRef={ref:'',at:0};
      /* NativeCallback / 字符串缓冲的 GC 根（老外的 X.keep2）：curl 句柄一直引用它们，不能丢。 */
      var keep=[];
      /* 老外的 httpGet：整包读到内存再落盘，返回 '' 或错误文本 */
      function httpGet(url,file){
       var h=curl.init();
       if(h.isNull())return 'curl init failed';
       var chunks=[],total=0;
       var wr=new NativeCallback(function(p,size,n){
        var len=size.toNumber()*n.toNumber();
        if(len>0){chunks.push(p.readByteArray(len));total+=len;}
        return uint64(len);
       },'size_t',['pointer','size_t','size_t','pointer']);
       var eb=Memory.alloc(512);eb.writeU8(0);
       var urlp=Memory.allocUtf8String(url),ua=Memory.allocUtf8String('WZM-Android/310');
       curl.setP(h,10002,urlp);curl.setP(h,20011,wr);curl.setP(h,10001,ptr(0));curl.setP(h,10010,eb);
       curl.setL(h,52,1);curl.setL(h,45,1);curl.setL(h,99,1);curl.setL(h,78,15);curl.setL(h,13,25);
       curl.setL(h,19,1);curl.setL(h,20,15);
       curl.setP(h,10018,ua);
       var rc=curl.perform(h);
       keep.push(wr,eb,urlp,ua);
       if(rc!==0){var m='';try{m=eb.readCString();}catch(_e){}return 'error '+rc+(m?': '+m:'');}
       var all=new Uint8Array(total),o=0;
       for(var i=0;i<chunks.length;i++){all.set(new Uint8Array(chunks[i]),o);o+=chunks[i].byteLength;}
       writeFile(file,all.buffer);
       return '';
      }
      function httpGetAny(urls,file){
       var err='';
       for(var i=0;i<urls.length;i++){err=httpGet(urls[i],file);if(!err)return '';}
       return err||'no url';
      }
      var OMC=String.raw`/*__C_INCLUDE__:oldmap_install.c__*/`;
      /* ---- 老外 OMI 的同名实现（omRefs / omInstalled / omFree / omIndex / omC / omRun / omProgress /
         omInstall），只把常量换成上面的 D/LB/curl，把 on('oldmapinst') 换成 start() 的触发 ---- */
      function omRefs(){return OMI.index&&Array.isArray(OMI.index.maps)?OMI.index.maps:[];}
      /* 已装探测沿用 B1 的根（引擎真正读的那个），没命中再用安装器写目录 D。 */
      function omRoots(){
       var rs=[],r=globalThis.labOmProbeReport,h=(r&&r.hits)?r.hits:{},k;
       for(k in h)if(typeof h[k]==='string'&&h[k])rs.push(h[k]);
       if(rs.indexOf(D)<0)rs.push(D);
       return rs;
      }
      function omRootFor(ref){
       var r=globalThis.labOmProbeReport,h=(r&&r.hits)?r.hits:{},hit=h[ref];
       if(typeof hit==='string'&&hit)return hit;
       var rs=omRoots(),m=omRefs().filter(function(x){return x.ref===ref;})[0];
       if(m){var fs=m.files||[];for(var i=0;i<rs.length;i++){
        if(fs.every(function(f){return exists(rs[i]+'zone/'+f);}))return rs[i];
       }}
       return D;
      }
      var omSv=Memory.alloc(256);
      function omSize(p){
       try{return c_stat(Memory.allocUtf8String(p),omStBuf)===0?omStBuf.add(48).readS64().toNumber():-1;}catch(_e){return -1;}
      }
      function omMarker(m){return /^\w+$/.test(m.ref)?D+'oldmap/installed_'+m.ref+'.txt':'';}
      function omMark(m){var p=omMarker(m),t=p&&exists(p)?readText(p):null;return t?t.split('\n'):null;}
      /* 0=not installed, 1=current pack or legacy complete, 2=installed but stale/partial (offer update). */
      function omStat(m){
       var fs=m.files||[],root=omRootFor(m.ref),mk=omMark(m),have=0,sum=0,main=false;
       for(var i=0;i<fs.length;i++){
        var f=fs[i],n=omSize(root+'zone/'+f);if(n<0)continue;
        have++;sum+=n;if(f===m.ref+'.ff')main=true;
       }
       if(!have)return 0;
       if(have<fs.length)return (mk||main)?2:0;
       if(mk){
        if(m.packSha1&&m.packSha1[0]!=='-'&&mk[0]!==m.packSha1)return 2;
        if(m.out>0&&sum!==m.out)return 2;
        return 1;
       }
       return (m.out>0&&sum!==m.out)?2:1;
      }
      function omHave(m){
       var c=OMI.stat[m.ref];if(c&&c.m===m&&Date.now()-c.t<60000)return c.s;
       var s=omStat(m);OMI.stat[m.ref]={m:m,s:s,t:Date.now()};return s;
      }
      function omInstalled(m){return omHave(m)>0;}
      function omDropOld(m,all){
       /* A fresh install has no marker yet: omMark returns null, which is not a list of files to migrate. */
       var old=omMark(m)||[],fs=m.files||[];
       if(!all)for(var i=1;i<old.length;i++){
        var f=old[i];if(f&&!/[\/\\]|\.\./.test(f)&&fs.indexOf(f)<0)c_unlink(Memory.allocUtf8String(D+'zone/'+f));
       }
       if(all)for(var j=0;j<fs.length;j++){
        var n=fs[j];if(typeof n==='string'&&/^[\w.-]+$/.test(n))c_unlink(Memory.allocUtf8String(D+'zone/'+n));
       }
      }
      function omWork(del){
       var n=0,W=D+'oldmap/work/',names=[],i;
       try{
        var d=c_opendir(Memory.allocUtf8String(W));
        if(d.isNull())return 0;
        for(var e=c_readdir(d);!e.isNull();e=c_readdir(d)){
         var nm=e.add(19).readUtf8String();if(nm!=='.'&&nm!=='..'&&/^[\w.-]+$/.test(nm))names.push(nm);
        }
        c_closedir(d);
       }catch(_e){return n;}
       for(i=0;i<names.length;i++){
        var p=W+names[i],sz=omSize(p);if(sz>0)n+=sz;
        if(del)c_unlink(Memory.allocUtf8String(p));
       }
       return n;
      }
      function omFree(){
       try{
        if(c_statvfs(Memory.allocUtf8String(D),omSv)!==0)return -1;
        return omSv.add(8).readU64().toNumber()*omSv.add(32).readU64().toNumber();
       }catch(_e){return -1;}
      }
      function omRoom(now){
       if(!now&&OMI.room&&Date.now()-OMI.room.t<15000)return OMI.room.n;
       var f=omFree(),n=f<0?-1:f+omWork(false);
       OMI.room={n:n,t:Date.now()};return n;
      }
      /* 老外的 omIndex：先看 files/oldmap/local/oldmaps.json（手工测试模式），否则下载发布清单。
         老外挂在 launcher 的 3 s 定时器上；我们只在真要装的时候取一次。 */
      function omIndex(force){
       if(OMI.index&&!force)return '';
       if(OMI.loading)return 'loading';
       OMI.loading=true;
       try{
        var local=exists(D+'oldmap/local/oldmaps.json');
        var f=local?D+'oldmap/local/oldmaps.json':D+'oldmaps.json';
        /* A valid saved catalog is enough to install/remove. Refreshing it inline on every click used to
           block the single Frida JS thread on up to six mirror requests (25 s each), freezing the pump:
           the UI looked stuck at 'preparing'. Only an absent/invalid cache needs the network here. */
        var cached=false;
        if(!local){var cj=readJSON(f);cached=!!(cj&&Array.isArray(cj.maps)&&cj.maps.length);}
        var err='';
        if(!local&&!cached){
         err=httpGetAny(labOmUrls('oldmaps.json'),f);
         if(err&&!exists(f))throw Error(err);
         if(err)log('wzm-oldmap',{msg:'index download failed, using the cached list',error:String(err).slice(0,80)});
        }
        OMI.local=local;
        var j=readJSON(f);
        if(!j||!Array.isArray(j.maps))throw Error('bad oldmaps.json');
        /* Newer catalogs separate maps2. Keep only records with a real map fastfile: omni clips and BO6 guns are not maps. */
        var all=j.maps.concat(Array.isArray(j.maps2)?j.maps2:[]),maps=[];
        for(var mi=0;mi<all.length;mi++){
         var mm=all[mi];
         if(mm&&typeof mm.ref==='string'&&Array.isArray(mm.files)&&mm.files.indexOf(mm.ref+'.ff')>=0&&typeof mm.pack==='string'&&/^[\w.-]+\.bin$/.test(mm.pack))maps.push(mm);
        }
        if(!maps.length)throw Error('empty map list');
        j.maps=maps;
        OMI.index=j;omClrErr();
        log('wzm-oldmap',{msg:'map list',maps:j.maps.map(function(m){return m.ref+(omInstalled(m)?' (installed)':'');})});
        return '';
       }catch(e){
        omErr('',e.message||e);
        log('wzm-oldmap',{error:'map list: '+OMI.err});
        return OMI.err;
       }finally{OMI.loading=false;}
      }
      function omC(){
       if(OMI.cm)return OMI.cm;
       var zc=function(n){var p=Memory.alloc(n);p.writeByteArray(new Uint8Array(n).buffer);return p;};
       var g=function(n){return LC.getExportByName(n);};
       var cells={ST:zc(64),ERR:zc(256),OMS:zc(512)};
       var cm=new CModule(OMC,{ST:cells.ST,ERR:cells.ERR,OMS:cells.OMS,
        f_open:g('open'),f_close:g('close'),f_read:g('read'),f_write:g('write'),
        f_pread:g('pread64'),f_lseek:g('lseek64'),f_rename:g('rename'),f_unlink:g('unlink'),
        f_malloc:g('malloc'),f_free:g('free'),
        f_pthread_create:g('pthread_create'),f_pthread_join:g('pthread_join'),
        c_init:LB.add(0x48abcf8),c_setopt:LB.add(0x48df7a4),c_perform:LB.add(0x48abe0c),oodle:OODLE});
       OMI.cm={cm:cm,cells:cells,start:new NativeFunction(cm.om_start,'int',['pointer'])};
       return OMI.cm;
      }
      /* Progress weights approximate wall effort, not output bytes: 128 KiB accounts for a small CDN
         object's round trip, large shards stream ~3x faster, and CPU apply is ~32x faster than the CDN. */
      function omWeight(l){
       var t=l.split(' '),op=t[0],z=+t[3];
       if(op==='G')return z>=1048576?z/3:Math.max(z||0,131072);
       if(op==='H')return (+t[4]||0)*1.6;
       if(op==='A')return (z||0)/32;
       if(op==='F'||op==='K')return 1e6;
       if(op==='R')return 5e5;
       if(op==='M')return 5e4;
       if(op==='X')return 1e3;
       return 1e4;
      }
      /* 老外的 omRun：plan 文本 -> oldmap.c 的线程；cb(错误文本或 '')。opts 只影响进度刻度。 */
      function omRun(plan,cb,opts){
       var C;
       try{C=omC();}catch(e){cb('cmodule: '+String(e.message||e));return;}
       var lines=plan.split('\n').filter(function(l){return !!l;});
       var raw=!!(opts&&opts.raw);
       OMI.base=(opts&&opts.base)||0;OMI.span=opts&&opts.span!=null?opts.span:1;
       OMI.weights=lines.map(function(l){
        if(raw){var t=l.split(' ');return t[0]==='G'?+t[3]:t[0]==='H'?+t[4]:t[0]==='A'?+t[3]:t[0]==='F'?1e6:1e4;}
        return omWeight(l);
       });
       var cum=[0],i,j;
       for(i=0;i<OMI.weights.length;i++)cum[i+1]=cum[i]+OMI.weights[i];
       OMI.cum=cum;OMI.runs=[];
       /* C runs every maximal G/H run of >=8 lines on parallel workers. During it ST[1] is finished count and ST[3] is aggregate bytes. */
       for(i=0;i<lines.length;){
        var c=lines[i].charAt(0);
        if((c==='G'||c==='H')&&lines[i].charAt(1)===' '){
         for(j=i;j<lines.length&&(lines[j].charAt(0)==='G'||lines[j].charAt(0)==='H')&&lines[j].charAt(1)===' ';j++){}
         if(j-i>=8)OMI.runs.push({start:i+1,end:j,base:cum[i],weight:cum[j]-cum[i]});
         i=j;
        }else i++;
       }
       OMI.total=OMI.weights.reduce(function(a,b){return a+b;},0)||1;
       /* 必须留引用：C 在自己的 pthread 里读这块内存，没引用时 Frida 的 GC 可以在线程读到之前回收它，
          表现就是计划内容变成乱码（'unknown plan step: <garbage>'）或下载行读到错的路径。 */
       OMI.plan=Memory.allocUtf8String(lines.join('\n'));
       var rc=C.start(OMI.plan);
       if(rc!==0){cb('could not start ('+rc+')');return;}
       var lastStep=-1,lastGot=-1,lastAt=Date.now(),startAt=Date.now(),progressed=false;
       (function poll(){
        try{
         var ST=C.cells.ST,st=ST.readS64().toNumber();
         var step=ST.add(8).readS64().toNumber(),got=ST.add(24).readS64().toNumber();
         if(step!==lastStep||got!==lastGot){lastStep=step;lastGot=got;lastAt=Date.now();if(step||got)progressed=true;}
         /* om_start 在 pthread_create 之前就置 ST[0]=1（oldmap_install.c:328）。线程没起来时
          ST[1]/ST[3] 一直是 0：旧逻辑只等 10 分钟无进展。C 的下载自带 connect 20s + low-speed
          60s、3 次尝试（oldmap_install.c:154-168 / c_setopt 78,13,19,20），240s 内要么出字节要么
          自行失败；5 分钟仍无任何 step/bytes 信号就是启动失败，显式 cb，由 omFail 清 busy。 */
         else if(st===1&&!progressed&&Date.now()-startAt>300000){cb('start timeout');return;}
         else if(st===1&&Date.now()-lastAt>600000){cb('stalled');return;}   /* 10 分钟一个字节都没动 */
         if(st===1){setTimeout(poll,500);return;}
         cb(st===2?'':(C.cells.ERR.readCString()||'failed'));
        }catch(e){cb('poll: '+String(e.message||e));}
       })();
      }
      /* 一条 G 行按 labOmUrls() 顺序重发：老外的发布地址只给一条，镜像挂了就整单失败。 */
      function omFetch(name,path,size,sha,cb,span){
       var urls=labOmUrls(name),i=0;
       function tryOne(){
        /* Raw bytes for a single-file download; it owns the first 5% of the overall install bar. */
        omRun('G '+urls[i]+' '+path+' '+size+' '+sha+'\n',function(err){
         if(!err){cb('');return;}
         if(++i>=urls.length){cb(err);return;}
         log('wzm-oldmap',{msg:'mirror retry',url:urls[i],err:String(err).slice(0,80)});
         tryOne();
        },{raw:true,base:0,span:span||1});
       }
       tryOne();
      }
      function omProgress(){
       if(!OMI.cm||!OMI.weights)return 0;
       var ST=OMI.cm.cells.ST,step=ST.add(8).readS64().toNumber(),got=ST.add(24).readS64().toNumber();
       var total=OMI.total||1,cum=OMI.cum||[0],units=0,i,r;
       for(i=0;i<OMI.runs.length;i++){
        r=OMI.runs[i];
        if(step>=r.start&&step<=r.end){
         /* Workers take strided lines, so F finished items approximate the first F lines of the run. Their summed
            latency weights keep mixed H/small-G batches paced by work done; aggregate bytes alone would finish at 71%. */
         var f=Math.max(0,Math.min(1,(step-r.start+1)/(r.end-r.start+1)));
         units=r.base+r.weight*f;
         return Math.max(0,Math.min(1,(OMI.base||0)+(OMI.span!=null?OMI.span:1)*units/total));
        }
       }
       if(step>=1&&step<=OMI.weights.length){
        var cur=OMI.weights[step-1],planned=ST.add(32).readS64().toNumber();
        /* G/H/F/A publish planned output bytes in ST[4]; R/K report bytes only and use their own fixed weight. */
        var f=planned>0?Math.min(1,got/planned):(cur>0?Math.min(1,got/cur):0);
        units=cum[step-1]+cur*f;
       }else if(step>OMI.weights.length)units=total;
       return Math.max(0,Math.min(1,(OMI.base||0)+(OMI.span!=null?OMI.span:1)*units/total));
      }
      function omSnap(){
       try{
        if(!OMI.cm)return {step:0,steps:OMI.weights?OMI.weights.length:0,bytes:0,total:0};
        var ST=OMI.cm.cells.ST;
        return {step:ST.add(8).readS64().toNumber(),steps:OMI.weights?OMI.weights.length:0,
                bytes:ST.add(24).readS64().toNumber(),total:ST.add(32).readS64().toNumber()};
       }catch(_e){return {step:0,steps:0,bytes:0,total:0};}
      }
      /* err/errRef 成对写：errRef 空 = 与某张图无关的错误（清单/删除），页面行内不认领。 */
      function omErr(ref,e){OMI.errRef=ref?String(ref):'';OMI.err=String(e).slice(0,160);return OMI.err;}
      function omClrErr(){OMI.errRef='';OMI.err='';}
      /* 请求还没开始就被拒：不能动 busy（那是别人正在跑的安装）。 */
      function omReject(ref,e){
       omErr(ref,e);
       if(ref)OMI.last[ref]={state:'error',err:OMI.err.toUpperCase()};
       log('wzm-oldmap',{msg:'install rejected',ref:ref,error:OMI.err});
      }
      function omFail(ref,e){
       omErr(ref,e);
       OMI.last[ref]={state:'error',err:OMI.err.toUpperCase()};
       OMI.busy=null;
       log('wzm-oldmap',{msg:'install failed',ref:ref,error:OMI.err});
      }
      function omInstall(ref){
       var m=omRefs().filter(function(x){return x.ref===ref;})[0];
       /* 三个早退都必须落成「这次请求失败」：只写 last[ref] 时全局 state 还是上一次的 ref/phase。 */
       if(!m){omReject(ref,'MAP NOT IN LIST: '+(ref||'?'));return;}
       if(OMI.busy){omReject(ref,'ANOTHER INSTALL IS RUNNING: '+OMI.busy.ref);return;}
       var free=omRoom(true);
       if(free>=0&&free<(m.need||0)){omReject(ref,'NOT ENOUGH SPACE: '+Math.ceil((m.need-free)/1048576)+' MB MORE NEEDED');return;}
       var R=D+'oldmap/',W=R+'work/';
       c_mkdir(Memory.allocUtf8String(R),0x1f8);c_mkdir(Memory.allocUtf8String(W),0x1f8);
       var t0=Date.now();
       OMI.busy={ref:ref,phase:'recipe',t0:t0};OMI.last[ref]=null;omClrErr();
       log('wzm-oldmap',{msg:'install '+ref,need:m.need,free:free});
       var pack=OMI.local?D+'oldmap/local/'+m.pack:R+'dl_'+m.pack;
       function build(){
        try{
         /* 配方包：一行 JSON {files:[[name,size]...],plan:name}，之后是各文件首尾相接。 */
         /* 单成员读取：避免先保留整包再为最大成员复制一份。引擎接口的 readBytes 返回 ArrayBuffer。 */
         var pf=new File(pack,'rb');
         try{
          pf.seek(0,File.SEEK_END);var packBytes=Number(pf.tell());pf.seek(0,File.SEEK_SET);
          var hb=[],used=0,b;
          for(;;){
           if(hb.length>=65536)throw Error('pack header');
           b=pf.readBytes(1);if(b.byteLength!==1)throw Error('pack header');
           used++;if(new Uint8Array(b)[0]===10)break;hb.push(new Uint8Array(b)[0]);
          }
          var head=JSON.parse(String.fromCharCode.apply(null,hb));
          if(!head||!Array.isArray(head.files)||head.files.length>10000)throw Error('pack header files');
          var plan='',k;
          for(k=0;k<head.files.length;k++){
           var ent=head.files[k],name=ent&&ent[0],size=Number(ent&&ent[1]);
           if(typeof name!=='string'||!/^[\w.-]+$/.test(name)||name==='.'||name==='..')throw Error('pack file name');
           if(!isFinite(size)||size<0||Math.floor(size)!==size||size>packBytes-used)throw Error('pack truncated');
           var part=pf.readBytes(size);if(part.byteLength!==size)throw Error('pack truncated');used+=size;
           if(name===head.plan){var t='',u=new Uint8Array(part),i;for(i=0;i<u.length;i+=8192)t+=String.fromCharCode.apply(null,u.subarray(i,i+8192));plan=t;}
           else writeFile(R+name,part);
          }
          if(used!==packBytes)throw Error('pack trailing bytes');
         }finally{if(pf)pf.close();}
         if(!plan)throw Error('pack plan missing');
         if(!OMI.local)c_unlink(Memory.allocUtf8String(pack));
         plan=plan.split('$W/').join(W).split('$Z/').join(D+'zone/').split('$R/').join(R);
         OMI.busy.phase='build';
         omRun(plan,function(e2){
          OMI.stat={};OMI.room=null;
          if(e2){
           var f=omFree(),full=/^write failed/.test(e2)||(f>=0&&f<64000000);
           if(full){try{omWork(true);}catch(_e){}omRoom(true);}
           if(e2){omFail(ref,e2);return;}
          }
          omDropOld(m,false);
          try{var mk=omMarker(m);if(mk)writeFile(mk,[m.packSha1||'-'].concat(m.files||[]).concat(['']).join('\n'));}catch(_e){log('wzm-oldmap',{error:'marker: '+String(_e).slice(0,80)});}
          OMI.last[ref]={state:'done'};OMI.busy=null;omClrErr();
          doneRef={ref:ref,at:Date.now()};
          log('wzm-oldmap',{msg:'installed '+ref,seconds:Math.round((Date.now()-t0)/1000)});
          try{if(globalThis.labOmProbe&&globalThis.labOmProbe.probe)globalThis.labOmProbe.probe();globalThis.ProjectWZMOldMapEpoch=(globalThis.ProjectWZMOldMapEpoch||0)+1;}catch(_e){}
         },{base:0.05,span:0.95});
        }catch(e){OMI.room=null;omFail(ref,'unpack: '+(e.message||e));}
       }
       if(OMI.local)omRun('L '+pack+' '+m.packSize+' '+(m.packSha1||'-')+'\n',function(e1){
        if(e1){omFail(ref,'recipe: '+e1);return;}
        build();
       });
       else omFetch(m.pack,pack,m.packSize,m.packSha1||'-',function(e1){
        if(e1){omFail(ref,'recipe download: '+e1);return;}
        build();
       },0.05);
      }
      function omPhase(){return OMI.busy?OMI.busy.phase:(OMI.errRef?'error':(doneRef.at?'done':'idle'));}
      function omRefNow(){return OMI.busy?OMI.busy.ref:(OMI.errRef||doneRef.ref||'');}
      function omPct(){return OMI.busy?Math.round(omProgress()*100):(doneRef.at?100:0);}
      /* 页面 / adb 用的状态视图 */
      function state(){
       var s=omSnap();
       var cn={mp_mgl_shipment_iw9:'货船',mp_mgl_luxury:'酒店',mp_mgl_catedral:'教堂',mp_scrapyard_mobile:'废料场',
               mp_shoothouse2_mobile:'攻坚训练场',mp_mgl_favela_alt:'像素贫民窟',mp_mgl_nuketown:'核弹小镇'};
       return {ref:omRefNow(),phase:omPhase(),pct:omPct(),step:s.step,steps:s.steps,bytes:s.bytes,total:s.total,
               err:OMI.err,loading:!!OMI.loading,free:omRoom(false),index:OMI.index?OMI.index.maps.length:0,maps:omRefs().map(function(m){
                var busy=OMI.busy&&OMI.busy.ref===m.ref,have=omHave(m);
                return {ref:m.ref,name:cn[m.ref]||m.name||m.ref,dl:Number(m.download)||0,size:Number(m.out)||0,
                        installed:have>0,update:have===2,busy:busy?OMI.busy.phase:'',pct:busy?Math.round(omProgress()*100):0,last:OMI.last[m.ref]||null};
               })};
      }
      function q(s){return '"'+String(s==null?'':s).replace(/[\x00-\x1f\x7f\\"]/g,' ')+'"';}
      var lastSig='',nextAt=0,markName=null;
      /* 泵每拍调一次（内部 500 ms 节流）：进度和已装清单只在这里进 UI Lua。
         引擎切菜单/开局/回大厅会重建 Lua 状态（地址常复用：labVmPtr 不变 → labVmAt 不更新，
         labVmSeen 被 pump-lost 清空后也不会回填）。所以每拍用原生 getField 读一次 marker
         —— 它和状态由同一条 chunk 写入：缺失就补推，存在才按内容去重。 */
      function vmHasState(L){
       var top=-1;
       try{
        if(!markName)markName=Memory.allocUtf8String('__labOmBridge');
        top=getTop(L);
        getField(L,-10002,markName);
        var p=toString(L,-1,ptr(0));
        return !p.isNull()&&p.readUtf8String()==='1';
       }catch(_e){return false;}
       finally{if(top>=0){try{setTop(L,top);}catch(_e2){}}}
      }
      function tick(L){
       var now=Date.now();
       if(now<nextAt)return;
       nextAt=now+500;
       var raw=(globalThis.ProjectWZMOldMapsFound||[]).slice();
       var active=globalThis.labOmRuntimeRefs||[];
       var found=raw.filter(function(r){return active.indexOf(r)>=0;});
       var ref=omRefNow(),phase=omPhase(),pct=omPct();
       var epoch=Number(globalThis.ProjectWZMOldMapEpoch)||0;
       var sig=ref+'|'+phase+'|'+pct+'|'+OMI.err+'|'+raw.join(',')+'|'+epoch;
       if(vmHasState(L)&&sig===lastSig)return;
       if(!globalThis.labVmEval)return;
       var s=omSnap(),list=[],ready=[],i;
       for(i=0;i<found.length;i++)list.push(q(found[i]));
       for(i=0;i<raw.length;i++)ready.push(q(raw[i]));
       var src='local s=rawget(_G,"ProjectWZMOldMapState") or {};s.ref='+q(ref)+';s.phase='+q(phase)
        +';s.pct='+pct+';s.err='+q(OMI.err)+';s.step='+s.step+';s.steps='+s.steps
        +';s.bytes='+s.bytes+';s.total='+s.total
        +';rawset(_G,"ProjectWZMOldMapState",s);rawset(_G,"ProjectWZMOldMapsFound",{'+list.join(',')+'})'
        +';rawset(_G,"ProjectWZMOldMapsReady",{'+ready.join(',')+'})'
        +';rawset(_G,"ProjectWZMOldMapEpoch",'+epoch+')'
        +';rawset(_G,"__labOmBridge","1")';
       var ok=false;
       try{ok=!!globalThis.labVmEval(L,src);}catch(e){log('wzm-oldmap',{error:'push '+String(e).slice(0,80)});}
       if(ok)lastSig=sig;   /* 真写进去才算推过；失败时下一拍探针仍报缺失，会再试 */
      }
      function refresh(){
       if(OMI.busy||OMI.loading)return 'busy';
       setTimeout(function(){
        try{var e=omIndex(false);if(e&&!OMI.index)omErr('',e);}catch(e2){omErr('',e2.message||e2);}
       },0);
       return 'started';
      }
      function removeNow(ref){
       var m=omRefs().filter(function(x){return x.ref===ref;})[0];
       if(!m)return 'no-map';
       if(OMI.busy)return 'busy';
       omDropOld(m,true);
       var mk=omMarker(m);if(mk)c_unlink(Memory.allocUtf8String(mk));
       var cache=globalThis.labOmExistsCache;if(cache)cache.clear();
       OMI.stat={};OMI.room=null;
       OMI.last[ref]={state:'removed'};
       /* 删掉的这张可能正是 doneRef/errRef 指着的：留着会让页面继续显示「已安装·重启生效」或旧错误。 */
       if(doneRef.ref===ref)doneRef={ref:'',at:0};
       if(OMI.errRef===ref)omClrErr();
       try{if(globalThis.labOmProbe&&globalThis.labOmProbe.probe)globalThis.labOmProbe.probe();}catch(_e){}
       globalThis.ProjectWZMOldMapEpoch=(globalThis.ProjectWZMOldMapEpoch||0)+1;
       if(ref==='mp_mgl_nuketown')setNuketown(false);
       log('wzm-oldmap',{msg:'removed '+ref});
       return 'removed';
      }
      function remove(ref){
       if(OMI.busy)return 'busy';
       /* Unlinks and catalog I/O stay on the JS timer thread; the pump only queues this command. */
       if(!OMI.index){
        setTimeout(function(){
         try{var e=omIndex(false);if(e&&!OMI.index)throw Error(e);var r=removeNow(ref);if(r!=='removed'&&r!=='busy')omErr('','remove: '+r);}
         catch(e2){omErr('',e2.message||e2);log('wzm-oldmap',{error:OMI.err});}
        },0);
        return 'started';
       }
       return removeNow(ref);
      }
      function setNuketown(on){
       on=!!on;
       globalThis.labNkWant=on?1:0;
       try{if(globalThis.labOmPatch&&globalThis.labOmPatch.setNuketown)globalThis.labOmPatch.setNuketown(on);}catch(_e){}
       try{if(globalThis.labBrInfil&&globalThis.labBrInfil.setLocale)globalThis.labBrInfil.setLocale(on?201:0);}catch(_e){}
       return on?'nuketown-on':'nuketown-off';
      }
      function start(ref){
       /* 每个早退都要落地成「这个 ref 的请求失败了」，否则页面这一行收不到任何状态（永远 pending）。 */
       if(globalThis.labOmOn===false){omReject(ref,'INSTALLS ARE OFF');return 'off';}
       if(OMI.busy){omReject(ref,'ANOTHER INSTALL IS RUNNING: '+OMI.busy.ref);return 'busy';}
       omClrErr();
       setTimeout(function(){
        try{
         var e=omIndex(false);
         if(e&&!OMI.index)throw Error(e);
         omInstall(ref);
        }catch(e2){omErr(ref,e2.message||e2);log('wzm-oldmap',{error:OMI.err});}
       },0);
       return 'started';
      }
      return {start:start,state:state,tick:tick,refresh:refresh,remove:remove,httpGet:httpGet,setNuketown:setNuketown};
     })();
    }
    if(status===0&&result.startsWith('labominstall:')){
     try{
      var labOmRef=String(result.slice(13)).trim();
      var labOmIsRm=labOmRef.indexOf('remove:')===0;
      if(labOmIsRm)labOmRef=labOmRef.slice(7);
      result='labominstall-ack:'+(labOmRef?(labOmIsRm?globalThis.labOmInstall.remove(labOmRef):globalThis.labOmInstall.start(labOmRef)):'no-ref');
     }catch(e){result='labominstall-error:'+String(e&&e.message||e).slice(0,80);}
    }
    if(status===0&&result.startsWith('labnk:')){
     try{result='labnk-ack:'+globalThis.labOmInstall.setNuketown(String(result.slice(6)).trim()==='1');}
     catch(e){result='labnk-error:'+String(e&&e.message||e).slice(0,80);}
    }
    /* Start line is the last chance to arm the Hardhat->Nuketown swap and its locale before the engine consumes it. */
    if(status===0&&typeof result==='string'&&result.startsWith('local-create-match-lobby:')){
     var labNkParts=result.split(':');
     if(labNkParts[1]==='mp_mgl_hardhat'&&labNkParts.length>=7&&labNkParts[6]==='201')globalThis.labOmInstall.setNuketown(true);
    }
    /* JS -> UI Lua 的唯一通道。本段是拼进泵函数体里的（clean_base 的 labominstall 块），
       getTop/getField/pushString/call/loader/setTop 都是外层作用域的 const，而 L 就是本拍的 VM 指针。
       基线的 labLan 里有一份同样的实现，那份改不了；安装器用这一份把进度推给页面。 */
    if(!globalThis.labVmEval)globalThis.labVmEval=function(L,src){
     const mark=getTop(L);
     try{
      /* 两步，缺一不可：lua_pcall(1) 调 loadstring(src) 把编译好的 chunk 留在栈顶，
         lua_pcall(0) 才真的执行它。只做第一步的话静默无效（第一次实现就踩了这个坑）。 */
      getField(L,-10002,loader);pushString(L,Memory.allocUtf8String(src));
      /* 返回值 = 这一拍真的写进去了；tick 只在这时记「已推」。 */
      if(call(L,1,1,0)!==0){try{log('vm-eval-error',{st:'compile'});}catch(_){}return false;}
      const rc=call(L,0,1,0);
      if(rc!==0){try{log('vm-eval-error',{st:rc});}catch(_){}return false;}
      return true;
     }finally{try{setTop(L,mark);}catch(_){}}
    };
    /* 安装进度 / 已装清单 -> UI Lua（每拍一次；tick 内部 500 ms 节流，目标缺失或内容变了才压栈）。 */
    if(globalThis.labBooted&&globalThis.labOmInstall){try{globalThis.labOmInstall.tick(L);}catch(_){}}
