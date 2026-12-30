/* engine_fixes.js — guarded engine crash fixes ported from otherwzm build 202612251347.
 * All offsets and original bytes were checked against ref/libs/libgame.so
 * (sha256 1f2ec35c…). Each fix is applied only when every original byte matches; an already
 * patched site is accepted as-is. A mismatch is reported without touching code or retrying.
 * No timers: pure patches run once at startup and the glass guard stays entirely in C.
 * Do not port upstream's [gscvars] constant rewrites here: runtime on OnePlus 9 showed the game
 * never reached the HTML bootstrap with them, and removing only those rewrites restored boot. */
if(!globalThis.labEngineFixes){
 globalThis.labEngineFixes={state:'pending',err:'',patches:{},glass:{state:'off',err:'',outside:0},cm:null,gp:null};
 (function(){
  const S=globalThis.labEngineFixes,L='wzm-engine';
  function logx(o){try{log(L,o);}catch(_){}}
  function hex(s){const a=new Uint8Array(s.length/2);for(let i=0;i<a.length;i++)a[i]=parseInt(s.substr(i*2,2),16);return a;}
  function same(a,b){if(a.length!==b.length)return false;for(let i=0;i<a.length;i++)if(a[i]!==b[i])return false;return true;}
  const PATCHES=[
   /* Rejoin: 0x1730cac read [part+0x14] for a weapon without that part (broken connection). */
   {id:'rejoin-part-guard',off:0x1730cac,
    want:'c9d002b0087c7d9329e11f91296968f80b1380524a5040392924ab9b2bd102d0293d40b96b412991686968f829010a0b00496938c0035fd6',
    put:'c9d002b029cd208b29fd43f9420100b40b1380524a5040392924ab9b2bd102d0293d40b96bcd208b682945f929010a0b00496938c0035fd6'},
   /* Minimap icons of type 3/4 raised fatal DEV ERROR 10609/10610; return no background like types 1/5. */
   {id:'map-icon-3',off:0x437384c,want:'010bfef0',put:'1b000014'},
   {id:'map-icon-4',off:0x4373860,want:'010bfef0',put:'16000014'},
   /* Particle emitter without a tag table: do not read a null x5. */
   {id:'fx-event-null-tag',off:0x12e5928,want:'307c4093',put:'f0031faa'},
   {id:'fx-event-null-caller',off:0x12e4c4c,want:'e1031f2a',put:'c50000b4'}
  ];
  for(const p of PATCHES){p.want=hex(p.want);p.put=hex(p.put);}
  function patchAll(b){
   if(typeof Memory==='undefined'||typeof Memory.patchCode!=='function')throw Error('Memory.patchCode unavailable');
   for(const p of PATCHES){
    try{
     const at=b.add(p.off),have=Array.from(new Uint8Array(at.readByteArray(p.want.length)));
     if(same(have,p.put)){S.patches[p.id]='already';continue;}
     if(!same(have,p.want)){S.patches[p.id]='mismatch';continue;}
     Memory.patchCode(at,p.want.length,function(code){code.writeByteArray(p.put);});
     S.patches[p.id]='applied';
    }catch(e){S.patches[p.id]='error:'+String((e&&e.message)||e).slice(0,80);}
   }
  }
  function installGlass(b){
   const G=S.glass;
   try{
    /* Static: adrp x8,0xc41e000 / ldr w8,[x8,#0x510] / cmp w8,#2 on the verified libgame. */
    const want=hex('e8f504b0081145b91f090071'),at=b.add(0x25617a4);
    if(!same(Array.from(new Uint8Array(at.readByteArray(want.length))),want)){G.state='mismatch';return;}
    if(typeof CModule!=='function'||typeof Interceptor==='undefined'||typeof Interceptor.replaceFast!=='function'){G.state='unavailable';return;}
    /* The pane list is empty on Nuketown while collision names 97 panes; callers dereference
       the result without a bounds check. Return null ("no glass data") when the index is past
       the list length at +0x7c. GP[1] counts rejected lookups for diagnostics. */
    const GP=Memory.alloc(16);GP.writeByteArray(new Uint8Array(16));
    const cm=new CModule([
     'typedef unsigned long long u64;',
     'extern volatile u64 GP[];',
     'u64 pane_data(unsigned int pane, unsigned int *at) {',
     '  u64 g = ((u64 (*)(unsigned int, unsigned int *))GP[0])(pane, at);',
     '  if (g && *at >= *(unsigned int *)(g + 0x7c)) { GP[1]++; return 0; }',
     '  return g;',
     '}'
    ].join('\n'),{GP});
    if(!cm.pane_data)throw Error('no pane_data entry');
    S.gp=GP;S.cm=cm;
    GP.writePointer(Interceptor.replaceFast(at,cm.pane_data));
    Interceptor.flush();
    G.state='hooked';
   }catch(e){G.state='error';G.err=String((e&&e.message)||e).slice(0,120);}
  }
  setTimeout(function(){
   try{
    const m=typeof Process!=='undefined'?Process.findModuleByName('libgame.so'):null;
    if(!m)throw Error('libgame unavailable');
    patchAll(m.base);installGlass(m.base);
    S.state=Object.keys(S.patches).every(function(k){return S.patches[k]==='applied'||S.patches[k]==='already';})
      && G_OK(S.glass)?'armed':'partial';
    logx({state:S.state,patches:S.patches,glass:S.glass.state});
   }catch(e){S.state='error';S.err=String((e&&e.message)||e).slice(0,120);logx({state:S.state,err:S.err});}
  },0);
  function G_OK(g){return g.state==='hooked'||g.state==='already';}
 })();
}
