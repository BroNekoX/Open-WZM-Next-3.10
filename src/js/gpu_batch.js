/* gpu_batch.js — 上游 gpubatch（202612132246/202612170057）的 JS + CModule 移植。
 * 默认 gpu_batch/gpu_crumbs/gpu_halfrate=1（半速仅 class 1）；class 2 在 Adreno 660 上整屏洋红，默认禁止开启。
 * 硬约束：hook 只在定时器线程安装；合并前必须确认 vkCreateDevice 的 multiDrawIndirect；CModule/cell 需保活；
 *          SPIR-V oldmap clamp（binding 294）沿用 labGpu.json 的 oldmap_clamp（缺键开）。
 * 证据与 A/B 数字见 docs/PITFALLS.md 与 CHANGELOG；其它 GPU 上 class 2 的收益仍为 hypothesis。 */
if(!globalThis.labGpuBatchArmed){
 globalThis.labGpuBatchArmed=1;
 globalThis.labGpuBatch=(function(){
  var L='wzm-gpubatch';
  var MEDIA='/sdcard/Android/media/com.activision.callofduty.wzm310x/';
  /* 每帧函数（libgame.so 静态，runtime：fps_cap.js 同址已在真机生效）。半速奇偶的唯一来源。 */
  var FRAME_FN=0x209f6f0;
  /* VkPhysicalDeviceFeatures 第 36 字节 = multiDrawIndirect（VkBool32，static）。 */
  var MDI_FEAT_OFF=36;
  /* vkCreateDevice 没见到的一次性判定时限；判定过就再不看，不重试。 */
  var DEV_PROBE_MS=30000;
  /* 上游 GB.stats() 的统计间隔（120 s，runtime：上游设备实测口径）。 */
  var STATS_MS=120000;
  /* M[] 下标：与 C 里 extern u32 M[64] 的用法逐项一致，编号沿用上游。
     dupCompute:15 是本项目新增（计算管线同管线重复绑定被跳过，runtime：docs/GPU-PASSES.md §8.3）。 */
  var MO={merge:0,crumbs:1,mdi:2,merged:3,draws:4,crumbsDropped:5,crumbVotes:6,hhasMiss:45,
         badModules:9,badPipelines:10,drawsKept:11,slotBusy:12,unknownCmd:13,dupBinds:14,dupCompute:15,
          frames:20,halfrate:22,halfSkippedDispatches:23,halfSkippedCopies:24,
          clamp:40,clampCount:41,clamped:42,clampRejected:43,clampAllocFailures:44,
          fieldModules:46,fieldFolds:47,fieldRejected:48,
          fmaModules:49,fmaFolds:50,fmaChainRejected:51,fma:52,
          identModules:53,identFolds:54,identChainRejected:55,ident:56,grade:57,graded:62};
  var ST={state:'pending',err:''};
  /* CModule 的 cell 指针只有 install() 之后才有；stats()/set()/half() 在装之前也必须能回答。 */
  var M=null,R=null;
  var GB={unknown:[],asked:{},mdi:'',devSeen:0,err:'',devErr:'',oldmapErr:'',realCreateDevice:null,devCb:null,feat:null};
  function logx(o){try{log(L,o);}catch(_){}}
  function u(o){return M?M.add(4*o).readU32():0;}
  function stats(){
   return {merge:u(MO.merge),crumbs:u(MO.crumbs),mdi:GB.mdi||'device not seen',
    merged:u(MO.merged),draws:u(MO.draws),crumbsDropped:u(MO.crumbsDropped),crumbVotes:u(MO.crumbVotes),
    badModules:u(MO.badModules),badPipelines:u(MO.badPipelines),drawsKept:u(MO.drawsKept),dupBinds:u(MO.dupBinds),
   dupCompute:u(MO.dupCompute),
   slotBusy:u(MO.slotBusy),frames:u(MO.frames),halfrate:u(MO.halfrate),
   halfSkippedDispatches:u(MO.halfSkippedDispatches),halfSkippedCopies:u(MO.halfSkippedCopies),
    clamp:u(MO.clamp),clampCount:u(MO.clampCount),clamped:u(MO.clamped),clampRejected:u(MO.clampRejected),
    clampAllocFailures:u(MO.clampAllocFailures),
    fieldModules:u(MO.fieldModules),fieldFolds:u(MO.fieldFolds),fieldRejected:u(MO.fieldRejected),
    fma:u(MO.fma),fmaModules:u(MO.fmaModules),fmaFolds:u(MO.fmaFolds),fmaChainRejected:u(MO.fmaChainRejected),
    ident:u(MO.ident),identModules:u(MO.identModules),identFolds:u(MO.identFolds),identChainRejected:u(MO.identChainRejected),
    grade:u(MO.grade),graded:u(MO.graded),
    hhasMiss:u(MO.hhasMiss),unknownCmd:GB.unknown,wrapped:Object.keys(GB.asked).length,err:GB.err||GB.devErr||GB.oldmapErr||ST.err||''};
  }
  /* 对局内的在线 A/B（上游同名 API）：set(merge,crumbs) 开关合并与 breadcrumb 丢弃，
     half(mask) 改半速 class 掩码（mask&3，3 才会带 class 2）。 */
  ST.stats=stats;
  ST.set=function(merge,crumbs){
   if(!M)return 'not installed';
   M.writeU32(merge?1:0);M.add(4*MO.crumbs).writeU32(crumbs?1:0);
   return 'merge '+(merge?1:0)+' crumbs '+(crumbs?1:0);
  };
  ST.half=function(mask){
   if(!M)return 'not installed';
   M.add(4*MO.halfrate).writeU32(mask&3);
   return 'halfrate '+(mask&3);
  };
  function skipped(why){ST.state='skipped';ST.err=why;logx({state:'skipped',why:why});}
  function install(){
   try{
    if(typeof CModule!=='function'){skipped('no-cmodule');return;}
    if(typeof Interceptor==='undefined'||typeof Interceptor.attach!=='function'){skipped('no-frida');return;}
    /* 自定义图形驱动的 loader 副本与系统 libvulkan 不是同一个模块；不混用 stock 导出 hook。 */
    if(globalThis.__wzmGD&&globalThis.__wzmGD.mod){skipped('custom-driver');return;}
    /* 配置只读一次；读失败视为 {}。在定时器线程上读，泵的引擎线程不碰 FUSE。 */
    var CFG={};try{CFG=JSON.parse(File.readAllText(MEDIA+'labGpu.json'))||{};}catch(_){CFG={};}
    var wantMerge=String(CFG.gpu_batch||'1')!=='0';
    var wantCrumbs=String(CFG.gpu_crumbs||'1')!=='0';
    var wantFma=String(CFG.gpu_fma??'1')!=='0';
    var wantIdent=String(CFG.gpu_ident??'1')!=='0';
    /* class 2 默认永久关闭（Adreno 660 上整屏洋红）；只有显式 "3" 才允许。默认值永远不是 3。 */
    var hr=String(CFG.gpu_halfrate||'1'),halfMask=hr==='0'?0:(hr==='3'?3:1);
    /* 旧图已装判定：和 clean_base 的 B1 同源（ProjectWZMOldMapsFound）。gpu_batch 的 install 是
       setTimeout(0) 运行的，这时整段脚本已求值完；同步调一次 labOmProbe.probe()，不等它 1.5 s 的
       定时器。已经有 found 就直接用，不去碰探测。 */
    var haveOld=false;
    try{
     var omf=globalThis.ProjectWZMOldMapsFound;
     if((!omf||!omf.length)&&globalThis.labOmProbe&&typeof globalThis.labOmProbe.probe==='function')globalThis.labOmProbe.probe();
     omf=globalThis.ProjectWZMOldMapsFound;
     haveOld=!!(omf&&omf.length);
    }catch(e){GB.oldmapErr=String(e&&e.message||e).slice(0,120);}
    /* 上游 wantClamp：OLDMAPS.length>0 && String(gs.oldmap_clamp||'1')!=='0'。缺键默认开。 */
    var wantClamp=haveOld&&String(CFG.oldmap_clamp||'1')!=='0';
    if(!globalThis.labGrade&&!wantMerge&&!wantCrumbs&&!halfMask&&!wantClamp&&!wantFma&&!wantIdent){ST.state='off';logx({state:'off'});return;}
    /* libvulkan：一次性探测，取不到就 skipped，不重试。 */
    var vk=Process.findModuleByName('libvulkan.so');
    if(!vk){try{vk=Module.load('libvulkan.so');}catch(_){vk=null;}}
    if(!vk){skipped('no-libvulkan');return;}
    /* 半速奇偶要 libgame 的每帧函数；拿不到就只关半速，另两项照常。 */
    var labgame=null;
    if(halfMask){
     labgame=Process.findModuleByName('libgame.so');
     if(!labgame){halfMask=0;logx({halfrate:0,why:'no-libgame.so'});}
    }
    var CMDS=['vkCmdBindPipeline','vkCmdSetViewport','vkCmdSetScissor','vkCmdSetLineWidth','vkCmdSetDepthBias','vkCmdSetBlendConstants',
     'vkCmdSetDepthBounds','vkCmdSetStencilCompareMask','vkCmdSetStencilWriteMask','vkCmdSetStencilReference','vkCmdBindDescriptorSets',
     'vkCmdBindIndexBuffer','vkCmdBindVertexBuffers','vkCmdDraw','vkCmdDrawIndexed','vkCmdDrawIndirect','vkCmdDrawIndexedIndirect',
     'vkCmdDispatch','vkCmdDispatchIndirect','vkCmdCopyBuffer','vkCmdCopyImage','vkCmdBlitImage','vkCmdCopyBufferToImage',
     'vkCmdCopyImageToBuffer','vkCmdUpdateBuffer','vkCmdFillBuffer','vkCmdClearColorImage','vkCmdClearDepthStencilImage',
     'vkCmdClearAttachments','vkCmdResolveImage','vkCmdSetEvent','vkCmdResetEvent','vkCmdWaitEvents','vkCmdPipelineBarrier',
     'vkCmdBeginQuery','vkCmdEndQuery','vkCmdResetQueryPool','vkCmdWriteTimestamp','vkCmdCopyQueryPoolResults','vkCmdPushConstants',
     'vkCmdBeginRenderPass','vkCmdNextSubpass','vkCmdEndRenderPass','vkCmdExecuteCommands',
     'vkCmdSetDeviceMask','vkCmdSetDeviceMaskKHR','vkCmdDispatchBase','vkCmdDispatchBaseKHR',
     'vkCmdDrawIndirectCount','vkCmdDrawIndirectCountKHR','vkCmdDrawIndexedIndirectCount','vkCmdDrawIndexedIndirectCountKHR',
     'vkCmdBeginRenderPass2','vkCmdBeginRenderPass2KHR','vkCmdNextSubpass2','vkCmdNextSubpass2KHR','vkCmdEndRenderPass2','vkCmdEndRenderPass2KHR',
     'vkCmdPushDescriptorSetKHR','vkCmdPushDescriptorSetWithTemplateKHR',
     'vkCmdBeginDebugUtilsLabelEXT','vkCmdEndDebugUtilsLabelEXT','vkCmdInsertDebugUtilsLabelEXT',
     'vkCmdDebugMarkerBeginEXT','vkCmdDebugMarkerEndEXT','vkCmdDebugMarkerInsertEXT',
     'vkCmdSetFragmentShadingRateKHR','vkCmdSetEvent2','vkCmdSetEvent2KHR','vkCmdResetEvent2','vkCmdResetEvent2KHR','vkCmdWaitEvents2',
     'vkCmdWaitEvents2KHR','vkCmdPipelineBarrier2','vkCmdPipelineBarrier2KHR','vkCmdWriteTimestamp2','vkCmdWriteTimestamp2KHR',
     'vkCmdCopyBuffer2','vkCmdCopyBuffer2KHR','vkCmdCopyImage2','vkCmdCopyImage2KHR','vkCmdCopyBufferToImage2','vkCmdCopyBufferToImage2KHR',
     'vkCmdCopyImageToBuffer2','vkCmdCopyImageToBuffer2KHR','vkCmdBlitImage2','vkCmdBlitImage2KHR','vkCmdResolveImage2','vkCmdResolveImage2KHR',
     'vkCmdBeginRendering','vkCmdBeginRenderingKHR','vkCmdEndRendering','vkCmdEndRenderingKHR',
     'vkCmdSetCullMode','vkCmdSetCullModeEXT','vkCmdSetFrontFace','vkCmdSetFrontFaceEXT','vkCmdSetPrimitiveTopology','vkCmdSetPrimitiveTopologyEXT',
     'vkCmdSetViewportWithCount','vkCmdSetViewportWithCountEXT','vkCmdSetScissorWithCount','vkCmdSetScissorWithCountEXT',
     'vkCmdBindVertexBuffers2','vkCmdBindVertexBuffers2EXT','vkCmdSetDepthTestEnable','vkCmdSetDepthTestEnableEXT',
     'vkCmdSetDepthWriteEnable','vkCmdSetDepthWriteEnableEXT','vkCmdSetDepthCompareOp','vkCmdSetDepthCompareOpEXT',
     'vkCmdSetDepthBoundsTestEnable','vkCmdSetDepthBoundsTestEnableEXT','vkCmdSetStencilTestEnable','vkCmdSetStencilTestEnableEXT',
     'vkCmdSetStencilOp','vkCmdSetStencilOpEXT','vkCmdSetRasterizerDiscardEnable','vkCmdSetRasterizerDiscardEnableEXT',
     'vkCmdSetDepthBiasEnable','vkCmdSetDepthBiasEnableEXT','vkCmdSetPrimitiveRestartEnable','vkCmdSetPrimitiveRestartEnableEXT',
     'vkCmdSetVertexInputEXT','vkCmdSetColorWriteEnableEXT','vkCmdSetLogicOpEXT','vkCmdSetPatchControlPointsEXT',
     'vkCmdSetLineStippleEXT','vkCmdSetDiscardRectangleEXT','vkCmdSetSampleLocationsEXT','vkCmdBeginConditionalRenderingEXT',
     'vkCmdEndConditionalRenderingEXT','vkCmdBeginTransformFeedbackEXT','vkCmdEndTransformFeedbackEXT','vkCmdBindTransformFeedbackBuffersEXT',
     'vkCmdBeginQueryIndexedEXT','vkCmdEndQueryIndexedEXT','vkCmdDrawIndirectByteCountEXT','vkCmdDrawMultiEXT','vkCmdDrawMultiIndexedEXT'];
    var FLOATS={vkCmdSetDepthBias:3,vkCmdSetLineWidth:1,vkCmdSetDepthBounds:2};
    var OTHER=['vkEndCommandBuffer','vkBeginCommandBuffer','vkResetCommandBuffer','vkCreateShaderModule','vkCreateGraphicsPipelines','vkCreateComputePipelines'];
    var NAMES=CMDS.concat(OTHER),IDX={};
    NAMES.forEach(function(n,i){IDX[n]=i;});
    var NR=NAMES.length;
    /* CModule 数据段只读：C 的全部状态都放在这些由 JS 分配的、已清零的 cell 里。 */
    var cell=function(n){var p=Memory.alloc(n);p.writeByteArray(new Uint8Array(n).buffer);return p;};
    M=cell(256);R=cell(8*NR);
    var SL=cell(64*48),G=cell(64*24),HB=cell(8*8192),HM=cell(8*8192),
        KM=cell(8*8192),VM=cell(4*8192),KP=cell(8*8192),VP=cell(4*8192),CC=cell(64*24);
    var iDI=IDX.vkCmdDrawIndexedIndirect,iDN=IDX.vkCmdDrawIndirect;
    /* C 源：结构 / M[] 下标 / 哈希 / 探测步长 / clamp 逐条沿用上游；clamp 用 libc malloc/free。
       NR（R[] 的长度）与 special 函数的下标用 NAMES 现算的值内插，和 IDX 永远一致。 */
    var CS=`/*__C_INCLUDE__:gpu_batch.c__*/`;
    /* 有专属包装的函数（special）；其余 CMDS 按下面的模板批量生成，下标就是 IDX 里的值。 */
    var special={vkCmdDrawIndexedIndirect:'w_di',vkCmdDrawIndirect:'w_dn',vkCmdBindPipeline:'w_bind',vkCmdFillBuffer:'w_fill',
     vkCmdDraw:'w_draw',vkCmdDrawIndexed:'w_indexed',vkCmdBindDescriptorSets:'w_sets',
     vkCmdBindVertexBuffers:'w_vertices',vkCmdBindIndexBuffer:'w_indices',vkCmdPipelineBarrier:'w_barrier',
     vkCmdSetViewport:'w_viewport',vkCmdSetScissor:'w_scissor',vkCmdBeginRenderPass:'w_rp_begin',vkCmdEndRenderPass:'w_rp_end',
     vkEndCommandBuffer:'w_end',vkBeginCommandBuffer:'w_begin',vkResetCommandBuffer:'w_reset',vkCreateShaderModule:'w_sm',
     vkCreateGraphicsPipelines:'w_gp',vkCreateComputePipelines:'w_cp',vkCmdDispatch:'w_disp',vkCmdDispatchIndirect:'w_dispi',
     vkCmdCopyImage:'w_cimg'};
    CMDS.forEach(function(n,i){
     if(special[n])return;
     var nf=FLOATS[n];
     if(nf){
      var ps=[],as=[];
      for(var k=0;k<nf;k++){ps.push('float f'+k);as.push('f'+k);}
      CS+='void w'+i+'(void *c, '+ps.join(', ')+') { gb_flush(c); ((void (*)(void*, '+ps.map(function(){return 'float';}).join(', ')+'))R['+i+'])(c, '+as.join(', ')+'); }\n';
     }else{
      CS+='void w'+i+'(void *a, void *b, void *c, void *d, void *e, void *f, void *g, void *h, void *i, void *j, void *k, void *l) { gb_flush(a); ((fn12)R['+i+'])(a, b, c, d, e, f, g, h, i, j, k, l); }\n';
     }
    });
    var libc=Process.getModuleByName('libc.so');
    var cm=new CModule(CS,{M:M,R:R,S:SL,G:G,HB:HB,HM:HM,KM:KM,VM:VM,KP:KP,VP:VP,CC:CC,
     malloc:libc.getExportByName('malloc'),free:libc.getExportByName('free')});
    var WR={};
    NAMES.forEach(function(n,i){WR[n]=cm[special[n]||('w'+i)];});
    /* GC 保活：CModule 与每个 cell 都是 JS 堆对象，没人引用就会被回收 —— 代码页一还回去，
       引擎下次调包装函数就是 SEGV_ACCERR（真机 2026-12-14：WZM_Main 跳进已释放的匿名页，
       pc == fault addr）。上游同样把 cm 和所有 cell 挂在 GB 上。 */
    GB.keep={cm:cm,M:M,R:R,WR:WR,S:SL,G:G,HB:HB,HM:HM,KM:KM,VM:VM,KP:KP,VP:VP,CC:CC};
    M.writeU32(wantMerge?1:0);
    M.add(4*MO.crumbs).writeU32(wantCrumbs?1:0);
    M.add(4*MO.halfrate).writeU32(halfMask);
    M.add(4*MO.clamp).writeU32(wantClamp?1:0);
    M.add(4*MO.fma).writeU32(wantFma?1:0);
    M.add(4*MO.ident).writeU32(wantIdent?1:0);
    if(globalThis.labGrade){
     globalThis.labGrade.forEach((x,i)=>M.add(4*(MO.grade+1+i)).writeFloat(x));
     M.add(4*MO.grade).writeU32(1);
    }
    if(wantClamp)logx({msg:'bindless image index clamp on (converted maps installed)'});
    else if(haveOld)logx({msg:'bindless image index clamp off (labGpu.oldmap_clamp=0)'});
    /* 半速只在开的时候把 gb_frame 注册进唯一的 0x209f6f0 dispatcher（frame_hook.c）；它给 parity 提供帧计数。 */
    if(halfMask)globalThis.labFrameDispatch.add(cm.gb_frame);
    /* vkCreateDevice：先查设备是否支持 multiDrawIndirect（第 36 字节），支持才把 pEnabledFeatures 那位置 1；
       pNext 链里的 VkPhysicalDeviceFeatures2(1000059000) 也照上游处理。不支持就一次都不合并。 */
    var gpdf=vk.findExportByName('vkGetPhysicalDeviceFeatures');
    var getFeat=gpdf?new NativeFunction(gpdf,'void',['pointer','pointer']):null;
    GB.devCb=new NativeCallback(function(phys,ci,al,out){
     GB.devSeen=1;
     try{
      if(getFeat&&!ci.isNull()){
       var sup=cell(256);getFeat(phys,sup);
       if(sup.add(MDI_FEAT_OFF).readU32()){
        var f=ci.add(64).readPointer();
        if(f.isNull()){
         for(var p=ci.add(8).readPointer(),n=0;!p.isNull()&&n<32;p=p.add(8).readPointer(),n++){
          if(p.readU32()===1000059000){f=p.add(16);break;}
         }
        }
        /* 这个 cell 必须一直被 GB 引用着：pEnabledFeatures 指向它，NativePointer 被 GC 就没了 */
        if(f.isNull()){GB.feat=cell(256);ci.add(64).writePointer(GB.feat);f=GB.feat;}
        var was=f.add(MDI_FEAT_OFF).readU32();
        f.add(MDI_FEAT_OFF).writeU32(1);
        M.add(4*MO.mdi).writeU32(1);
        GB.mdi=was?'already on':'enabled';
       }else GB.mdi='not supported';
      }
     }catch(e){GB.devErr=String(e);}
     var r=GB.realCreateDevice(phys,ci,al,out);
     if(r!==0&&M.add(4*MO.mdi).readU32()){M.add(4*MO.mdi).writeU32(0);GB.mdi+=', vkCreateDevice '+r;}
     return r;
    },'int',['pointer','pointer','pointer','pointer']);
    /* 合并关闭时只包装这一小撮（上游 :380 的原话，含 wantClamp 的 vkCreateShaderModule） */
    var AMORT=['vkCmdBindPipeline','vkCmdDispatch','vkCmdDispatchIndirect','vkCmdCopyImage','vkBeginCommandBuffer','vkCreateShaderModule','vkCreateComputePipelines'];
    function wrapName(name,ret){
     if(ret.isNull())return ret;
     if(wantClamp&&name==='vkCreateDescriptorSetLayout'){oldmapLayoutHook(ret);return ret;}
     if(!wantMerge&&name!=='vkCmdFillBuffer'&&!(halfMask&&AMORT.indexOf(name)>=0)&&
        !((wantClamp||wantFma||wantIdent||globalThis.labGrade)&&name==='vkCreateShaderModule'))return ret;
     if(name==='vkCreateDevice'){
      if(!GB.realCreateDevice)GB.realCreateDevice=new NativeFunction(ret,'int',['pointer','pointer','pointer','pointer']);
      return GB.devCb;
     }
     var i=IDX[name];
     if(i===undefined){
      /* 没登记的 vkCmd*：立刻关合并（M[13]），每个名字只记一次日志 */
      if(name.indexOf('vkCmd')===0&&GB.unknown.indexOf(name)<0){
       GB.unknown.push(name);M.add(4*MO.unknownCmd).writeU32(1);
       logx({state:'merge off',unknownCmd:name});
      }
      return ret;
     }
     if(ret.equals(WR[name]))return ret;
     R.add(8*i).writePointer(ret);GB.asked[name]=1;
     return WR[name];
    }
    /* [oldmap] binding 294 的 descriptorCount，从 vkCreateDescriptorSetLayout 的
       VkDescriptorSetLayoutCreateInfo 读（+20 bindingCount，+24 pBindings；每条 24B，binding +0，
       descriptorCount +8）。只记第一次的有效 count，写到 M[41] 供 spv_clamp 当上界。 */
    function oldmapLayoutHook(p){
     if(GB.layoutHooked)return; GB.layoutHooked=true;
     Interceptor.attach(p,{onEnter:function(a){try{
      var ci=a[1]; if(ci.isNull())return;
      var n=ci.add(20).readU32(),bs=ci.add(24).readPointer(); if(bs.isNull()||n>4096)return;
      for(var i=0;i<n;i++){var e=bs.add(24*i); if(e.readU32()===294){var cnt=e.add(8).readU32();
       if(cnt>0&&!M.add(4*MO.clampCount).readU32()){M.add(4*MO.clampCount).writeU32(cnt);
        logx({msg:'bindless image array (binding 294): '+cnt+' descriptors'});}}}
     }catch(_){}}});
    }
    var exs=['vkGetDeviceProcAddr','vkGetInstanceProcAddr'];
    for(var x=0;x<exs.length;x++){
     var ep=vk.findExportByName(exs[x]);
     if(!ep)continue;
     Interceptor.attach(ep,{
      onEnter:function(a){this.n=a[1].isNull()?'':a[1].readUtf8String();},
      /* 返回值替换：引擎线程里抛异常会毁掉后续命令，所以只记 GB.err，不往外抛。 */
      onLeave:function(r){
       if(!this.n||this.n.indexOf('vk')!==0)return;
       try{var w=wrapName(this.n,r);if(!w.equals(r))r.replace(w);}catch(e){GB.err=String(e);}
      }
     });
    }
    ST.state='armed';
    /* 安装完成打一次 stats，之后每 120 s 一次（递归 setTimeout，不用 setInterval 在引擎线程堆定时器）。 */
    (function tick(){var o=stats();o.state=ST.state;logx(o);setTimeout(tick,STATS_MS);})();
    /* 一次性探测（只报事实，不改状态）：30 s 内没见到 vkCreateDevice 就打一行，方便真机分诊
       “装了没效果”。真值始终看 stats() 的 mdi / merge / draws；晚到的 device 仍然会正常接上。 */
    setTimeout(function(){
     if(GB.devSeen)return;
     logx({state:'no-device-yet',afterMs:DEV_PROBE_MS,mdi:GB.mdi||'device not seen'});
    },DEV_PROBE_MS);
   }catch(e){
    ST.state='error';ST.err=String(e&&e.message||e).slice(0,160);
    logx({state:'error',err:ST.err});
   }
  }
  setTimeout(install,0);
  return ST;
 })();
}
