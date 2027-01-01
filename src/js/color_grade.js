/* Settings are normalized once by the startup loader. Changing a shader midway
 * through pipeline creation would mix two grades until the next cold start. */
globalThis.labGrade=(function(gfx){
 const read=(key,min)=>Number.isFinite(gfx[key])?Math.max(min,Math.min(2,gfx[key])):1;
 const values=[read('grade_contrast',0),read('grade_saturation',0),read('grade_brightness',0),1/read('grade_gamma',0.5)];
 return values.every(x=>x===1)?null:values;
})(s.gfx);
