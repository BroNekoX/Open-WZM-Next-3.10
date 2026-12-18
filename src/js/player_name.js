/* labname：玩家名写进引擎（移植 otherwzm 202612150935 的 [name] 段）。
 * 0x143e508 是玩家名 dvar 的字符串 intern：x0=hash，x1=默认名；两个 hash 只改 x1。
 * 注册时改默认名，不碰已注册的 dvar 节点（否则绕过引擎注册流程，真机反馈控制设置被还原）。
 * 0x531819 的 "%s(%s/%s)" 在自定义名字生效时把 +2 置 0，只显示名字。
 * 两个地址 static（ref/libs/libgame.so 字节核对），偏移登记在 abi/3.10-cn.json。
 * 不读盘、不轮询；异常只记录一次。 */
if(!globalThis.labPlayerNameHooked){
 globalThis.labPlayerNameHooked=1;
 (function(){
  const L='wzm-player-name';
  try{
   const B=Process.getModuleByName('libgame.so').base;
   const H1=ptr('0x1608f16826157abe'),H2=ptr('0xd4e4468b64a83acb');
   const MAX=16;
   let registered=false,formatted=false;
   const keep=[];
   function clean(v){
    const s=String(v==null?'':v);let o='';
    for(let i=0;i<s.length&&o.length<MAX;i++){
     const c=s.charCodeAt(i),ch=s.charAt(i);
     if(c>=0x20&&c!==0x7f&&ch!=='^'&&ch!=='"'&&ch!=='\\')o+=ch;
    }
    return o.replace(/^ +| +$/g,'');
   }
   function current(){
    const n=clean(globalThis.labPlayerName);
    return n==='NextUser'?'':n;
   }
   function nameOnly(){
    if(formatted)return;
    formatted=true;
    try{
     const f=B.add(0x531819);
     if(f.readCString()==='%s(%s/%s)'){
      const r=Process.findRangeByAddress(f),ps=Process.pageSize;
      const pg=f.sub(f.and(ptr(ps-1)));
      Memory.protect(pg,ps*2,'rw-');
      f.add(2).writeU8(0);
      Memory.protect(pg,ps*2,r?r.protection:'r--');
     }
    }catch(e){log(L,{fmt:String((e&&e.message)||e).slice(0,160)});}
   }
   Interceptor.attach(B.add(0x143e508),{onEnter(a){
    if(!a[0].equals(H1)&&!a[0].equals(H2))return;
    const n=current();
    if(!registered){registered=true;log(L,{msg:'name dvars registered',name:n||null});}
    if(!n)return;
    const s=Memory.allocUtf8String(n);
    keep.push(s);
    a[1]=s;
    nameOnly();
   }});
  }catch(e){
   try{log(L,{error:String((e&&e.message)||e).slice(0,160)});}catch(_){}
  }
 })();
}
