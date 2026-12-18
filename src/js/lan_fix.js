/* lan_fix.js — 局域网加入/主持的原生补丁（六组）。证据见 reverse/findings/lan-660-20261217.md、tests/python/test_lan_fix.py。
 * 硬约束：装前逐字节核对原字节；不匹配只 log wzm-lan 并跳过；顶层只装 hook，不读 /sdcard、不跑 Lua；
 * 两组 LUI 补丁失败只记日志，不再整层 LUI reset。 */
    if(!globalThis.labLanFixArmed){
     globalThis.labLanFixArmed=1;
     try{
      var labLanMod=Process.findModuleByName('libgame.so');
      var labLanOut={};
      if(!labLanMod){log('lan-fix-skip',{why:'no-libgame'});}
      else{
       var labLanB=labLanMod.base;
       globalThis.labLanFix=labLanOut;
       /* 1) 完整版检查：主机端拒绝加入者（reason 36 / 弹「需要完成游戏才能获得此内容」） */
       try{
        var labLanFull=labLanB.add(0x145d304);
        if(labLanFull.readU32()===0xa9be7bfd){
         Interceptor.replace(labLanFull,new NativeCallback(function(party){return 0;},'int',['pointer']));
         labLanOut.fullGame=true;
        }else{log('lan-fix-skip',{part:'fullgame',w:'0x'+labLanFull.readU32().toString(16)});}
       }catch(e){log('lan-fix-error',{part:'fullgame',e:String(e).slice(0,120)});}
       /* 2) 移除成员：跳过越界槽位，并修复 xuid 桶链里的空指针 */
       function labLanRepairParty(party){
        var out={nodes:0,fixed:0,free:0,freeFixed:0,bad:0};
        var base=party.add(0x1f5d8);
        for(var i=0;i<0x185;i++){
         var head=base.add(8*i),p=head;
         try{
          for(var k=0;k<64;k++){
           var n=p.readPointer();
           if(n.equals(head))break;
           if(n.isNull()){p.writePointer(head);out.fixed++;break;}
           out.nodes++;p=n;
          }
         }catch(_){out.bad++;}
        }
        var fh=party.add(0x1f5d0);
        var f=fh;
        try{
         for(var k2=0;k2<4096;k2++){
          var fn=f.readPointer();
          if(fn.equals(fh))break;
          if(fn.isNull()){f.writePointer(fh);out.freeFixed++;break;}
          out.free++;f=fn;
         }
        }catch(_){out.bad++;}
        return out;
       }
       try{
        var labLanRemove=labLanB.add(0x119bec8);
        if(labLanRemove.readU32()===0xa9bd7bfd){
         var labLanRemoveOrig=new NativeFunction(labLanRemove,'void',['pointer','int']);
         Interceptor.replace(labLanRemove,new NativeCallback(function(party,slot){
          try{
           if(!party.isNull()&&(slot<0||slot>=200)){
            if(labLanOut.removeSkipped===undefined)labLanOut.removeSkipped=0;
            labLanOut.removeSkipped++;
            return;
           }
           if(!party.isNull()){
            var r=labLanRepairParty(party);
            if(r.fixed||r.freeFixed||r.bad){
             if(labLanOut.partyRepairs===undefined)labLanOut.partyRepairs=0;
             labLanOut.partyRepairs++;
             if(labLanOut.partyRepairs<=5)log('lan-fix',{part:'repair-party',slot:slot,nodes:r.nodes,fixed:r.fixed,freeFixed:r.freeFixed,bad:r.bad});
            }
           }
          }catch(e){log('lan-fix-error',{part:'repair',e:String(e).slice(0,120)});}
          labLanRemoveOrig(party,slot);
         },'void',['pointer','int']));
         labLanOut.partyRemove=true;
        }else{log('lan-fix-skip',{part:'remove',w:'0x'+labLanRemove.readU32().toString(16)});}
       }catch(e){log('lan-fix-error',{part:'remove',e:String(e).slice(0,120)});}
       /* 3) 插入成员：空闲链表头为空（读 0）时补成空环 */
       try{
        var labLanAdd=labLanB.add(0x1246ecc);
        if(labLanAdd.readU32()===0xd10283ff){
         Interceptor.attach(labLanAdd,{onEnter:function(a){
          try{
           var party=a[0];
           if(party.isNull())return;
           var fh=party.add(0x1f5d0);
           if(fh.readPointer().isNull()){fh.writePointer(fh);labLanOut.freeHeadFixed=(labLanOut.freeHeadFixed||0)+1;}
          }catch(e){log('lan-fix-error',{part:'add',e:String(e).slice(0,120)});}
         }});
         labLanOut.memberAdd=true;
        }else{log('lan-fix-skip',{part:'add',w:'0x'+labLanAdd.readU32().toString(16)});}
       }catch(e){log('lan-fix-error',{part:'add',e:String(e).slice(0,120)});}
       /* 4) LAN join wait（foreign js:2843-2868）：离线无 online state 25，原函数会一直等。
          static: decompiled 0x200177c do{pump(lc); 0x17e3698(lc)}while(st!=2)。runtime
          2026-12-18 失败后 0x17e3698(0..2)=1、lc3=2；旧逻辑只看 0x565bf40 的一张表，
          表不一致时会进原无限等待。现在无论 state 值都跳过该等待，直接进 follow-up。 */
       try{
        var labLanJoin=labLanB.add(0x200177c);
        if(labLanJoin.readU32()===0xa9bd7bfd){
         var labLanJoinOrig=new NativeFunction(labLanJoin,'void',['int']);
         var labLanJoinFollow=new NativeFunction(labLanB.add(0x20017f8),'void',['int']);
         var labLanJoinPump=new NativeFunction(labLanB.add(0x17f7a88),'void',['int']);
         var labLanJoinTick=new NativeFunction(labLanB.add(0x11bfdc0),'void',['pointer']);
         var labLanJoinState=new NativeFunction(labLanB.add(0x17e3698),'uint',['int']);
         var labLanJoinLibc=Process.findModuleByName('libc.so');
         var labLanJoinSleep=new NativeFunction(labLanJoinLibc.getExportByName('usleep'),'int',['uint32']);
         Interceptor.replace(labLanJoin,new NativeCallback(function(lc){
          try{
           var stRet=labLanJoinState(lc);
           log('wzm-lan',{msg:'join wait: client '+lc+' state '+stRet+'; wait skipped'});
           labLanJoinFollow(lc);
           var stFlag=labLanB.add(0xba6f57c+lc),stN=0;
           for(;stN<500&&stFlag.readU8();stN++){labLanJoinSleep(10000);labLanJoinPump(lc);labLanJoinTick(labLanB.add(0x5f7e4f0));}
           log('wzm-lan',{msg:'join wait: follow-up done, second wait '+(stFlag.readU8()?'GAVE UP':'ended')+' after '+stN+' loops'});
           return;
           }catch(e){log('wzm-lan',{msg:'join wait error: '+String(e).slice(0,120)});}
          labLanJoinOrig(lc);
         },'void',['int']));
         labLanOut.joinWait=true;
        }else{log('wzm-lan',{msg:'join wait skip: 0x200177c first word 0x'+labLanJoin.readU32().toString(16)});}
       }catch(e){log('wzm-lan',{msg:'join wait install error: '+String(e).slice(0,120)});}
       /* 5) party-state reader desync（foreign js:2870-2887）：原字节不匹配就只 log 跳过。 */
       try{
        var labLanPS=[[0x1248954,[0xba,0x0f,0x0c,0x94],[0x1f,0x20,0x03,0xd5]],
                      [0x1248a84,[0x6e,0x0f,0x0c,0x94],[0x1f,0x20,0x03,0xd5]],
                      [0x1248a8c,[0x6c,0x0f,0x0c,0x94],[0xe0,0x03,0x1f,0x2a]]];
        var labLanPSRes=[],labLanPSDone=0;
        for(var labLanPi=0;labLanPi<labLanPS.length;labLanPi++){
         var psOff=labLanPS[labLanPi][0],psWant=labLanPS[labLanPi][1],psPut=labLanPS[labLanPi][2];
         var psAt=labLanB.add(psOff),psHave=Array.from(new Uint8Array(psAt.readByteArray(4)));
         var psIsWant=true,psIsPut=true;
         for(var psi=0;psi<4;psi++){if(psHave[psi]!==psWant[psi])psIsWant=false;if(psHave[psi]!==psPut[psi])psIsPut=false;}
         if(psIsWant){Memory.patchCode(psAt,4,function(code){code.writeByteArray(psPut);});labLanPSRes.push(psOff.toString(16)+' ok');labLanPSDone++;}
         else if(psIsPut){labLanPSRes.push(psOff.toString(16)+' already');labLanPSDone++;}
         else{var psHex=[];for(var psj=0;psj<4;psj++)psHex.push(('0'+psHave[psj].toString(16)).slice(-2));labLanPSRes.push(psOff.toString(16)+' MISMATCH '+psHex.join(' '));}
        }
        log('wzm-lan',{msg:'partystate reader patches: '+labLanPSRes.join(', ')});
        labLanOut.partystate=labLanPSDone;
       }catch(e){log('wzm-lan',{msg:'partystate reader patches error: '+String(e).slice(0,120)});}
       /* 6) LUI model subscription/update errors（foreign js:2889-2922）：两处原字节匹配才改。 */
       try{
        var labLanSubAt=labLanB.add(0x1e82754);
        var labLanSubHave=Array.from(new Uint8Array(labLanSubAt.readByteArray(4)));
        var labLanSubWant=[0xa0,0x01,0x00,0x36],labLanSubPut=[0x01,0x00,0x00,0x14];
        var labLanSubEq=true,labLanSubOk=true,labLanSubHex=[];
        for(var sbi=0;sbi<4;sbi++){if(labLanSubHave[sbi]!==labLanSubWant[sbi])labLanSubEq=false;if(labLanSubHave[sbi]!==labLanSubPut[sbi])labLanSubOk=false;labLanSubHex.push(('0'+labLanSubHave[sbi].toString(16)).slice(-2));}
        var labLanSubSt;
        if(labLanSubEq){Memory.patchCode(labLanSubAt,4,function(code){code.writeByteArray(labLanSubPut);});labLanSubSt='ok';}
        else if(labLanSubOk)labLanSubSt='already';
        else labLanSubSt='MISMATCH '+labLanSubHex.join(' ');
        log('wzm-lan',{msg:'subscription errors non-fatal: 1e82754 '+labLanSubSt});
        var labLanUpdAt=labLanB.add(0x1e93848);
        var labLanUpdHave=Array.from(new Uint8Array(labLanUpdAt.readByteArray(12)));
        var labLanUpdWant=[0x7a,0x39,0xf8,0x97,0xe0,0x03,0x19,0x2a,0x9f,0x6a,0xf8,0x97];
        var labLanUpdEq=true,labLanUpdHex=[];
        for(var ubi=0;ubi<12;ubi++){if(labLanUpdHave[ubi]!==labLanUpdWant[ubi])labLanUpdEq=false;labLanUpdHex.push(('0'+labLanUpdHave[ubi].toString(16)).slice(-2));}
        var labLanUpdSt;
        if(labLanUpdEq){
         Memory.patchCode(labLanUpdAt,12,function(code){
          var w=new Arm64Writer(code,{pc:labLanUpdAt});
          w.putMovRegReg('x0','x19');
          w.putInstruction(0x12800021);
          w.putBlImm(labLanB.add(0x47d9c7c));
          w.flush();
         });
         labLanUpdSt='ok';
        }else labLanUpdSt='MISMATCH '+labLanUpdHex.join(' ');
        log('wzm-lan',{msg:'subscription model update non-fatal: 1e93848 '+labLanUpdSt});
        labLanOut.subscription=(labLanSubSt==='ok'||labLanSubSt==='already')&&labLanUpdSt==='ok';
       }catch(e){log('wzm-lan',{msg:'subscription patches error: '+String(e).slice(0,120)});}
       log('lan-fix',{fullGame:!!labLanOut.fullGame,partyRemove:!!labLanOut.partyRemove,memberAdd:!!labLanOut.memberAdd});
      }
     }catch(e){try{log('lan-fix-error',{e:String(e).slice(0,160)});}catch(_){}}
    }

