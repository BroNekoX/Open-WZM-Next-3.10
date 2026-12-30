
/* laboffline：没有网络 / 有网卡但上不了外网时的启动路径。
 * 来源 otherwzm 202612150935 [netretry]/[bdlan]/[cdnioff]（wzm_android.js:2270-2344, 3819-4019）。
 * 三件事：
 *  1) 在线上网失败后不再每帧拆连接（netretry）；拔掉外网时 Demonware 转 LAN 启动（bdlan）。
 *  2) 在线启动时记录游戏请求的 prod.cdni 小文件，就绪后用同一 libcurl 再取一份留存。
 *  3) 离线（或 DNS 证明外网不可用）时，把 CDNi 的 curl URL 改到本机 127.0.0.1 的
 *     Socket 服务，由它回答已存的文件；并临时把 Android 的网络状态报成有线已连接，
 *     让引擎能建起启动页。这是启动所以能过 CDNI 校验的唯一通道 —— 不放行假状态。
 * 需要的 libgame 偏移：0x17f5270 / 0x77c2fc0 / 0x77c2fc4 / 0x374ccb0 / 0x48df7a4，
 * 均已字节核对（abi/3.10-cn.json）。 */
if(!globalThis.labOfflineStart){
 try{
  globalThis.labOfflineStart=(function(){
   'use strict';
   var B=Process.getModuleByName('libgame.so').base;
   var libc=Process.getModuleByName('libc.so');
   var DIR='/sdcard/Android/data/com.activision.callofduty.wzm310x/files/';
   var c_access=new NativeFunction(libc.getExportByName('access'),'int',['pointer','int']);
   var c_mkdir=new NativeFunction(libc.getExportByName('mkdir'),'int',['pointer','int']);
   var c_rename=new NativeFunction(libc.getExportByName('rename'),'int',['pointer','pointer']);
   var c_unlink=new NativeFunction(libc.getExportByName('unlink'),'int',['pointer']);
   function exists(p){try{return c_access(Memory.allocUtf8String(p),0)===0;}catch(e){return false;}}
   function readText(p){try{return File.readAllText(p);}catch(e){return null;}}
   function writeFile(p,data){
    var t=p+'.tmp',f=new File(t,'wb');f.write(data);f.flush();f.close();
    if(c_rename(Memory.allocUtf8String(t),Memory.allocUtf8String(p))!==0)throw Error('rename failed: '+p);
   }
   function hexAt(addr,n){
    var a=new Uint8Array(addr.readByteArray(n)),s='';
    for(var i=0;i<n;i++)s+=(a[i]+256).toString(16).slice(1);
    return s;
   }
   function inMatch(){return globalThis.labInMatch===1;}
   function sleep(ms){return new Promise(function(r){setTimeout(r,ms);});}

   // ---- netretry：在线服务连不上时，两次之后暂停重试（热路径留在 CModule） ----
   var NR={n:0,gave:0,allow:0,logs:0,wait:120000,cells:null,target:null,clk:null,logfn:null,lock:null,cb:null,tick:null,timer:null,cm:null};
   var NR_FN=B.add(0x17f5270),NR_ST=B.add(0x77c2fc0),NR_MODE=B.add(0x77c2fc4);
   function setupNetRetry(){
    try{
     if(hexAt(NR_FN,8)!=='ff4301d1fd7b01a9')throw Error('netretry signature');
     if(typeof Interceptor==='undefined'||typeof Interceptor.replace!=='function')throw Error('replace unavailable');
     if(!NR.cells||!NR.target||!NR.clk||!NR.logfn||!NR.lock)throw Error('netretry cells unavailable');
     NR.cb=new NativeCallback(function(kind,n){
      if(kind===0)log('wzm-net',{msg:'online-service retry '+n});
      else log('wzm-net',{msg:'online service unreachable: retries paused'});
     },'void',['int','int']);
     NR.logfn.writePointer(NR.cb);
     NR.target.writePointer(NR_FN);
     NR.clk.writePointer(libc.getExportByName('clock_gettime'));
     NR.tick=new NativeFunction(OFFCM.offline_net_tick,'void',['int']);
     /* C 侧通过原址调用原函数（Interceptor.replace 官方语义），热路径不跨回 JS。 */
     Interceptor.replace(NR_FN,OFFCM.offline_net_retry);
     NR.timer=setInterval(function(){
      NR.tick(inMatch()?1:0);
      NR.n=NR.cells.readS32();NR.gave=NR.cells.add(4).readS32();NR.allow=NR.cells.add(8).readS32();
      NR.logs=NR.cells.add(12).readS32();NR.wait=NR.cells.add(28).readS32();
     },5000);
     log('wzm-net',{msg:'online-service retry guard on'});
    }catch(e){log('wzm-net',{error:'netretry: '+String((e&&e.message)||e)});}
   }

   // ---- cdni：离线启动的 CDNi 文件缓存与本地应答 ----
   var CDO={dir:DIR+'wzm_cdni/',urls:{},n:0,mode:false,port:0,keep:[],served:0,miss:0,saved:0,err:'',have:false};
   globalThis.__labCdo=CDO;
   var CDO_RE=/^https:\/\/(prod\.cdni\.callofduty\.com|dev\.cdni\.callofduty\.com|cod-assets\.cdn\.callofduty\.com)(\/[^?#]*)?/;
   /* Cached CDNi is only for getting from the boot page to the FrontEnd. Large shards and
      _aggregate packs are streamed content: re-downloading them here blocked the JS thread
      (25 s curl timeout, whole response kept in JS chunks) even though the game already
      owns those assets. Keep the startup manifests only. */
   function cdoCacheable(u){
    var mm=CDO_RE.exec(u);
    return !!(mm&&mm[1]==='prod.cdni.callofduty.com'&&/^\/wzm\/shard_cdn\/android\/_manifest\//.test(mm[2]||''));
   }
   function cdoFile(host,path){
    return CDO.dir+host+'/'+String(path||'/').replace(/^\/+/,'').replace(/\.\.+/g,'_').replace(/\/$/,'/_index');
   }
   function cdoMkdirs(file){
    var parts=file.split('/'),p='';
    for(var i=1;i<parts.length-1;i++){p+='/'+parts[i];try{c_mkdir(Memory.allocUtf8String(p),0x1f8);}catch(e){}}
   }
   function cdoOffline(){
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
     fif(head);CDO.ifs=up.join(',');return up.length===0;
    }catch(e){return false;}
   }
   async function cdoServe(conn){
    try{
     var pend='';
     for(var nreq=0;nreq<5000;nreq++){
      while(pend.indexOf('\r\n\r\n')<0&&pend.length<16384){
       var buf=await conn.input.read(4096);if(!buf||buf.byteLength===0){pend=null;break;}
       pend+=String.fromCharCode.apply(null,new Uint8Array(buf));
      }
      if(pend===null||pend.indexOf('\r\n\r\n')<0)break;
      var cut=pend.indexOf('\r\n\r\n')+4,req=pend.slice(0,cut);pend=pend.slice(cut);
      var line=req.split('\r\n')[0]||'',m=/^(GET|HEAD) \/([^ ]*) HTTP/.exec(line);
      var status=404,body=new ArrayBuffer(0),extra='',raw=false,asset=false,hlen=-1;
      if(m){
       var full=m[2].split('?')[0],host,path;
       if(/^android\/wzm_/.test(full)){raw=true;host='cod-assets.cdn.callofduty.com';path='/'+full;}
       else{var i=full.indexOf('/');host=i<0?full:full.slice(0,i);path=i<0?'/':full.slice(i);}
       asset=host==='cod-assets.cdn.callofduty.com';
       if(host==='dev.cdni.callofduty.com')status=403;
       else if(/\/ff\//.test(path))status=404;
       else{
        var f=cdoFile(host,path),all=null;
        if(exists(f))try{all=File.readAllBytes(f);}catch(e){all=null;}
        if(all){
         status=200;body=all;
         var rg=/\r\nrange: *bytes=(\d*)-(\d*)/i.exec(req);
         if(rg){
          var n=all.byteLength,a=rg[1]===''?Math.max(0,n-Number(rg[2])):Number(rg[1]);
          var z=rg[1]===''||rg[2]===''?n-1:Math.min(n-1,Number(rg[2]));
          if(a<=z){body=all.slice(a,z+1);status=206;extra='Content-Range: bytes '+a+'-'+z+'/'+n+'\r\n';}
         }
         if(asset){CDO.assets=(CDO.assets||0)+1;CDO.assetBytes=(CDO.assetBytes||0)+body.byteLength;}
         else CDO.served++;
        }else if(asset)CDO.amiss=(CDO.amiss||0)+1;
        else if(CDO.miss++<30)log('wzm-cdni',{msg:'offline: not saved: '+host+path});
       }
       if(asset){var k=(CDO.assets||0)+(CDO.amiss||0);if(k<=3||k%500===0)log('wzm-cdni',{msg:'offline: detail '+path.slice(0,80)+' -> '+status,from_phone:CDO.assets||0,missing:CDO.amiss||0});}
       else if(CDO.served+CDO.miss<=40)log('wzm-cdni',{msg:'offline: '+m[1]+' '+host+path+' -> '+status});
       if(m[1]==='HEAD'){var nn=body.byteLength;body=new ArrayBuffer(0);if(raw)hlen=nn;else extra+='X-Len: '+nn+'\r\n';}
      }
      // 非 raw 请求答复前等 150ms：游戏的 bdHTTP 写回调在同一拍会读还没设好的字段（老外实测）。
      if(!raw)await sleep(150);
      var keep=raw&&!/\r\nconnection: *close/i.test(req);
      var head='HTTP/1.1 '+status+(status===200?' OK':status===206?' Partial Content':status===403?' Forbidden':' Not Found')+
       '\r\nContent-Length: '+(hlen>=0?hlen:body.byteLength)+'\r\nContent-Type: application/octet-stream\r\n'+extra+
       'Connection: '+(keep?'keep-alive':'close')+'\r\n\r\n';
      var hb=new Uint8Array(head.length);for(var j=0;j<head.length;j++)hb[j]=head.charCodeAt(j)&255;
      await conn.output.writeAll(hb.buffer);
      if(body.byteLength)await conn.output.writeAll(body);
      if(!keep)break;
     }
    }catch(e){if(CDO.errN=(CDO.errN||0)+1,CDO.errN<=5)log('wzm-cdni',{error:'serve: '+String((e&&e.message)||e)});}
    try{await conn.close();}catch(e){}
   }
   async function cdoServer(){
    var lis=await Socket.listen({family:'ipv4',host:'127.0.0.1',port:0});
    CDO.port=lis.port;CDO.lis=lis;
    log('wzm-cdni',{msg:'offline: local CDNi responder on 127.0.0.1:'+CDO.port});
    for(;;){var c=await lis.accept();cdoServe(c);}
   }
   function cdoWired(up){
    var P='pointer',art=Process.getModuleByName('libart.so');
    var vmb=Memory.alloc(8),nb=Memory.alloc(4);
    new NativeFunction(art.getExportByName('JNI_GetCreatedJavaVMs'),'int',[P,'int',P])(vmb,1,nb);
    var vm=vmb.readPointer();if(vm.isNull())throw Error('no JavaVM');
    var vt=vm.readPointer();
    var attach=new NativeFunction(vt.add(4*8).readPointer(),'int',[P,P,P]);
    var detach=new NativeFunction(vt.add(5*8).readPointer(),'int',[P]);
    var eb=Memory.alloc(8);if(attach(vm,eb,ptr(0))!==0)throw Error('AttachCurrentThread');
    var env=eb.readPointer(),t=env.readPointer();
    var g=function(i,r,a){return new NativeFunction(t.add(i*8).readPointer(),r,a);};
    var FindClass=g(6,P,[P,P]),ExClear=g(17,'void',[P]),ExCheck=g(228,'uint8',[P]),GetMethodID=g(33,P,[P,P,P,P]),
      CallObjA=g(36,P,[P,P,P,P]),GetStaticMethodID=g(113,P,[P,P,P,P]),CallStaticObjA=g(116,P,[P,P,P,P]),
      CallStaticVoidA=g(143,'void',[P,P,P,P]),NewStringUTF=g(167,P,[P,P]),PushLocalFrame=g(19,'int',[P,'int']),
      PopLocalFrame=g(20,P,[P,P]);
    var cs=function(s){return Memory.allocUtf8String(s);};
    var ok=function(v,w){if(ExCheck(env)){ExClear(env);throw Error(w);}if(v!==undefined&&v.isNull&&v.isNull())throw Error(w+' null');return v;};
    PushLocalFrame(env,16);
    try{
     var at=ok(FindClass(env,cs('android/app/ActivityThread')),'ActivityThread');
     var app=ok(CallStaticObjA(env,at,ok(GetStaticMethodID(env,at,cs('currentApplication'),cs('()Landroid/app/Application;')),'currentApplication'),ptr(0)),'app');
     var ctx=ok(FindClass(env,cs('android/content/Context')),'Context');
     var ld=ok(CallObjA(env,app,ok(GetMethodID(env,ctx,cs('getClassLoader'),cs('()Ljava/lang/ClassLoader;')),'getClassLoader'),ptr(0)),'loader');
     var lcc=ok(FindClass(env,cs('java/lang/ClassLoader')),'ClassLoader');
     var a=Memory.alloc(24);a.writePointer(NewStringUTF(env,cs('com.activision.game.NetworkStateManager')));
     var cls=ok(CallObjA(env,ld,ok(GetMethodID(env,lcc,cs('loadClass'),cs('(Ljava/lang/String;)Ljava/lang/Class;')),'loadClass'),a),'NetworkStateManager');
     var mm=ok(GetStaticMethodID(env,cls,cs('nativeWiredStateChanged'),cs('(ZZZ)V')),'nativeWiredStateChanged');
     var v=up?1:0;a.writeU64(v);a.add(8).writeU64(v);a.add(16).writeU64(v);
     CallStaticVoidA(env,cls,mm,a);ok(undefined,'call');
    }finally{PopLocalFrame(env,ptr(0));detach(vm);}
   }
   function cdoSave(){
    if(CDO.saving)return false;
    var om=globalThis.labOmInstall;
    if(!om||typeof om.httpGet!=='function'){log('wzm-cdni',{msg:'save deferred: httpGet unavailable'});return false;}
    CDO.saving=true;
    (async function(){
     var saved=0,failed=0,kept=0,last='';
     try{
      for(var pass=0;pass<2;pass++){
       var list=Object.keys(CDO.urls).filter(cdoCacheable);
       for(var i=0;i<list.length;i++){
        var u=list[i],mm=CDO_RE.exec(u);if(!mm)continue;
        var f=cdoFile(mm[1],mm[2]),stamp=f+'.t';
        var lastAt=Number(readText(stamp)||0);
        if(Date.now()-lastAt<86400000&&exists(f)){kept++;continue;}
        cdoMkdirs(f);
        var err=om.httpGet(u,f+'.dl')||'';
        if(err&&/^error 22/.test(err)){try{writeFile(stamp,String(Date.now()));}catch(e){}try{c_unlink(Memory.allocUtf8String(f+'.dl'));}catch(e){}continue;}
        if(err){failed++;last=u+' '+String(err).slice(0,180);if(failed<=3)log('wzm-cdni',{msg:'save failed: '+u,error:String(err).slice(0,150)});try{c_unlink(Memory.allocUtf8String(f+'.dl'));}catch(e){}continue;}
        if(c_rename(Memory.allocUtf8String(f+'.dl'),Memory.allocUtf8String(f))===0){writeFile(stamp,String(Date.now()));saved++;kept++;}
        if(i%4===3)await sleep(0);
       }
       if(!failed||pass===1)break;
       log('wzm-cdni',{msg:'some CDNi files failed; retry in 10 s',failed:failed});
       await sleep(10000);failed=0;
      }
      CDO.lastErr=last;
      /* 只有真的留下文件才写 urls.json；空清单不算“有离线缓存”。 */
      if(kept>0)try{cdoMkdirs(CDO.dir+'x');writeFile(CDO.dir+'urls.json',JSON.stringify(Object.keys(CDO.urls).slice(0,300)));}catch(e){}
      CDO.saved=saved;CDO.failed=failed;CDO.kept=kept;if(kept>0)CDO.have=true;
      log('wzm-cdni',{msg:'online: CDNi files kept for offline starts',asked:Object.keys(CDO.urls).length,saved:saved,failed:failed});
     }catch(e){log('wzm-cdni',{error:'save: '+String((e&&e.message)||e)});}
     CDO.saving=false;
    })();
    return true;
   }
   // ---- 共用的 CModule：线上重试、bdlan 与 DNS 探针（不碰主线程） ----
   var BDL={cells:null};
   var OFFCM=null;
   try{
    BDL.cells=Memory.alloc(64);BDL.cells.writeByteArray(new Uint8Array(64));
    CDO.dns=Memory.alloc(16);CDO.dns.writeByteArray(new Uint8Array(16));
    var dnsGai=Memory.alloc(8),dnsFai=Memory.alloc(8);
    dnsGai.writePointer(libc.getExportByName('getaddrinfo'));
    dnsFai.writePointer(libc.getExportByName('freeaddrinfo'));
    if(!NR.cells){NR.cells=Memory.alloc(64);NR.cells.writeByteArray(new Uint8Array(64));NR.cells.add(28).writeS32(120000);}
    if(!NR.target){NR.target=Memory.alloc(8);NR.target.writePointer(NR_FN);}
    if(!NR.clk){NR.clk=Memory.alloc(8);NR.clk.writePointer(ptr(0));}
    if(!NR.logfn){NR.logfn=Memory.alloc(8);NR.logfn.writePointer(ptr(0));}
    if(!NR.lock){NR.lock=Memory.alloc(16);NR.lock.writeByteArray(new Uint8Array(16));}
    OFFCM=new CModule(`/*__C_INCLUDE__:offline_start.c__*/`,{BL:BDL.cells,DNS:CDO.dns,gai_fn:dnsGai,fai_fn:dnsFai,
      NR:NR.cells,nr_target:NR.target,nr_logfn:NR.logfn,clk_fn:NR.clk,nr_lock:NR.lock,nr_state:NR_ST,nr_mode:NR_MODE});
    BDL.cm=OFFCM;NR.cm=OFFCM;   /* Interceptor 只留函数指针；CModule 必须挂到长期对象上，否则 GC 后调用 SIGILL */
    setupNetRetry();
    if(hexAt(B.add(0x374ccb0),8)!=='ff4306d1fd7b14a9')throw Error('bdlan signature');
    Interceptor.attach(B.add(0x374ccb0),{onEnter:OFFCM.offline_bdlan_enter,onLeave:OFFCM.offline_bdlan_leave});
    BDL.stat=function(){return {lan:BDL.cells.readS32(),fails:BDL.cells.add(4).readS32(),discoveryOff:BDL.cells.add(8).readS32(),status:BDL.cells.add(12).readS32()};};
    var said='';
    BDL.timer=setInterval(function(){try{
     if(globalThis.labBooted){clearInterval(BDL.timer);return;}
     var st=BDL.stat(),k=st.lan+'/'+st.discoveryOff+'/'+st.status;
     if(st.lan&&k!==said&&(BDL.n||0)<20){said=k;BDL.n=(BDL.n||0)+1;log('wzm-net',{msg:'Demonware: internet discovery failed, LAN mode',stat:st});}
    }catch(e){}},2000);
    log('wzm-net',{msg:'Demonware LAN fallback on'});
   }catch(e){log('wzm-net',{error:'bdlan: '+String((e&&e.message)||e)});}

   // ---- CDNi 离线/无外网检查 ----
   try{
    CDO.have=exists(CDO.dir+'urls.json');
    CDO.mode=CDO.have&&cdoOffline();
    var cdoStart=function(){return cdoServer().catch(function(e){CDO.err=String(e);CDO.mode=false;log('wzm-cdni',{error:'responder: '+CDO.err});});};
    if(CDO.mode){
     cdoStart();
     setTimeout(function(){if(!CDO.mode)return;try{cdoWired(true);CDO.wired=true;log('wzm-cdni',{msg:'offline: wired network state set for start page'});}catch(e){log('wzm-cdni',{error:'wired: '+String((e&&e.message)||e)});}},300);
     CDO.wiredTimer=setInterval(function(){if(!globalThis.labBooted||!CDO.wired)return;clearInterval(CDO.wiredTimer);try{cdoWired(false);CDO.wired=false;log('wzm-cdni',{msg:'offline: game ready, wired state removed'});}catch(e){log('wzm-cdni',{error:'wired off: '+String((e&&e.message)||e)});}},1000);
    }else if(CDO.have&&OFFCM){
     // 有网卡但上不了外网（Wi-Fi 没有出口 / 移动数据没有数据）：在独立 glib 线程里试解析。
     try{
      new NativeFunction(OFFCM.offline_dns_start,'void',[])();
      CDO.dnsT0=Date.now();
      CDO.dnsTimer=setInterval(function(){try{
       var st=CDO.dns.readS32();if(!st){if(Date.now()-CDO.dnsT0>60000)clearInterval(CDO.dnsTimer);return;}
       clearInterval(CDO.dnsTimer);
       if(st===2&&!CDO.mode){CDO.mode=true;cdoStart();log('wzm-cdni',{msg:'network has no internet (CDNi host not found): saved files used',after:Date.now()-CDO.dnsT0});}
      }catch(e){}},250);
     }catch(e){log('wzm-cdni',{error:'dns probe: '+String((e&&e.message)||e)});}
    }
   }catch(e){log('wzm-cdni',{error:String((e&&e.message)||e)});}

   // ---- curl_easy_setopt(h, CURLOPT_URL=10002, url) 监听 + 离线改写 ----
   try{
    CDO.hook=Interceptor.attach(B.add(0x48df7a4),{
     onEnter:function(a){
      if(a[1].toInt32()!==10002)return;
      var u;try{u=a[2].readCString();}catch(e){return;}
      var mm=u&&CDO_RE.exec(u);if(!mm)return;
      if(mm[1]!=='cod-assets.cdn.callofduty.com'&&cdoCacheable(u)&&!CDO.urls[u]&&CDO.n<300){CDO.urls[u]=1;CDO.n++;if(CDO.n<=30)log('wzm-cdni',{msg:(CDO.mode?'offline':'online')+' url '+u.slice(0,200)});}
      if(!CDO.mode||!CDO.port||mm[1]==='cod-assets.cdn.callofduty.com')return;
      var nu=Memory.allocUtf8String('http://127.0.0.1:'+CDO.port+'/'+u.slice(8));
      CDO.keep.push(nu);if(CDO.keep.length>4000)CDO.keep.splice(0,2000);
      a[2]=nu;
     }
    });
    log('wzm-cdni',{msg:'curl URL hook on'});
   }catch(e){log('wzm-cdni',{error:'curl hook: '+String((e&&e.message)||e)});}
   if(!CDO.mode){
    CDO.saveTimer=setInterval(function(){if(!globalThis.labBooted)return;clearInterval(CDO.saveTimer);setTimeout(function(){try{if(!CDO.mode)cdoSave();}catch(e){log('wzm-cdni',{error:'save: '+String((e&&e.message)||e)});}},20000);},5000);
   }
   log('wzm-cdni',{msg:CDO.mode?'no network: offline start with saved CDNi files':(CDO.have?'network: normal start (CDNi files ready)':'network: normal start (no CDNi files yet; saved after this start)')});
   return {CDO:CDO,NR:NR,BDL:BDL};
  })();
 }catch(e){
  globalThis.labOfflineStartErr=String((e&&e.message)||e).slice(0,180);
  try{log('wzm-net',{error:'offline init: '+globalThis.labOfflineStartErr});}catch(_){}
 }
}
