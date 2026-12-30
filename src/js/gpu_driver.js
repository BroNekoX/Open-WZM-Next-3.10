/* gpu_driver.js — optional custom Vulkan driver for Adreno, default stock.
 * Adapted from WZM Recomp RC64 [gpudrv] (2026-12-22) to our private paths and
 * bridge. Guard bytes below were verified static against our libgame.so. No
 * driver is opened unless wzm_gpudrv.json has a valid active entry; failure
 * before the main menu clears it on the next start. */
if(!globalThis.__wzmGD){
 (function(){
 'use strict';
 var LDIR='/data/user/0/com.activision.callofduty.wzm310x/files/';
 var FILE=LDIR+'wzm_gpudrv.json', ROOT=LDIR+'gpudrv/';
 var GD={show:false,st:null,mod:null,handle:null,cur:null,gpu:'',opened:0,keep:[],busy:'',msg:'',err:'',crashed:false,cmd:null,state:null};
 globalThis.__wzmGD=GD;
 var libc=Process.getModuleByName('libc.so');
 function cfn(n,r,a){return new NativeFunction(libc.getExportByName(n),r,a);}
 var c_access=cfn('access','int',['pointer','int']), c_mkdir=cfn('mkdir','int',['pointer','int']), c_unlink=cfn('unlink','int',['pointer']);
 var c_rename=cfn('rename','int',['pointer','pointer']);
 function S(v){var p=Memory.allocUtf8String(v);return p;}
 function exists(p){try{return c_access(S(p),0)===0;}catch(_){return false;}}
 function mkdir(p){try{c_mkdir(S(p),0x1c0);}catch(_){}}
 function unlink(p){try{c_unlink(S(p));}catch(_){}}
 function gdLog(o){try{log('wzm-gpudrv',o);}catch(_){}}
 function readJSON(p){try{return JSON.parse(File.readAllText(p));}catch(_){return null;}}
 function writeFile(p,data){
  var t=p+'.tmp',f=new File(t,'wb');
  try{f.write(data);f.flush();}finally{f.close();}
  if(c_rename(S(t),S(p))!==0)throw Error('rename failed: '+p);
 }
 function save(){try{writeFile(FILE,JSON.stringify(GD.st));return true;}catch(e){gdLog({error:'save: '+e});return false;}}
 function entry(id){for(var i=0;i<GD.st.list.length;i++)if(GD.st.list[i].id===id)return GD.st.list[i];return null;}
 function arm(){GD.st.armed=1;if(!save())throw Error('wzm_gpudrv.json cannot be written');}
 function disarm(){if(GD.st&&!GD.crashed&&(GD.st.armed||GD.st.half)){GD.st.armed=GD.st.half=0;save();}}
 function fail(id,why){
  GD.st.bad={id:id,name:(entry(id)||{}).name||id,why:String(why).slice(0,200)};GD.st.active='';GD.st.armed=0;save();
  gdLog({msg:'back to the phone\'s own driver',id:id,why:String(why)});
 }
 function soname(ab){
  var v=new DataView(ab),u64=function(o){return v.getUint32(o,true)+v.getUint32(o+4,true)*4294967296;};
  if(v.getUint32(0,true)!==0x464c457f||v.getUint8(4)!==2)throw Error('libvulkan.so: not a 64-bit ELF file');
  var po=u64(32),n=v.getUint16(56,true),seg=[],dyn=null,i;
  for(i=0;i<n;i++){var o=po+56*i,t=v.getUint32(o,true),s={off:u64(o+8),va:u64(o+16),size:u64(o+32)};if(t===1)seg.push(s);else if(t===2)dyn=s;}
  if(!dyn)throw Error('libvulkan.so: no dynamic segment');
  var str=-1,so=-1;
  for(o=dyn.off;o<dyn.off+dyn.size;o+=16){var tag=u64(o);if(tag===0)break;if(tag===5)str=u64(o+8);else if(tag===14)so=u64(o+8);}
  var sg=null;for(i=0;i<seg.length;i++)if(str>=seg[i].va&&str<seg[i].va+seg[i].size)sg=seg[i];
  if(!sg||so<0)throw Error('libvulkan.so: no soname');
  var at=str-sg.va+sg.off+so,old='libvulkan.so',neu='libvulkwz.so',a=new Uint8Array(ab);
  for(i=0;i<=old.length;i++)if(a[at+i]!==(old.charCodeAt(i)||0))throw Error('libvulkan.so: other soname');
  for(i=0;i<neu.length;i++)a[at+i]=neu.charCodeAt(i);
 }
 function load(folder,lib){
  var lk=Process.findModuleByName('linker64');if(!lk)throw Error('no linker64');
  var keep=function(s){var p=S(s);GD.keep.push(p);return p;};
  var ld=function(n,r,a){var p=lk.findExportByName('__loader_'+n);if(!p)throw Error('linker: no '+n);return new NativeFunction(p,r,a);};
  var P='pointer';
  var createNs=ld('android_create_namespace',P,[P,P,P,'uint64',P,P,P]),dlopenExt=ld('android_dlopen_ext',P,[P,'int',P,P]);
  var getNs=ld('android_get_exported_namespace',P,[P]),linkNs=ld('android_link_namespaces','bool',[P,P,P]),dlerr=ld('dlerror',P,[]);
  var dlsym=new NativeFunction(Process.getModuleByName('libdl.so').getExportByName('dlsym'),P,[P,P]);
  var why=function(){var e=dlerr();return e.isNull()?'unknown reason':e.readUtf8String();};
  var sys=Process.findModuleByName('libvulkan.so')||Module.load('libvulkan.so');
  if(!sys)throw Error('no system Vulkan loader');
  var caller=sys.getExportByName('vkCreateInstance');
  var extOf=function(ns){var x=Memory.alloc(48);x.writeByteArray(new Uint8Array(48).buffer);x.writeU64(0x200);x.add(40).writePointer(ns);return x;};
  var vendor=ptr(0),nsnames=['sphal','vendor','default'];
  for(var i=0;i<nsnames.length;i++){vendor=getNs(keep(nsnames[i]));if(!vendor.isNull())break;}
  if(vendor.isNull())throw Error('no vendor namespace');
  var PATHS=keep('/data:/vendor:/odm:/system/vendor:/system/lib64:/apex');
  var dns=createNs(keep('wzm-gpudrv'),keep(folder),keep(folder),2,PATHS,vendor,caller);
  if(dns.isNull())throw Error('driver namespace: '+why());
  linkNs(dns,ptr(0),keep('libandroid.so'));
  var drv=dlopenExt(keep(folder+'/'+lib),2,extOf(dns),caller);if(drv.isNull())throw Error('driver: '+why());
  var hmi=dlsym(drv,keep('HMI'));if(hmi.isNull())throw Error('driver: not an Android Vulkan driver (no HMI)');
  if(hmi.add(8).readPointer().readCString()!=='vulkan')throw Error('driver: not a Vulkan driver');
  mkdir(ROOT);
  var src=File.readAllBytes(sys.path&&sys.path[0]==='/'?sys.path:'/system/lib64/libvulkan.so');
  soname(src);
  var copy=ROOT+'libvulkwz.so';writeFile(copy,src);
  var vns=createNs(keep('wzm-vulkan'),keep(ROOT),keep('/system/lib64'),2,PATHS,ptr(0),caller);
  if(vns.isNull())throw Error('loader namespace: '+why());
  var h=dlopenExt(keep(copy),2,extOf(vns),caller);if(h.isNull())throw Error('loader: '+why());
  var at=dlsym(h,keep('vkCreateInstance')),mod=at.isNull()?null:Process.findModuleByAddress(at);
  if(!mod||mod.base.equals(sys.base))throw Error('loader: no second copy');
  var isDrv=function(p){return !p.isNull()&&/^vulkan\./.test((p.readUtf8String()||'').split('/').pop());};
  var sphal=null,slots=0;
  var cbS=new NativeCallback(function(n,fl){return isDrv(n)?drv:sphal(n,fl);},P,[P,'int']);
  var cbX=new NativeCallback(function(n,fl,x){return isDrv(n)?drv:dlopenExt(n,fl,x,caller);},P,[P,'int',P]);
  GD.keep.push(cbS,cbX);
  var imports=mod.enumerateImports();
  for(i=0;i<imports.length;i++){
   var im=imports[i],cb=im.name==='android_load_sphal_library'?cbS:im.name==='android_dlopen_ext'?cbX:null;
   if(!cb||!im.slot)continue;
   if(cb===cbS){sphal=new NativeFunction(im.slot.readPointer(),P,[P,'int']);slots++;}
   Memory.protect(im.slot.and(ptr(Process.pageSize-1).not()),Process.pageSize,'rw-');im.slot.writePointer(cb);
  }
  if(!slots)throw Error('loader: no driver import slot');
  var mmap=cfn('mmap',P,[P,'size_t','int','int','int','int64']),mprot=cfn('mprotect','int',[P,'size_t','int']),mremap=cfn('mremap',P,[P,'size_t','size_t','int',P]);
  var ranges=mod.enumerateRanges('r-x');
  for(i=0;i<ranges.length;i++){
   var r=ranges[i],t=mmap(ptr(0),r.size,3,0x22,-1,0);if(t.equals(ptr(-1)))throw Error('loader: mmap');
   Memory.copy(t,r.base,r.size);
   if(mprot(t,r.size,5)!==0||!mremap(t,r.size,r.size,3,r.base).equals(r.base))throw Error('loader: code pages');
  }
  var V=function(n,a){return new NativeFunction(mod.getExportByName(n),n==='vkGetPhysicalDeviceProperties'||n==='vkDestroyInstance'?'void':'int',a);};
  var ci=Memory.alloc(64),out=Memory.alloc(8),cnt=Memory.alloc(4),devs=Memory.alloc(64),props=Memory.alloc(1024);
  ci.writeByteArray(new Uint8Array(64).buffer);ci.writeU32(1);out.writeU64(0);cnt.writeU32(8);
  var vc=V('vkCreateInstance',[P,P,P]),r=vc(ci,ptr(0),out);if(r!==0)throw Error('vkCreateInstance '+r);
  var inst=out.readPointer(),gpu='',ver='';
  try{
   r=V('vkEnumeratePhysicalDevices',[P,P,P])(inst,cnt,devs);
   if(r<0||cnt.readU32()<1)throw Error('the driver does not know this phone\'s GPU ('+r+')');
   V('vkGetPhysicalDeviceProperties',[P,P])(devs.readPointer(),props);
   var ap=props.readU32();gpu=props.add(20).readUtf8String();ver=(ap>>>22&127)+'.'+(ap>>>12&1023)+'.'+(ap&4095);
  }finally{V('vkDestroyInstance',[P,P])(inst,ptr(0));}
  return {mod:mod,h:h,gpu:gpu,ver:ver};
 }

 /* Android file picker: wzm.FilePick added from the same 1.7 KB in-memory dex as RC64. */
 var GDP={dex:null,cls:null,ctor:null,cb:null,frag:null,act:null,loader:null};
 var GDP_DEX='ZGV4CjAzOADqd3MddfdZ/UpV0zJJ6gUIdEqhKtUXhLTcAgAAcAAAAHhWNBIAAAAAAAAAAEgCAAAKAAAAcAAAAAUAAACYAAAAAgAAAKwAAAAAAAAAAAAAAAMAAADEAAAAAQAAANwAAADgAQAA/AAAACIBAAAqAQAAOQEAADwBAABUAQAAbgEAAH4BAACBAQAAhwEAAJkBAAACAAAAAwAAAAQAAAAFAAAABgAAAAYAAAAEAAAAAAAAAAcAAAAEAAAAGAEAAAEAAAAAAAAAAwAAAAAAAAADAAEACAAAAAMAAAARAAAAAQAAAAAAAAABAAAAAAAAADoCAAAAAAAAAQABAAEAAAAUAQAABAAAAHAQAAAAAA4ABQAOAAMAAAAAAAAAAgAGPGluaXQ+AA1GaWxlUGljay5qYXZhAAFJABZMYW5kcm9pZC9hcHAvRnJhZ21lbnQ7ABhMYW5kcm9pZC9jb250ZW50L0ludGVudDsADkx3em0vRmlsZVBpY2s7AAFWAARWSUlMABBvbkFjdGl2aXR5UmVzdWx0AJ4Bfn5EOHsiYmFja2VuZCI6ImRleCIsImNvbXBpbGF0aW9uLW1vZGUiOiJyZWxlYXNlIiwiaGFzLWNoZWNrc3VtcyI6ZmFsc2UsIm1pbi1hcGkiOjI2LCJzaGEtMSI6ImZhY2VkZjQxYmJkMjhiNTYzZDFlOWUwOWM1ZjcyZDdjNWNhNTk4ZDUiLCJ2ZXJzaW9uIjoiOC4yLjItZGV2In0AAAABAQGBgAT8AQKBAgAMAAAAAAAAAAEAAAAAAAAAAQAAAAoAAABwAAAAAgAAAAUAAACYAAAAAwAAAAIAAACsAAAABQAAAAMAAADEAAAABgAAAAEAAADcAAAAASAAAAEAAAD8AAAAAyAAAAEAAAAUAQAAARAAAAEAAAAYAQAAAiAAAAoAAAAiAQAAACAAAAEAAAA6AgAAABAAAAEAAABIAgAA';
 function b64(str){
  var A='ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/',t={},i;
  for(i=0;i<64;i++)t[A[i]]=i;
  var out=new Uint8Array(Math.floor(str.replace(/=+$/,'').length*3/4)),o=0,acc=0,bits=0;
  for(i=0;i<str.length;i++){var ch=str[i];if(ch==='=')break;acc=((acc<<6)|t[ch])&0xffffff;bits+=6;if(bits>=8){bits-=8;out[o++]=(acc>>bits)&255;}}
  return out.buffer;
 }
 var JVM=null,JC={},CS={};
 function gs(v){return CS[v]||(CS[v]=Memory.allocUtf8String(v));}
 function jniEnv(){
  try{
   if(!JVM){var a=Process.getModuleByName('libart.so').getExportByName('JNI_GetCreatedJavaVMs');var gv=new NativeFunction(a,'int',['pointer','int','pointer']);var vb=Memory.alloc(8),vc=Memory.alloc(4);if(gv(vb,1,vc)!==0||vc.readS32()<1)return null;JVM=vb.readPointer();}
   var t=JVM.readPointer(),out=Memory.alloc(8);
   if(new NativeFunction(t.add(6*8).readPointer(),'int',['pointer','pointer','int'])(JVM,out,0x10006)===0)return out.readPointer();
   if(new NativeFunction(t.add(7*8).readPointer(),'int',['pointer','pointer','pointer'])(JVM,out,ptr(0))!==0)return null;return out.readPointer();
  }catch(_){return null;}
 }
 function J(env){
  var t=env.readPointer(),key=t.toString();if(JC[key])return JC[key];
  var g=function(i,r,a){return new NativeFunction(t.add(i*8).readPointer(),r,a);},P='pointer';
  var f={FindClass:g(6,P,[P,P]),ExceptionClear:g(17,'void',[P]),PushLocalFrame:g(19,'int',[P,'int']),PopLocalFrame:g(20,P,[P,P]),
   NewGlobalRef:g(21,P,[P,P]),DeleteGlobalRef:g(22,'void',[P,P]),DeleteLocalRef:g(23,'void',[P,P]),NewObjectA:g(30,P,[P,P,P,P]),GetObjectClass:g(31,P,[P,P]),GetMethodID:g(33,P,[P,P,P,P]),CallObjectMethodA:g(36,P,[P,P,P,P]),CallBooleanMethodA:g(39,'uint8',[P,P,P,P]),CallIntMethodA:g(51,'int',[P,P,P,P]),CallVoidMethodA:g(63,'void',[P,P,P,P]),GetFieldID:g(94,P,[P,P,P,P]),GetObjectField:g(95,P,[P,P,P]),GetStaticMethodID:g(113,P,[P,P,P,P]),CallStaticObjectMethodA:g(116,P,[P,P,P,P]),NewStringUTF:g(167,P,[P,P]),RegisterNatives:g(215,'int',[P,P,P,'int']),ExceptionCheck:g(228,'uint8',[P]),NewDirectByteBuffer:g(229,P,[P,P,'int64'])};
  JC[key]=f;return f;
 }
 function mid(env,obj,cache,name,sig){if(cache[name])return cache[name];var f=J(env),cls=f.GetObjectClass(env,obj),m=f.GetMethodID(env,cls,gs(name),gs(sig));if(f.ExceptionCheck(env))f.ExceptionClear(env);f.DeleteLocalRef(env,cls);if(m.isNull())throw Error('no method '+name);cache[name]=m;return m;}
 function jni(){
  var env=jniEnv();if(!env)throw Error('no JNIEnv');var f=J(env);
  var jv=function(vals){var a=Memory.alloc(8*Math.max(1,vals.length));for(var i=0;i<vals.length;i++){if(typeof vals[i]==='number')a.add(8*i).writeS64(vals[i]);else a.add(8*i).writePointer(vals[i]);}return a;};
  var chk=function(what,v){if(f.ExceptionCheck(env)){f.ExceptionClear(env);throw Error(what+' threw');}if(v!==undefined&&v.isNull())throw Error(what+': null');return v;};
  var obj=function(o,n,sig,a){var r=f.CallObjectMethodA(env,o,mid(env,o,{},n,sig),jv(a||[]));chk(n);return r;};
  var str=function(s){return chk('string',f.NewStringUTF(env,gs(s)));};
  return {env:env,f:f,jv:jv,chk:chk,obj:obj,str:str};
 }
 function activity(j){
  var env=j.env,f=j.f,P='pointer',fld=function(o,n,sig){var id=f.GetFieldID(env,f.GetObjectClass(env,o),gs(n),gs(sig));j.chk(n,id);return f.GetObjectField(env,o,id);};
  var at=j.chk('ActivityThread',f.FindClass(env,gs('android/app/ActivityThread')));
  var cur=f.GetStaticMethodID(env,at,gs('currentActivityThread'),gs('()Landroid/app/ActivityThread;'));j.chk('currentActivityThread',cur);
  var map=j.chk('activities',fld(j.chk('thread',f.CallStaticObjectMethodA(env,at,cur,j.jv([]))),'mActivities','Landroid/util/ArrayMap;'));
  var n=f.CallIntMethodA(env,map,mid(env,map,{},'size','()I'),j.jv([]));j.chk('size');
  for(var i=n-1;i>=0;i--){var rec=j.obj(map,'valueAt','(I)Ljava/lang/Object;',[i]);if(rec.isNull())continue;var a=fld(rec,'activity','Landroid/app/Activity;');if(!a.isNull())return a;}
  throw Error('no activity');
 }
 function pickClass(j,act){
  if(GDP.cls)return;var env=j.env,f=j.f;
  var raw=b64(GDP_DEX);GDP.dex=Memory.alloc(raw.byteLength);GDP.dex.writeByteArray(raw);
  var buf=j.chk('buffer',f.NewDirectByteBuffer(env,GDP.dex,raw.byteLength));
  var parent=j.chk('loader',j.obj(f.GetObjectClass(env,act),'getClassLoader','()Ljava/lang/ClassLoader;'));
  var imc=j.chk('InMemoryDexClassLoader',f.FindClass(env,gs('dalvik/system/InMemoryDexClassLoader')));
  var ctor=f.GetMethodID(env,imc,gs('<init>'),gs('(Ljava/nio/ByteBuffer;Ljava/lang/ClassLoader;)V'));j.chk('loader ctor',ctor);
  var loader=f.NewObjectA(env,imc,ctor,j.jv([buf,parent]));j.chk('new loader',loader);
  var cls=j.chk('FilePick',j.obj(loader,'loadClass','(Ljava/lang/String;)Ljava/lang/Class;',[j.str('wzm.FilePick')]));
  GDP.cb=new NativeCallback(function(e,thiz,req,res,data){try{picked(res,data);}catch(err){GD.busy='';GD.err='THE FILE COULD NOT BE OPENED';gdLog({error:'picked: '+err});}},'void',['pointer','pointer','int','int','pointer']);
  var nm=Memory.alloc(24);nm.writePointer(gs('onActivityResult'));nm.add(8).writePointer(gs('(IILandroid/content/Intent;)V'));nm.add(16).writePointer(GDP.cb);
  if(f.RegisterNatives(env,cls,nm,1)!==0)throw Error('RegisterNatives');
  var cc=f.GetMethodID(env,cls,gs('<init>'),gs('()V'));j.chk('ctor',cc);
  GDP.loader=f.NewGlobalRef(env,loader);GDP.ctor=cc;GDP.cls=f.NewGlobalRef(env,cls);
 }
 function fragment(j,add){
  var env=j.env,f=j.f,tr=j.obj(j.obj(GDP.act,'getFragmentManager','()Landroid/app/FragmentManager;'),'beginTransaction','()Landroid/app/FragmentTransaction;');
  if(add)j.obj(tr,'add','(Landroid/app/Fragment;Ljava/lang/String;)Landroid/app/FragmentTransaction;',[GDP.frag,j.str('wzm.FilePick')]);
  else j.obj(tr,'remove','(Landroid/app/Fragment;)Landroid/app/FragmentTransaction;',[GDP.frag]);
  f.CallIntMethodA(env,tr,mid(env,tr,{},'commitAllowingStateLoss','()I'),j.jv([]));j.chk('commit');
 }
 function pickEnd(j){if(!GDP.frag)return;try{fragment(j,false);}catch(e){gdLog({error:'fragment: '+e});}j.f.DeleteGlobalRef(j.env,GDP.frag);j.f.DeleteGlobalRef(j.env,GDP.act);GDP.frag=GDP.act=null;}
 function pick(){
  var bad=function(e){GD.busy='';GD.err='THE FILE PICKER COULD NOT BE OPENED';gdLog({error:'pick: '+e});try{pickEnd(jni());}catch(_){}};
  try{var j=jni();j.f.PushLocalFrame(j.env,48);try{pickEnd(j);var act=activity(j);pickClass(j,act);var fr=j.f.NewObjectA(j.env,GDP.cls,GDP.ctor,j.jv([]));j.chk('new FilePick',fr);GDP.act=j.f.NewGlobalRef(j.env,act);GDP.frag=j.f.NewGlobalRef(j.env,fr);fragment(j,true);}finally{j.f.PopLocalFrame(j.env,ptr(0));}}catch(e){bad(e);return;}
  var n=0,wait=setInterval(function(){try{var j=jni();j.f.PushLocalFrame(j.env,32);try{var up=j.f.CallBooleanMethodA(j.env,GDP.frag,mid(j.env,GDP.frag,{},'isAdded','()Z'),j.jv([]));j.chk('isAdded');if(!up){if(++n>60)throw Error('fragment not added');return;}clearInterval(wait);var ic=j.chk('Intent',j.f.FindClass(j.env,gs('android/content/Intent')));var ctor=j.f.GetMethodID(j.env,ic,gs('<init>'),gs('(Ljava/lang/String;)V'));j.chk('Intent ctor',ctor);var it=j.f.NewObjectA(j.env,ic,ctor,j.jv([j.str('android.intent.action.OPEN_DOCUMENT')]));j.chk('new Intent',it);j.obj(it,'addCategory','(Ljava/lang/String;)Landroid/content/Intent;',[j.str('android.intent.category.OPENABLE')]);j.obj(it,'setType','(Ljava/lang/String;)Landroid/content/Intent;',[j.str('*/*')]);j.f.CallVoidMethodA(j.env,GDP.frag,mid(j.env,GDP.frag,{},'startActivityForResult','(Landroid/content/Intent;I)V'),j.jv([it,310]));j.chk('startActivityForResult');gdLog({msg:'file picker open'});}finally{j.f.PopLocalFrame(j.env,ptr(0));}}catch(e){clearInterval(wait);bad(e);}},50);
 }
 function picked(res,data){
  var j=jni(),fd=-1;j.f.PushLocalFrame(j.env,32);
  try{if(res===-1&&!data.isNull()){var uri=j.chk('uri',j.obj(data,'getData','()Landroid/net/Uri;')),cr=j.obj(GDP.act,'getContentResolver','()Landroid/content/ContentResolver;');var pfd=j.chk('file',j.obj(cr,'openFileDescriptor','(Landroid/net/Uri;Ljava/lang/String;)Landroid/os/ParcelFileDescriptor;',[uri,j.str('r')]));fd=j.f.CallIntMethodA(j.env,pfd,mid(j.env,pfd,{},'detachFd','()I'),j.jv([]));j.chk('detachFd');}pickEnd(j);}finally{j.f.PopLocalFrame(j.env,ptr(0));}
  if(fd<0){GD.busy='';return;}
  GD.busy='install';setTimeout(function(){try{var d=installFd(fd);gdLog({msg:'installed',name:d.name,version:d.ver,lib:d.lib,files:d.files});GD.busy='';use(d.id);}catch(e){GD.busy='';GD.err=String(e.message||e).toUpperCase();gdLog({error:'install: '+e});}},50);
 }
 function gdNum(v){return typeof v==='number'?v:v.toNumber();}
 function readFd(fd){
  var read=cfn('read','ssize_t',['int','pointer','size_t']),CH=4<<20,parts=[],n=0;
  try{for(;;){var p=Memory.alloc(CH),k=0;while(k<CH){var r=gdNum(read(fd,p.add(k),CH-k));if(r<0)throw Error('the file could not be read');if(r===0)break;k+=r;}if(k)parts.push([p,k]);n+=k;if(n>(200<<20))throw Error('the file is too big for a driver');if(k<CH)break;}}finally{cfn('close','int',['int'])(fd);}
  if(n<64)throw Error('the file is empty');var all=Memory.alloc(n),o=0;for(var i=0;i<parts.length;i++){Memory.copy(all.add(o),parts[i][0],parts[i][1]);o+=parts[i][1];}return {p:all,n:n};
 }
 function unzip(p,n){
  var u16=function(o){return p.add(o).readU16();},u32=function(o){return p.add(o).readU32();},BAD='the .zip file is damaged',e=-1,i;
  for(i=n-22;i>=Math.max(0,n-65557);i--)if(u32(i)===0x06054b50){e=i;break;}
  if(e<0)throw Error(BAD);
  var z=Process.findModuleByName('libz.so')||Module.load('libz.so'),zf=function(s,r,a){return new NativeFunction(z.getExportByName(s),r,a);},P='pointer';
  var init=zf('inflateInit2_','int',[P,'int',P,'int']),inflate=zf('inflate','int',[P,'int']),end=zf('inflateEnd','int',[P]),crc=zf('crc32','ulong',['ulong',P,'uint']);
  var out=[],seen={},o=u32(e+16),total=0;
  for(i=u16(e+10);i>0;i--){
   if(o+46>n||u32(o)!==0x02014b50)throw Error(BAD);
   var flags=u16(o+8),method=u16(o+10),sum=u32(o+16),cs_=u32(o+20),size=u32(o+24),nl=u16(o+28),lo=u32(o+42),next=o+46+nl+u16(o+30)+u16(o+32);
   if(next>n)throw Error(BAD);
   var name='';for(var k=0;k<nl;k++)name+=String.fromCharCode(p.add(o+46+k).readU8());o=next;name=name.split(/[\/\\]/).pop();
   if(!/^[A-Za-z0-9_][A-Za-z0-9._+\-]{0,99}$/.test(name)||seen[name]||!size)continue;
   if(flags&1)throw Error('the .zip file has a password');
   seen[name]=1;total+=size;if(total>(400<<20)||out.length>=64)throw Error('the file is too big for a driver');
   if(lo+30>n||u32(lo)!==0x04034b50)throw Error(BAD);
   var at=lo+30+u16(lo+26)+u16(lo+28);if(at+cs_>n)throw Error(BAD);
   var data=p.add(at);
   if(method===8){data=Memory.alloc(size);var s=Memory.alloc(112);s.writeByteArray(new Uint8Array(112).buffer);s.writePointer(p.add(at));s.add(8).writeU32(cs_);s.add(24).writePointer(data);s.add(32).writeU32(size);if(init(s,-15,Memory.allocUtf8String('1.2.11'),112)!==0)throw Error(BAD);var rr=inflate(s,4);end(s);if(rr!==1||s.add(32).readU32()!==0)throw Error(BAD);}
   else if(method!==0||cs_!==size)throw Error('the .zip file uses a packing this mod does not know');
   if(gdNum(crc(0,data,size))!==sum)throw Error(BAD);
   out.push({name:name,data:data,size:size});
  }
  return out;
 }
 function isLib(d,size){return size>64&&d.readU32()===0x464c457f&&d.add(4).readU8()===2&&d.add(18).readU16()===183;}
 function installFd(fd){
  var F=readFd(fd),txt=function(v,n){return String(v===undefined||v===null?'':v).replace(/[^\x20-\x7e]/g,'').trim().slice(0,n);};
  if(F.p.readU32()!==0x04034b50)throw Error('this is not a driver package (.zip)');
  var files=unzip(F.p,F.n),mf=null,i;for(i=0;i<files.length;i++)if(files[i].name==='meta.json')mf=files[i];
  var m={};if(mf)try{m=JSON.parse(mf.data.readUtf8String(mf.size).replace(/^\ufeff/,''))||{};}catch(_){throw Error('the package\'s meta.json is damaged');}
  var libs=[];for(i=0;i<files.length;i++)if(isLib(files[i].data,files[i].size))libs.push(files[i]);
  var lib=null;if(m.libraryName)for(i=0;i<libs.length;i++)if(libs[i].name===m.libraryName)lib=libs[i];
  if(!lib&&!m.libraryName){var cand=[];for(i=0;i<libs.length;i++)if(/vulkan/i.test(libs[i].name))cand.push(libs[i]);if(cand.length===1)lib=cand[0];}
  if(!lib)throw Error('no 64-bit graphics driver in this file');
  var sdk=parseInt(typeof labProp==='function'?labProp('ro.build.version.sdk'):'0',10)||0;
  if(Number(m.minApi)>sdk)throw Error('this driver needs a newer Android version');
  var d={id:'d'+Date.now().toString(36),name:txt(m.name,60)||lib.name,ver:txt(m.driverVersion||m.packageVersion,40),author:txt(m.author,40),lib:lib.name,files:[]};
  var folder=ROOT+d.id;mkdir(ROOT);mkdir(folder);var chmod=cfn('chmod','int',['pointer','int']);
  try{for(i=0;i<files.length;i++){var x=files[i],q=folder+'/'+x.name;d.files.push(x.name);writeFile(q,x.data.readByteArray(x.size));chmod(S(q),0x140);}}catch(e){deleteDriver(d);throw Error('not enough space on the phone ('+e.message+')');}
  var old=[];for(i=0;i<GD.st.list.length;i++)if(GD.st.list[i].name===d.name&&GD.st.list[i].ver===d.ver)old.push(GD.st.list[i]);for(i=0;i<old.length;i++)deleteDriver(old[i]);
  var next=[];for(i=0;i<GD.st.list.length;i++)if(old.indexOf(GD.st.list[i])<0)next.push(GD.st.list[i]);next.push(d);GD.st.list=next;
  if(!save()){deleteDriver(d);GD.st.list.pop();throw Error('the driver could not be saved');}
  return d;
 }
 function deleteDriver(d){var p=ROOT+d.id;for(var i=0;i<(d.files||[]).length;i++)unlink(p+'/'+d.files[i]);try{cfn('rmdir','int',['pointer'])(S(p));}catch(_){}}
 function restartForDriver(){
  try{
   var j=jni(),env=j.env,f=j.f;
   f.PushLocalFrame(env,32);
   try{
    var act=activity(j),pkg=j.obj(act,'getPackageName','()Ljava/lang/String;');
    var pm=j.obj(act,'getPackageManager','()Landroid/content/pm/PackageManager;');
    var launch=j.chk('launch',j.obj(pm,'getLaunchIntentForPackage','(Ljava/lang/String;)Landroid/content/Intent;',[pkg]));
    j.obj(launch,'addFlags','(I)Landroid/content/Intent;',[0x10008000]);
    f.CallVoidMethodA(env,act,mid(env,act,{},'startActivity','(Landroid/content/Intent;)V'),j.jv([launch]));
    j.chk('startActivity');
   }finally{f.PopLocalFrame(env,ptr(0));}
  }catch(e){GD.err='请手动重启游戏：'+String(e);return;}
  setTimeout(function(){cfn('kill','int',['int','int'])(Process.id,9);},400);
 }
 function use(id){
  if(id&&!entry(id))return;GD.st.active=id||'';GD.st.armed=GD.st.half=0;GD.st.bad=null;GD.st.lost='';
  if(!save()){GD.err='THE CHOICE COULD NOT BE SAVED';return;}
  gdLog({msg:'chosen',id:GD.st.active,name:id?(entry(id)||{}).name:'phone'});
  if(GD.st.active!==(GD.cur?GD.cur.id:'')){GD.msg='USED FROM THE NEXT START OF THE GAME';disarm();restartForDriver();}
 }
 function cmd(v,id){
  if(!GD.show||GD.busy==='install')return;GD.err='';GD.msg='';
  if(v==='pick'){GD.busy='pick';setTimeout(pick,0);}
  else if(v==='use')setTimeout(function(){use(id||'');},0);
  else if(v==='remove')setTimeout(function(){var d=entry(id);if(!d)return;deleteDriver(d);GD.st.list=GD.st.list.filter(function(x){return x!==d;});if(GD.st.bad&&GD.st.bad.id===id)GD.st.bad=null;if(GD.st.active===id)use('');else save();},0);
 }
 function state(){
  if(!GD.show)return {show:false};
  return {show:true,active:GD.st.active,used:GD.cur?GD.cur.id:'',gpu:GD.gpu,list:GD.st.list.map(function(d){return {id:d.id,name:d.name,info:[d.ver,d.author].filter(Boolean).join('  |  ')};}),bad:GD.st.bad,lost:GD.st.lost,busy:GD.busy,msg:GD.msg,err:GD.err};
 }

 GD.cmd=cmd;GD.state=state;GD.disarm=disarm;GD.load=load;GD.kill=disarm;
 try{
  var sdk=parseInt(typeof labProp==='function'?labProp('ro.build.version.sdk'):'0',10)||0;
  GD.show=exists('/dev/kgsl-3d0')&&sdk>=29;
  if(GD.show){
   var j=readJSON(FILE)||{};
   GD.st={active:typeof j.active==='string'?j.active:'',armed:j.armed===2&&!j.half?0:j.armed?1:0,half:j.armed===2?1:0,bad:j.bad||null,lost:j.lost||'',list:Array.isArray(j.list)?j.list.filter(function(d){return d&&d.id&&d.lib;}):[]};
   var id=GD.st.active,d=entry(id);
   if(!id){/* stock: no hooks, no files, no driver work */}
   else if(GD.st.armed)fail(id,'start');
   else if(!d)fail(id,'missing');
   else try{
    var base=Process.getModuleByName('libgame.so').base,u=function(n){return base.add(n).readU32();};
    if(u(0x2e0d404)!==0x52800041||u(0x2e0d40c)!==0xb400de60||u(0x48967fc)!==0xf9400268)throw Error('other game version');
    var wrap=base.add(0x56748c0).readPointer();
    if(!base.add(0xdd60fc8).readPointer().isNull()||!wrap.readPointer().isNull())throw Error('the game has opened Vulkan already');
    arm();
    cfn('setenv','int',['pointer','pointer','int'])(S('IR3_SHADER_DEBUG'),S('nopreamble'),0);
    var t0=Date.now(),L=load(ROOT+d.id,d.lib);
    /* Publish the handle before attaching: an early renderer dlopen must never see null x0. */
    GD.handle=L.h;GD.mod=L.mod;GD.cur=d;GD.gpu=L.gpu;
    Interceptor.attach(base.add(0x2e0d40c),{onEnter:function(){try{if(!GD.handle||GD.handle.isNull())return;arm();this.context.x0=GD.handle;GD.opened=Date.now();gdLog({msg:'the game opened Vulkan on the custom driver'});}catch(e){gdLog({error:String(e)});}}});
    wrap.writePointer(L.h);
    /* Keep armed=1 until the start page is actually alive. This also covers the lazy wrapper path
       which uses the handle directly and never reaches the dlopen hook above. */
    gdLog({msg:'custom driver loaded',name:d.name,version:d.ver||'',lib:d.lib,gpu:L.gpu,vulkan:L.ver,ms:Date.now()-t0});
    var menuAt=0,timer=setInterval(function(){
     if(GD.crashed){clearInterval(timer);return;}
     var pageUp=false;try{pageUp=!!(globalThis.__wzmGD&&globalThis.__wzmGD.cur);}catch(_){}
     var loadingUp=false;try{loadingUp=!!(globalThis.labRes&&typeof globalThis.labRes.view==='function'&&globalThis.labRes.view().pageOpen);}catch(_){}
     if(GD.st.armed===1&&loadingUp){GD.st.armed=2;save();gdLog({msg:'start page alive on the custom driver',gpu:GD.gpu,via:GD.opened?'dlopen':'wrapper'});}
     if(GD.st.armed===2&&globalThis.labBooted){if(!menuAt)menuAt=Date.now();if(Date.now()-menuAt>10000){clearInterval(timer);disarm();gdLog({msg:'main menu stable on the custom driver'});}}
     if(menuAt&&Date.now()-menuAt>300000){clearInterval(timer);}
    },500);
   }catch(e){GD.mod=GD.handle=GD.cur=null;fail(id,(e&&e.message)||e);}
  }
 }catch(e){GD.show=false;gdLog({error:String(e),stack:String(e&&e.stack||'').slice(0,400)});}
 })();
}