/* 7) 阵营保持（otherwzm 202612170057 js:4837-4914）：Android 上 party_requestTeam 不进 console，
 * 引擎每次刷新 party 都会把 slot 0 的 team 拉回 0 再按人少的一边分配；用户在 6.6.2 三次落在
 * 战术核心、人数也反了。改由 0x1246bf0 直接写 team，0x209f6f0 每帧把 lobby party 拉回所选；
 * 另一个会周期写回的 party 0x5d38d68（同 member 0）也在每拍检查。want 由 boot_pump 用
 * sidekeep:<1|2|0> 只在对局外、主持且非 FFA 时发来；不读盘、不建线程、不调用 Lua。 */
if(!globalThis.labLanSideKeepArmed){
 globalThis.labLanSideKeepArmed=1;
 if(globalThis.labLanHostWanted===undefined)globalThis.labLanHostWanted=false;
 try{
  var labSkBase=Process.getModuleByName('libgame.so').base;
  var labSk={want:0,sets:0,frameSets:0,err:'',hooked:false,lastKey:''};
  globalThis.labLanSideKeep=labSk;
  var labSkCell=Memory.alloc(16); labSkCell.writeS32(0); labSk.cell=labSkCell;
  var labSkParties=[labSkBase.add(0x5da2db8),labSkBase.add(0x5d38d68)];
  var labSkSet=new NativeFunction(labSkBase.add(0x1246bf0),'int',['pointer','int','int']);
  /* CModule 的 symbols 值是“符号地址”，不是该地址里存的内容：extern void* 会读指针槽。
   * 不能把 party/setter 地址直接当 symbol，否则会读 party 对象首字/把机器码当指针去调。 */
  var labSkPartySlot=Memory.alloc(8); labSkPartySlot.writePointer(labSkParties[0]);
  var labSkSetSlot=Memory.alloc(8); labSkSetSlot.writePointer(labSkBase.add(0x1246bf0));
  labSk.slotParty=labSkPartySlot; labSk.slotSet=labSkSetSlot;
  try{
   labSk.cm=new CModule(`/*__C_INCLUDE__:lan_side_keep.c__*/`,{sk_cell:labSkCell,sk_party:labSkPartySlot,sk_set:labSkSetSlot});
   labSk.hook=Interceptor.attach(labSkBase.add(0x209f6f0),labSk.cm.on_enter);
   labSk.hooked=true;
   log('wzm-side-keep',{msg:'frame hook on'});
  }catch(e){labSk.err=String(e&&e.message||e).slice(0,180);log('wzm-side-keep',{error:'frame hook: '+labSk.err});}
  function labSkTick(){
   var w=labSkCell.readS32();
   if(w!==1&&w!==2)return;
   try{
    var me=labSkParties[0].add(0x2100).readU64();
    for(var i=0;i<labSkParties.length;i++){
     var p=labSkParties[i];
     try{
      if(p.add(0x51ec9).readU8()===0)continue;
      if(!p.add(0x2100).readU64().equals(me))continue;
      var t=p.add(0x22e0).readS32();
      if((t===0||t===1||t===2)&&t!==w){
       var rr=labSkSet(p,0,w); labSk.sets++;
       var kk=p.sub(labSkBase).toString(16)+':'+t+'>'+w;
       if(kk!==labSk.lastKey){labSk.lastKey=kk;log('wzm-side-keep',{msg:'party '+kk,u:i,ret:rr});}
      }
     }catch(_){}
    }
   }catch(e){if(!labSk.err)labSk.err=String(e&&e.message||e).slice(0,160);}
  }
  labSk.tick=labSkTick;
  (function labSkWrap(){
   var tries=0;
   function go(){
    if(!globalThis.labLan||typeof globalThis.labLan.tick!=='function'){if(++tries<100)setTimeout(go,200);return;}
    if(globalThis.labLan.__sidekeepWrapped)return;
    var labSkOrig=globalThis.labLan.tick;
    var labSkVmAt=0;
    var labSkWrapped=function(L){
     /* 每局回大厅会换 UI Lua state（labVmAt 变化）。不 reset 的话 baseline lastSig 相同就不推
      * ProjectWZMLanState（新 VM 看不到 hosting）；lastCmd 也留着，会把新 VM 从 seq=1 重发的
      * 同一条命令吞掉。resetVm 只清这些缓存，不重装 native hook、不清真 host 位。 */
     var labSkVa=Number(globalThis.labVmAt||0);
     if(labSkVa!==labSkVmAt){
      labSkVmAt=labSkVa;
      /* C 帧钩子的 sk_cell 不随 Lua VM 消失。不清的话，guest 新 VM 还没再发 sidekeep 前，
       * 旧 want 会把房主 slot0 的 team 改掉（C hook 只看 active，认不出我是 guest）。 */
      try{if(labSkCell.readS32()!==0){labSkCell.writeS32(0);log('wzm-side-keep',{msg:'want cleared on vm change'});}}catch(e){}
      try{if(globalThis.labLan.resetVm)globalThis.labLan.resetVm();log('wzm-lan',{msg:'vm state reset'});}catch(e){}
     }
     try{labSkOrig(L);}catch(e){if(!labSk.err)labSk.err=String(e&&e.message||e).slice(0,160);}
     var labSkRes=String(globalThis.labLastResult||'');
     if(labSkRes.indexOf('sidekeep:')===0){
      var labSkWant=Number(labSkRes.slice(9));
      if(labSkWant===0||labSkWant===1||labSkWant===2){
       if(labSkWant!==labSkCell.readS32()){labSkCell.writeS32(labSkWant);log('wzm-side-keep',{want:labSkWant,hosted:!!globalThis.labBooted});}
       labSkWant && labSkTick();
      }
     }else if(labSkRes.indexOf('lanhost:')===0){
      var labSkHostOn=labSkRes.slice(8)==='1';
      if(globalThis.labLanHostWanted!==labSkHostOn){globalThis.labLanHostWanted=labSkHostOn;log('wzm-lan',{msg:'host wanted',on:labSkHostOn});}
      labSkTick();
     }else if(labSkRes.indexOf('lanadmin:')===0 && globalThis.labLanAdminRecv){
      try{globalThis.labLanAdminRecv(labSkRes);}catch(_){}
      labSkTick();
     }else labSkTick();
    };
    labSkWrapped.__sidekeepWrapped=true;
    globalThis.labLan.tick=labSkWrapped;
   }
   setTimeout(go,0);
  })();
 }catch(e){try{log('wzm-side-keep',{error:'init: '+String(e&&e.message||e).slice(0,180)});}catch(_){}}
}


