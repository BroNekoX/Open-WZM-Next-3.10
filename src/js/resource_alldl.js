/* resource_alldl.js —— 启动页「下载全部高清资源」/「地图高清串流」的本机内容副本。
 *
 * 逐段来源：otherwzm 202612150935 的 [alldl] 段（work/tmp/otherwzm_js.js:4020-4249）与
 * [cdnioff] 的本地内容服务器（:4173-4234）。适配：
 *  - 目录固定为游戏的 files/；下载线程用 oldmap 已移植的 libgame libcurl（labOmInstall.httpGet）；
 *  - 页面命令/状态由 labRes 桥转发，内容包状态仍来自 Lua（boot_page.lua），不另建一套。
 *  - 大文件列表/索引复用游戏的解码器与 shard 缓存（同 libgame.so，static 偏移）。
 */
if(!globalThis.labResAD){
 try{
  globalThis.labResAD=(function(){
  'use strict';
  var DIR='/sdcard/Android/data/com.activision.callofduty.wzm310x/files/';
  var libc=Process.getModuleByName('libc.so');
  var B=Process.getModuleByName('libgame.so').base;
  function cfn(n,r,a){try{return new NativeFunction(libc.getExportByName(n),r,a);}catch(e){return null;}}
  var c_access=cfn('access','int',['pointer','int']);
  var c_mkdir=cfn('mkdir','int',['pointer','int']);
  var c_unlink=cfn('unlink','int',['pointer']);
  var c_rename=cfn('rename','int',['pointer','pointer']);
  var c_stat=cfn('stat','int',['pointer','pointer']);
  var c_statvfs=cfn('statvfs','int',['pointer','pointer']);
  var c_malloc=cfn('malloc','pointer',['size_t']);
  var c_free=cfn('free','void',['pointer']);
  function exists(p){try{return !!c_access&&c_access(Memory.allocUtf8String(p),0)===0;}catch(e){return false;}}
  function readText(p){try{return File.readAllText(p);}catch(e){return null;}}
  function readJSON(p){var t=readText(p);if(t===null)return null;try{return JSON.parse(t);}catch(e){return null;}}
  function writeFile(p,data){var t=p+'.tmp';var f=new File(t,'wb');f.write(data);f.flush();f.close();if(c_rename(Memory.allocUtf8String(t),Memory.allocUtf8String(p))!==0)throw Error('rename failed: '+p);}
  function mkdirs(file){var parts=file.split('/'),p='';for(var i=1;i<parts.length-1;i++){p+='/'+parts[i];try{c_mkdir(Memory.allocUtf8String(p),0x1f8);}catch(e){}}}
  var AD_HOST='cod-assets.cdn.callofduty.com',AD_SUB='android/wzm_2/23/';
  var AD_ROOT=DIR+'wzm_cdni/'+AD_HOST+'/'+AD_SUB;
  var AD_BASE='http://'+AD_HOST+'/'+AD_SUB;
  var AD_IDX=DIR+'shard_cache/abb52c86314bfe23h09d1370ab70f589d1682ec5';
  var AD_SHD=DIR+'shard_cache/xxh64/';
  /* skins 初始必须留 undefined：首次开始要从 AD.last.skins 恢复上次的“含皮肤”选择。 */
  var AD={state:'',err:'',n:0,total:0,have0:0,rounds:0,cm:null,plan:null,keep:[],t0:0,last:null,lastSave:0,threads:32,packs:false,poll:null,roundTimer:null,server:null,serverErr:'',srvTried:false,sb:null};
  AD.last=readJSON(DIR+'wzm_cdni/alldl.json');
  function adSize(p){if(!c_stat)return -1;var sb=AD.sb||(AD.sb=Memory.alloc(256));try{return c_stat(Memory.allocUtf8String(p),sb)===0?sb.add(48).readS64().toNumber():-1;}catch(e){return -1;}}
  function adFree(){try{if(!c_statvfs)return -1;var b=Memory.alloc(256);if(c_statvfs(Memory.allocUtf8String(DIR),b)!==0)return -1;return b.add(8).readU64().toNumber()*b.add(32).readU64().toNumber();}catch(e){return -1;}}
  function adYield(){return new Promise(function(r){setTimeout(r,0);});}
  function adView(){return globalThis.labRes&&globalThis.labRes.view?globalThis.labRes.view():null;}
  function adReady(){var V=adView();return !!(V&&V.ready&&V.menu);}
  function adHttpGet(url,file){
   var om=globalThis.labOmInstall;
   if(!om||typeof om.httpGet!=='function')return 'http unavailable';
   try{return om.httpGet(url,file)||'';}catch(e){return String(e&&e.message||e);}
  }
  function adCounts(){
   var r={dl:0,bytes:0,failed:0,there:0};
   if(!AD.cm)return r;
   var T=AD.cm.cells.TS;
   for(var t=0;t<62;t++){
    r.dl+=T.add(32*t).readS64().toNumber();
    r.bytes+=T.add(32*t+8).readS64().toNumber();
    r.failed+=T.add(32*t+16).readS64().toNumber();
    r.there+=T.add(32*t+24).readS64().toNumber();
   }
   return r;
  }
  function adSave(o){AD.last=o;try{mkdirs(DIR+'wzm_cdni/x');writeFile(DIR+'wzm_cdni/alldl.json',JSON.stringify(o));}catch(e){}}
  function adOffline(){
   try{
    var gif=new NativeFunction(libc.getExportByName('getifaddrs'),'int',['pointer']);
    var fif=new NativeFunction(libc.getExportByName('freeifaddrs'),'void',['pointer']);
    var pp=Memory.alloc(8);if(gif(pp)!==0)return false;
    var head=pp.readPointer(),up=[];
    for(var p=head;!p.isNull();p=p.readPointer()){
     var name=p.add(8).readPointer().readCString(),flags=p.add(16).readU32(),sa=p.add(24).readPointer();
     if(!(flags&1)||(flags&8)||sa.isNull()||/^(dummy|lo)/.test(name))continue;
     var fam=sa.readU16();
     if(fam===2)up.push(name);
     else if(fam===10){var b0=sa.add(8).readU8(),b1=sa.add(9).readU8();if(!(b0===0xfe&&(b1&0xc0)===0x80))up.push(name);}
    }
    fif(head);
    return up.length===0;
   }catch(e){return false;}
  }

  function adLists(){
   var isz=adSize(AD_IDX);if(isz<=16)throw Error('还没有内容索引，先联网进一次游戏');
   var cf=DIR+'wzm_cdni/alldl_lists.json';
   try{var c=JSON.parse(readText(cf)||'null');if(c&&c.isz===isz&&Array.isArray(c.lists))return c.lists;}catch(e){}
   var alloc=B.add(0x6c19840),free=B.add(0x6c19848),a0=alloc.readPointer(),f0=free.readPointer();
   var raw=File.readAllBytes(AD_IDX),n=raw.byteLength,buf=Memory.alloc(n+16);buf.writeByteArray(raw);
   var slot=Memory.alloc(16);slot.writeU64(0x1000000);
   var out=null;
   try{
    alloc.writePointer(libc.getExportByName('malloc'));free.writePointer(libc.getExportByName('free'));
    out=new NativeFunction(B.add(0x158b328),'pointer',['pointer','uint64','pointer'])(buf.add(16),n-16,slot);
   }finally{alloc.writePointer(a0);free.writePointer(f0);}
   var len=slot.readU64().toNumber();
   if(out.isNull()||len<1000||len>0x8000000)throw Error('内容索引解码失败 ('+len+')');
   var txt=null;try{txt=out.readUtf8String(len);}finally{try{c_free(out);}catch(e){}}
   var j=JSON.parse(txt),SH=j.shards,lists=[];
   for(var si=0;si<(j.scenarios||[]).length;si++){
    var sc=j.scenarios[si];
    for(var fi=0;fi<(sc.files||[]).length;fi++){
     var f=sc.files[fi];
     if(/_cdn\.xpak$/.test(f.file_name)){
      var sh=[];for(var k=0;k<f.shards.length;k++){var m=SH[f.shards[k]];sh.push([m.shard_xhash,m.shard_size]);}
      lists.push({name:f.file_name,shards:sh});
     }
    }
   }
   try{mkdirs(cf);writeFile(cf,JSON.stringify({isz:isz,lists:lists}));}catch(e){}
   log('wzm-res',{msg:'content index',lists:lists.length,bytes:len});
   return lists;
  }
  function adShard(x,n){
   if(adSize(AD_SHD+x)===n)return AD_SHD+x;
   var f=DIR+'wzm_cdni/alldl_shards/'+x;
   if(adSize(f)===n)return f;
   mkdirs(f);
   var err=adHttpGet('https://prod.cdni.callofduty.com/wzm/shard_cdn/android/'+x.slice(0,2)+'/'+x+'.shard',f+'.dl');
   if(err||adSize(f+'.dl')!==n){try{if(c_unlink)c_unlink(Memory.allocUtf8String(f+'.dl'));}catch(e){}throw Error((err||'wrong size')+' ('+x+')');}
   if(c_rename(Memory.allocUtf8String(f+'.dl'),Memory.allocUtf8String(f))!==0)throw Error('rename shard failed');
   return f;
  }
  async function adPlan(skins){
   var PAD=0xa7a7a7a7,seen={},names=[],sizes=[],skipped=[],total=0,used=0;
   var lists=adLists();
   for(var li=0;li<lists.length;li++){
    var L=lists[li];
    if(!L.shards.length||(!skins&&/_mtx_cdn\.xpak$/.test(L.name)))continue;
    await adYield();
    var files=[];try{for(var s=0;s<L.shards.length;s++)files.push(adShard(L.shards[s][0],L.shards[s][1]));}
    catch(e){skipped.push(L.name);log('wzm-res',{msg:'skip list '+L.name,error:String(e&&e.message||e).slice(0,120)});continue;}
    used++;
    var parts=[],tot=0;
    for(var p=0;p<files.length;p++){var b=new Uint8Array(File.readAllBytes(files[p]));parts.push(b);tot+=b.length;}
    var all=new Uint8Array(tot),o=0;for(var q=0;q<parts.length;q++){all.set(parts[q],o);o+=parts[q].length;}
    var dv=new DataView(all.buffer);
    for(var i=0x8000,k=0;i+20<=all.length;i+=20,k++){
     if(k%20000===19999)await adYield();
     var lo=dv.getUint32(i,true),hi=dv.getUint32(i+4,true),s1=dv.getUint32(i+8,true),z=dv.getUint32(i+12,true);
     if((lo===0&&hi===0)||(lo===PAD&&hi===PAD)||z)break;
     var name=hi.toString(16).padStart(8,'0')+lo.toString(16).padStart(8,'0')+'_'+(s1>>>1).toString(16).padStart(8,'0')+'_'+(s1&1);
     if(seen[name])continue;seen[name]=1;names.push(name);sizes.push(s1>>>1);total+=s1>>>1;
    }
   }
   return {names:names,sizes:sizes,total:total,lists:used,skipped:skipped};
  }
  function adC(){
   if(AD.cm)return AD.cm;
   if(typeof CModule!=='function')throw Error('no CModule');
   var zc=function(n){var p=Memory.alloc(n);p.writeByteArray(new Uint8Array(n));return p;};
   var cells={ST:zc(64),TS:zc(2048),ERR:zc(256),ADS:zc(1024),SV:zc(128),SROOT:zc(512),SBASE:zc(128),TIDS:zc(256),CC:zc(128),STORAGE:zc(512)};
   cells.SROOT.writeUtf8String(DIR+'wzm_cdni/'+AD_HOST);
   cells.SBASE.writeUtf8String('https://'+AD_HOST);
   cells.STORAGE.writeUtf8String(DIR);
   var g=function(n){return libc.getExportByName(n);};
   var cm=new CModule(String.raw`/*__C_INCLUDE__:alldl.c__*/`,Object.assign({},cells,{
    f_open:g('open'),f_close:g('close'),f_write:g('write'),f_lseek:g('lseek64'),f_rename:g('rename'),f_unlink:g('unlink'),
    f_malloc:g('malloc'),f_free:g('free'),f_pthread_create:g('pthread_create'),f_pthread_join:g('pthread_join'),
    c_init:B.add(0x48abcf8),c_setopt:B.add(0x48df7a4),c_perform:B.add(0x48abe0c),f_read:g('read'),f_mkdir:g('mkdir'),
    f_pthread_detach:g('pthread_detach'),n_socket:g('socket'),n_bind:g('bind'),n_listen:g('listen'),n_accept:g('accept'),
    n_getsockname:g('getsockname'),n_recv:g('recv'),n_send:g('send'),f_gettid:g('gettid'),
    f_errno:g('__errno'),f_usleep:g('usleep'),f_statvfs:g('statvfs'),f_lock:g('pthread_mutex_lock'),f_unlock:g('pthread_mutex_unlock')
   }));
   AD.cm={cm:cm,cells:cells,start:new NativeFunction(cm.ad_start,'int',['pointer','pointer','pointer','int']),srv:new NativeFunction(cm.ad_srv_start,'int',[])};
   return AD.cm;
  }
  function adAfterDone(){
   if(!AD.packs||AD.rounds>=3||AD.roundTimer)return;
   AD.roundTimer=setTimeout(function(){
    AD.roundTimer=null;
    var V=adView();
    if(V&&V.content&&(V.content.busy>0)){adAfterDone();return;}
    if(V&&V.content&&(V.content.missing+V.content.paused)===0)AD.packs=false;
    if(!AD.packs)return;
    AD.rounds++;
    AD.state='';
    adStart(false);
   },5000);
  }
  function adPoll(){
   if(!AD.cm)return;
   var st=AD.cm.cells.ST.readS64().toNumber(),c=adCounts();
   if(Date.now()-AD.lastSave>60000){AD.lastSave=Date.now();log('wzm-res',{msg:'all detail progress',files:c.dl+c.there,of:AD.n,mb:Math.round(c.bytes/1048576),failed:c.failed});}
   if(st===1)return;
   if(AD.poll){clearInterval(AD.poll);AD.poll=null;}
   var stopped=AD.cm.cells.ST.add(24).readS64().toNumber()!==0;
   var secs=Math.round((Date.now()-AD.t0)/1000);
   log('wzm-res',{msg:stopped?'all detail paused':'all detail finished',downloaded:c.dl,mb:Math.round(c.bytes/1048576),there:c.there,failed:c.failed,seconds:secs,err:AD.cm.cells.ERR.readCString()});
   if(st===3){AD.state='error';AD.err=AD.cm.cells.ERR.readCString()||'failed';return;}
   if(stopped){AD.state='paused';return;}
   AD.state='done';AD.failed=c.failed;
   adSave({state:'done',total:AD.total,n:AD.n,failed:c.failed,skins:AD.skins,skipped:AD.skipped||0,t:Date.now()});
   adAfterDone();
  }
 function adStart(user,skins){
   /* 这里可能从 --labPump 的引擎线程进来；adPlan/adLists 会读大文件、解索引、建数组。
      推迟到 Frida 定时器线程，绝不能在 labPump 的 Lua 回调里做这些 I/O。 */
   if(AD.startQueued||AD.state==='running'||AD.state==='planning')return;
   AD.startQueued=true;
   setTimeout(function(){AD.startQueued=false;adStartNow(user,skins);},0);
  }
  function adStartNow(user,skins){
   if(AD.state==='running'||AD.state==='planning')return;
   var V=adView();if(!V)return;
   AD.err='';
   if(skins!==undefined)AD.skins=!!skins;else if(AD.skins===undefined)AD.skins=!!(AD.last&&AD.last.skins);
   if(adOffline()){AD.state='error';AD.err='需要联网（本次启动无网络）';return;}
   if(V.content&&V.content.missing+V.content.paused===0&&!(V.content.busy>0))AD.packs=false;
   if(!AD.packs&&(!V.content||(V.content.missing+V.content.paused)>0)&&!(V.content&&V.content.busy>0)){
    if(globalThis.labRes&&globalThis.labRes.sendLua)globalThis.labRes.sendLua('content:download');
    AD.packs=true;
    log('wzm-res',{msg:'content packs started'});
   }
   if(!(V.ready&&V.menu)){AD.state='waiting';return;}
   AD.state='planning';
   (async function(){
    try{
     var P=await adPlan(AD.skins),need=0,have=0;
     for(var i=0;i<P.names.length;i++){
      if(i%3000===2999)await adYield();
      var nm=P.names[i];
      if(adSize(AD_ROOT+nm.slice(14,16)+'/'+nm)===P.sizes[i])have+=P.sizes[i];else need+=P.sizes[i];
     }
     AD.n=P.names.length;AD.total=P.total;AD.have0=have;AD.lists=P.lists;AD.skipped=P.skipped.length;
     log('wzm-res',{msg:'all detail plan',lists:P.lists,skipped:P.skipped.length,skins:AD.skins,files:P.names.length,total:P.total,have:have,need:need,user:!!user});
     if(!P.names.length){AD.state='error';AD.err='还没有可用地图清单：联网进一次游戏后再试';return;}
     var free=adFree();
     if(need&&free>=0&&free<need+1073741824){AD.state='error';AD.err='空间不足：还需 '+Math.ceil((need+1073741824-free)/1048576)+' MB';return;}
     if(!need){AD.state='done';AD.failed=0;adSave({state:'done',total:P.total,n:P.names.length,failed:0,skins:AD.skins,skipped:AD.skipped.length,t:Date.now()});log('wzm-res',{msg:'all detail already here'});adAfterDone();return;}
     mkdirs(AD_ROOT+'x');
     scheduleServer(true);
     for(var k=0;k<256;k++){try{c_mkdir(Memory.allocUtf8String(AD_ROOT+k.toString(16).padStart(2,'0')),0x1f8);}catch(e){}}
     var C=adC(),tl=[];
     for(var q=0;q<P.names.length;q++){if(q%50000===49999)await adYield();tl.push(P.names[q]+' '+P.sizes[q]);}
     var text=tl.join('\n')+'\n';
     AD.plan=Memory.allocUtf8String(text);AD.keep=[Memory.allocUtf8String(AD_ROOT),Memory.allocUtf8String(AD_BASE)];
     var r=C.start(AD.plan,AD.keep[0],AD.keep[1],AD.threads||32);
     if(r!==0)throw Error('could not start ('+r+')');
     AD.state='running';AD.t0=Date.now();AD.rounds++;AD.lastSave=0;
     if(AD.poll)clearInterval(AD.poll);
     AD.poll=setInterval(adPoll,1000);
    }catch(e){AD.state='error';AD.err=String(e&&e.message||e).slice(0,160);log('wzm-res',{error:AD.err});}
   })();
  }
  function adCmd(v){
   if(v==='pause'){if(AD.cm&&AD.state==='running')AD.cm.cells.ST.add(24).writeS64(1);return;}
   if(v==='start')adStart(true);
   if(v==='skins')adStart(true,true);
  }
  function adState(){
   var L=AD.last||{};
   if(AD.state==='waiting'&&adReady())adStart(false);
   /* Only a live/paused download needs the 62x4 native counters. Every pump snapshots state;
      scanning them while idle/waiting/done was pure engine-thread overhead. */
   if(AD.state==='running'||AD.state==='paused'){
    var c=adCounts();
    return {state:AD.state,n:AD.n,total:AD.total,have:AD.have0+c.bytes,done:c.dl+c.there,failed:c.failed};
   }
   if(AD.state==='done')return {state:'done',n:AD.n,total:AD.total,failed:(AD.failed||0)+(AD.skipped||0),skins:!!AD.skins};
   if(AD.state)return {state:AD.state,err:AD.err,total:AD.total||L.total||0};
   return L.state==='done'?{state:'done',n:L.n,total:L.total,failed:(L.failed||0)+(L.skipped||0),skins:!!L.skins,before:true}:{state:'',total:L.total||0};
  }

  /* 游戏自己的内容 streamer 会直连 cod-assets.cdn.callofduty.com:80；把这段连接引到本机
     的 adc 服务器，服务器从 wzm_cdni 目录回答（离线时只答已有的，在线时缺的会补下并留存）。 */
  function ensureServer(){
   if(AD.server||AD.serverErr)return;
   var C=adC(),port=C.srv();
   if(port<=0)throw Error('server: '+port);
   var off=adOffline();
   C.cells.SV.add(56).writeS64(off?0:1);
   var LO=Memory.allocUtf8String('127.0.0.1'),ips=new Set();
   var hex=function(p,n){var h='';for(var k=0;k<n;k++)h+=(p.add(k).readU8()+256).toString(16).slice(1);return h;};
   var v4=Memory.alloc(16),v6=Memory.alloc(28);
   v4.writeByteArray([2,0,port>>8,port&255,127,0,0,1,0,0,0,0,0,0,0,0]);
   v6.writeByteArray([10,0,port>>8,port&255,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0xff,0xff,127,0,0,1,0,0,0,0]);
   var gai=Interceptor.attach(libc.getExportByName('getaddrinfo'),{
    onEnter:function(a){
     this.cdn=false;
     var s=null;try{s=a[0].isNull()?'':a[0].readCString();}catch(e){return;}
     if(s!==AD_HOST)return;
     if(off){
      a[0]=LO;
      if(!a[2].isNull()){var h=Memory.alloc(64);h.writeByteArray(a[2].readByteArray(48));h.writeS32(h.readS32()&~0x400);h.add(4).writeS32(2);a[2]=h;this.h=h;}
      return;
     }
     this.cdn=true;this.res=a[3];
    },
    onLeave:function(r){
     if(!this.cdn||r.toInt32()!==0)return;
     try{
      for(var ai=this.res.readPointer(),k=0;!ai.isNull()&&k<32;ai=ai.add(40).readPointer(),k++){
       var fam=ai.add(4).readS32(),sa=ai.add(32).readPointer();if(sa.isNull())continue;
       if(fam===2)ips.add('4:'+hex(sa.add(4),4));else if(fam===10)ips.add('6:'+hex(sa.add(8),16));
      }
     }catch(e){}
    }
   });
   var con=Interceptor.attach(libc.getExportByName('connect'),{
    onEnter:function(a){
     var sa=a[1];if(sa.isNull())return;
     var fam=sa.readU16();if(sa.add(2).readU8()!==0||sa.add(3).readU8()!==80)return;
     var hit=false;
     if(fam===2){var ip=sa.add(4).readU32();hit=off?ip===0x0100007f:ips.has('4:'+hex(sa.add(4),4));if(hit)a[1]=v4;}
     else if(fam===10){hit=!off&&ips.has('6:'+hex(sa.add(8),16));if(hit){a[1]=v6;a[2]=ptr(28);}}
     if(hit&&!off){
      var T=C.cells.TIDS,me=this.threadId;
      for(var k=0;k<64;k++)if(T.add(4*k).readS32()===me){a[1]=sa;hit=false;break;}
     }
    }
   });
   AD.server={port:port,offline:off,gai:gai,con:con,keep:[LO,v4,v6]}
   ;log('wzm-res',{msg:'content server',port:port,offline:off});
  }
  /* 从泵里调 ensureServer 会装 CModule/Interceptor（会暂停其它线程），必须走定时器线程。
     同拍多个 tick 用一个 queued 标志合并。 */
  /* The engine pump only arms this once. libc access/statvfs run on the Frida timer
     thread, never on every pump. adStartNow explicitly re-arms it after creating AD_ROOT. */
  function scheduleServer(force){
   if(AD.server||AD.serverErr||AD.srvQueued)return;
   if(!force&&AD.srvTried)return;
   AD.srvTried=true;AD.srvQueued=true;
   setTimeout(function(){
    AD.srvQueued=false;
    if(AD.server||AD.serverErr)return;
    if(!force&&!exists(AD_ROOT))return;
    try{ensureServer();}catch(e){AD.serverErr=String(e&&e.message||e).slice(0,140);log('wzm-res',{error:'server: '+AD.serverErr});}
   },0);
  }
  function tick(){
   var V=adView();if(!V)return;
   if(AD.packs&&V.content&&(V.content.missing+V.content.paused)===0&&!(V.content.busy>0))AD.packs=false;
   if(AD.state==='waiting'&&adReady())adStart(false);
   if(adReady())scheduleServer(false);
  }
  /* Follow-up on the Lua content-pack state only while a task is pending: paused/error/done
     without a round timer must let the engine pump sleep. */
  function contentFollow(){
   if(!AD.packs)return false;
   if(AD.roundTimer)return true;
   return AD.state!=='paused'&&AD.state!=='error'&&AD.state!=='done';
  }
  function needsPump(){
   if(contentFollow())return true;
   if(AD.state==='waiting')return adReady();
   return !AD.server&&!AD.serverErr&&!AD.srvQueued&&!AD.srvTried&&adReady();
  }
  /* Manager keeps Lua's CDN content query alive while the content-pack follow-up needs it. */
  function wantsContent(){return contentFollow();}
  return {tick:tick,needsPump:needsPump,wantsContent:wantsContent,state:adState,cmd:adCmd};
  })();
 }catch(e){
  globalThis.labResADErr=String(e&&e.message||e).slice(0,180);
  try{log('wzm-res',{error:'alldl init: '+globalThis.labResADErr});}catch(_){}
 }
}
