/* static: 3.10 CN, reverse/findings/verdansk-pages-20270101.md. Page stride, bounds and
 * index shifts must change together, before allocation and before any match scripts run. */
if (globalThis.labVerdanskRequested) {
 function prepareVerdansk(base){
  const words = [
   [0x10f168c, 0x530e7d0a, 0x530f7d0a],
   [0x10f1990, 0x53124688, 0x53114288],
   [0x10f1e18, 0x53124708, 0x53114308],
   [0x10f1e2c, 0x11401117, 0x11402117],
   [0x10f1e48, 0x114012f7, 0x114022f7],
   [0x10f1fb0, 0x530e7c0a, 0x530f7c0a],
   [0x10f21b0, 0x530e7e68, 0x530f7e68],
   [0x10f25c8, 0x5287ffeb, 0x528fffeb],
   [0x10f25dc, 0x91401108, 0x91402108],
   [0x10f2a24, 0x530e7e68, 0x530f7e68],
   [0x10f2be8, 0x530e7ec8, 0x530f7ec8],
   [0x10f2ea0, 0x530e7f48, 0x530f7f48],
   [0x10f3238, 0x530e7f48, 0x530f7f48],
   [0x10f5070, 0x530e7e88, 0x530f7e88],
   [0x10f92c8, 0x530e7f08, 0x530f7f08],
   [0x10f9694, 0x530e7f48, 0x530f7f48],
   [0x10fc414, 0x530e7d0a, 0x530f7d0a],
   [0x10fd43c, 0x53124428, 0x53114028],
   [0x10fd44c, 0x11401108, 0x11402108],
   [0x10fd54c, 0x530e7ec9, 0x530f7ec9],
   [0x1107ab8, 0x530e7e88, 0x530f7e88],
   [0x1107c84, 0xd36db038, 0xd36cac38],
   [0x1107ce4, 0xd36db100, 0xd36cad00]
  ];
  let original = 0, expanded = 0;
  for (const [off, before, after] of words) {
   const value = base.add(off).readU32();
   if (value === before) original++;
   if (value === after) expanded++;
  }
  if (expanded === words.length) return true;
  if (original !== words.length || !base.add(0xc5fea40).readPointer().isNull()) return false;
  const start = words[0][0], size = words[words.length - 1][0] + 4 - start;
  Memory.patchCode(base.add(start), size, function(code){
   for (const [off, , after] of words) code.add(off - start).writeU32(after);
  });
  return words.every(([off, , after]) => base.add(off).readU32() === after);
 }
 // A denied code mapping must not abort the rest of the module observer.
 try {
  globalThis.labVerdanskReady = prepareVerdansk(m.base);
 } catch (e) {
  globalThis.labVerdanskReady = false;
  log('br-capacity-error',{error:String(e)});
 }
}