/* 8) 局域网房主管理（kick）。只收 lanadmin:<seq>|op|arg 的整条消息（boot_pump 的待办出口发出）。
 * 校验全部来自 party 原生状态：active/host 位、slot 的 xuid、0x119561c(xuid) 还要等于同 slot。
 * 不能信任 Lua 列表的旧 slot（列表可能刚变）：对不上就拒绝；真正踢人用 0x1457d00（引擎自家的
 * kick-by-id 最终也调它）。不 attach 新 hook，不重入；错误只记日志。 */
if(!globalThis.labLanAdminArmed){
 globalThis.labLanAdminArmed=1;
 try{
  var labLanAB=Process.getModuleByName('libgame.so').base;
  var labLanAdmin={kicks:0,refused:0,err:'',last:''};
  globalThis.labLanAdmin=labLanAdmin;
  var labLanAP=labLanAB.add(0x5da2db8);
  var labLanSlotOf=new NativeFunction(labLanAB.add(0x119561c),'int',['pointer','uint64']);
  var labLanKickFn=new NativeFunction(labLanAB.add(0x1457d00),'void',['pointer','int','pointer']);
  var labLanErrMake=new NativeFunction(labLanAB.add(0x2893380),'void',['pointer','pointer','int']);
  var labLanGuestLeaveRef=new NativeFunction(labLanAB.add(0x118ee8c),'uint64',['pointer','int']);
  var labLanGuestLeaveErr=new NativeFunction(labLanAB.add(0x2893508),'void',['pointer','pointer','int']);
  var labLanGuestLeave=new NativeFunction(labLanAB.add(0x1246174),'void',['pointer','pointer','int','pointer']);
  globalThis.labLanAdminRecv=function(s){
   var p=s.indexOf(':'); if(p<0||s.slice(0,p)!=='lanadmin')return false;
   var body=s.slice(p+1), a=body.indexOf('|'), b=body.indexOf('|',a+1);
   if(a<0||b<0)return false;
   var op=body.slice(a+1,b), arg=body.slice(b+1);
   if(op==='lanhost'){globalThis.labLanHostWanted=(arg==='1');if(!globalThis.labLanHostWanted)log('wzm-lan',{msg:'host wanted off (join request)'});return true;}
   if(op==='lobby_leave'){
    try{
     var actL=labLanAP.add(0x51ec9).readU8(), hostL=labLanAP.add(0x51ec8).readU8();
     if(!actL||hostL){labLanAdmin.refused++;log('wzm-lobby',{msg:'lobby_leave: not a guest in a lobby',active:actL,host:hostL});return false;}
     var refL=Memory.alloc(16), zL=Memory.alloc(8); zL.writeU64(0);
     var errL=Memory.alloc(0x40);
     refL.writeU64(labLanGuestLeaveRef(labLanAP,0));
     labLanGuestLeaveErr(errL,zL,0x17);
     labLanGuestLeave(labLanAP,refL,0,errL);
     labLanAdmin.leaves=(labLanAdmin.leaves||0)+1;
     log('wzm-lobby',{msg:"left the host's lobby",active:labLanAP.add(0x51ec9).readU8()});
     return true;
    }catch(e){labLanAdmin.err=String(e&&e.message||e).slice(0,160);log('wzm-lobby',{error:'lobby_leave: '+labLanAdmin.err});return false;}
   }
   if(op!=='lobby_kick')return false;
   var colon=arg.lastIndexOf(':'); if(colon<0)return false;
   var slot=parseInt(arg.slice(0,colon),10), want=parseFloat(arg.slice(colon+1))||0;
   if(slot<1||slot>=18){labLanAdmin.refused++;return false;}
   try{
    var act=labLanAP.add(0x51ec9).readU8(), host=labLanAP.add(0x51ec8).readU8();
    var x=labLanAP.add(slot*0x240+0x22f8).readU64();
    var zero=x.equals(uint64(0));
    var slot2=zero?-1:labLanSlotOf(labLanAP,x);
    var xd=Number(x.toString()), same=want<=0||Math.abs(xd-want)<=want*1e-12+1;
    if(!act||!host||zero||slot2!==slot||!same){
     labLanAdmin.refused++;
     if(labLanAdmin.refused<=5)log('wzm-lobby',{msg:'kick refused',slot:slot,active:act,host:host,zero:zero,slot2:slot2,same:same});
     return false;
    }
    var err=Memory.alloc(0x40), h=Memory.alloc(8); h.writeU64(uint64('0x7fb884c72fcb9707'));
    labLanErrMake(err,h,0x13);
    labLanKickFn(labLanAP,slot,err);
    labLanAdmin.kicks++;
    log('wzm-lobby',{msg:'kicked slot '+slot,id:x.toString(16)});
    return true;
   }catch(e){labLanAdmin.err=String(e&&e.message||e).slice(0,160);log('wzm-lobby',{error:'kick: '+labLanAdmin.err});return false;}
  };
 }catch(e){try{log('wzm-lobby',{error:'admin init: '+String(e&&e.message||e).slice(0,160)});}catch(_){}}
}


