/* Keep the native listener and its storage alive for the lifetime of the setter. */
function labTextureListener(site,node,bias){
  const cell=Memory.alloc(16);
  const cm=new CModule(`/*__C_INCLUDE__:texture_override.c__*/`,{texture_node:cell});
  function update(key,value){
    cell.add(8).writePointer(ptr(value));
    cell.writePointer(key);
  }
  update(node,bias);
  const listener=Interceptor.attach(site,{onEnter:cm.texture_enter});
  return {update:update,cm:cm,cell:cell,listener:listener};
}
