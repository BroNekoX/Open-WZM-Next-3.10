if (globalThis.labVerdanskRequested) {
 pre += '\nrawset(_G,"ProjectWZMVerdanskPool",' + (globalThis.labVerdanskReady === true ? 'true' : 'false') + ')\n';
}