/* 9) LAN 联机常驻检测（2026-12-17，用户要实测）。只读状态，不调用引擎 setter、不发命令。
 * 以 500ms 对比：hostWanted/status/server count/sidekeep cell.want/sets/vm/in-match；
 * 只有变化时才 log('lan-probe', ...)。它把“进人/VM 重建/队伍复位”的瞬间写进同一个 WZM-logs.txt。 */
if(!globalThis.labLanProbeArmed){
 globalThis.labLanProbeArmed=1;
 (function(){
  var P=globalThis.labLanProbe={t0:Date.now(),rows:0};
  var prev='';
  P.pick=function(){
   var i=globalThis.labLan&&globalThis.labLan.info?globalThis.labLan.info():null;
   var sk=globalThis.labLanSideKeep||{}; var a=globalThis.labLanAdmin||{};
   return {t:Date.now(),vm:Number(globalThis.labVmAt||0),inm:globalThis.labInMatch===1,
     hw:globalThis.labLanHostWanted===true,st:i?i.status:null,sv:i&&i.servers?i.servers.length:0,
     skw:sk.cell?sk.cell.readS32():null,sets:sk.sets||0,fs:sk.frameSets||0,
     kicks:a.kicks||0,ref:a.refused||0,err:a.err||''};
  };
  P.tick=function(){
   try{
    var o=P.pick();
    var k=[o.vm,o.inm,o.hw,o.st,o.sv,o.skw,o.sets,o.fs,o.kicks,o.ref,o.err].join('|');
    if(k!==prev){prev=k;P.rows++;log('lan-probe',o);}
   }catch(e){if(!P.err){P.err=String(e).slice(0,160);try{log('lan-probe',{error:P.err});}catch(_){}}}
  };
  P.timer=setInterval(P.tick,500);
  P.tick();
 })();
}


/* 10) 加入别人的房间前，先离开自己当前所在的 party。
 * 证据：otherwzm 202612170057 js:1133-1146 的 join 分支——inParty(party,me)&1 时，若同一个厅就跳过；
 * 否则 lan.mk(tmp,v,0x1e); lan.leave(party,tmp); 再 lanJoin。我们“停止主机”后 1 s 的 labTick
 * 会 xstartprivateparty 把本机私人大厅拉回，所以停止主机后再点“加入”仍 inParty，直接 lanJoin
 * 被拒就是界面上的“无法连接到主机”。这里挂 lanJoin 入口，入参的 session 正是 baseline 填好的 rec。
 * proto/首字见 abi/3.10-cn.json 的 lan_* 条目；除 inParty/sameParty 返回位外不解释别的位。 */
if(!globalThis.labLanJoinLeaveArmed){
 globalThis.labLanJoinLeaveArmed=1;
 try{
  var labLjB=Process.getModuleByName('libgame.so').base;
  var labLjInParty=new NativeFunction(labLjB.add(0x1244370),'int',['pointer','pointer']);
  var labLjSameParty=new NativeFunction(labLjB.add(0x12443c0),'int',['pointer','pointer']);
  var labLjMe=new NativeFunction(labLjB.add(0x1196d68),'pointer',[]);
  var labLjMk=new NativeFunction(labLjB.add(0x2893508),'void',['pointer','pointer','int']);
  var labLjLeave=new NativeFunction(labLjB.add(0x12445cc),'void',['pointer','pointer']);
  var labLjPartySlot=labLjB.add(0x5658320),labLjReason=labLjB.add(0x567b5c8);
  var labLjStat=globalThis.labLanJoinLeave={left:0,same:0,err:''};
  Interceptor.attach(labLjB.add(0x14c76f8),{onEnter:function(a){
   try{
    var party=labLjPartySlot.readPointer();
    if(party.isNull())return;
    var me=labLjMe();
    if((labLjInParty(party,me)&1)===0)return;
    if((labLjSameParty(party,a[1])&1)!==0){labLjStat.same++;return;}
    var tmp=Memory.alloc(32);tmp.writeByteArray(new Uint8Array(32));
    var v=Memory.alloc(8);v.writeU64(labLjReason.readU64());
    labLjMk(tmp,v,0x1e);
    labLjLeave(party,tmp);
    var still=0;try{still=labLjInParty(party,me)&1;}catch(_){}
    labLjStat.left++;
    if(globalThis.labLanHostWanted===true){globalThis.labLanHostWanted=false;log('wzm-lan',{msg:'join cleanup: hostWanted cleared'});}
    log('wzm-lan',{msg:'join cleanup: left the old party first',n:labLjStat.left,still:still});
   }catch(e){labLjStat.err=String(e&&e.message||e).slice(0,160);log('wzm-lan',{msg:'join cleanup failed: '+labLjStat.err});}
  }});
 }catch(e){try{log('wzm-lan',{msg:'join cleanup install failed: '+String(e&&e.message||e).slice(0,160)});}catch(_){}}
}


/* 11) gueststats：加入别人主机的大厅后，游戏切到 ONLINE 档案（0 = 在线用户；离线没载入过它是空）。
 * 老外 otherwzm 202612170057 gfx:2641-2659 + JS js:1172-1181：per-controller stats-source override
 * 数组 0xbacf760 + c*16：+0x180 byte flag、+0x184 int value；置 1 保持 OFF-LINE 档案（含操作员/皮肤/配装）。
 * 用户现场“一人一直卡在选择配装”就是 guest 没载入在线档案。只在局外切换；不是 guest 再等 30s 才恢复
 * （老外 A15 日志：BR 重建 lobby 会短暂读到 solo）。 */
if(!globalThis.labLanGuestStatsArmed){
 globalThis.labLanGuestStatsArmed=1;
 try{
  var labGsB=Process.getModuleByName('libgame.so').base;
  var labGsArr=labGsB.add(0xbacf760);
  var labGs={on:false,offAt:0,applied:0,err:''};
  globalThis.labLanGuestStats=labGs;
  labGs.tick=function(){
   try{
    if(globalThis.labInMatch===1)return;
    var gp=labGsB.add(0x5da2db8);
    var act=gp.add(0x51ec9).readU8();
    var on=(act===1)||globalThis.labLanHostWanted===true;
    if(on)labGs.offAt=0;
    else if(labGs.on){if(!labGs.offAt)labGs.offAt=Date.now();if(Date.now()-labGs.offAt<30000)on=true;}
    if(on===labGs.on)return;
    if(on){labGsArr.add(0x184).writeS32(1);labGsArr.add(0x180).writeU8(1);}
    else labGsArr.add(0x180).writeU8(0);
    labGs.on=on;labGs.applied++;
    log('wzm-lobby',{msg:'stats source: '+(on?'offline profile kept (guest/host)':'normal')});
   }catch(e){if(!labGs.err){labGs.err=String(e&&e.message||e).slice(0,160);try{log('wzm-lobby',{error:'gueststats: '+labGs.err});}catch(_){}}}
  };
  labGs.timer=setInterval(labGs.tick,500);
  labGs.tick();
 }catch(e){try{log('wzm-lobby',{error:'gueststats init: '+String(e&&e.message||e).slice(0,160)});}catch(_){}}
}
