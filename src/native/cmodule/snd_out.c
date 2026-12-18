/* snd_out.c - play MW2023 hit/kill 16-bit PCM on a private AAudio stream
 * (blocking write mode) and replace the engine's alias->voice call to mute
 * selected sound assets. CModule data is read-only; mutable state lives in
 * the JS cell passed as "snd".
 * Evidence: reverse/findings/research/snd-deep.md 6.a/6.b (0x250b2f0 is the only
 * alias->voice site; +0x08 asset, asset+0x08 asset id), audio-ui.md 1.5. */
typedef unsigned int u32;
typedef unsigned long long u64;
typedef unsigned long uthread;
typedef struct AAudioStreamBuilder AAudioStreamBuilder;
typedef struct AAudioStream AAudioStream;
extern int aa_create(AAudioStreamBuilder **);
extern void aa_setRate(AAudioStreamBuilder *, int);
extern void aa_setChannels(AAudioStreamBuilder *, int);
extern void aa_setDirection(AAudioStreamBuilder *, int);
extern void aa_setFormat(AAudioStreamBuilder *, int);
extern void aa_setSharing(AAudioStreamBuilder *, int);
extern void aa_setPerf(AAudioStreamBuilder *, int);
extern int aa_open(AAudioStreamBuilder *, AAudioStream **);
extern void aa_builder_delete(AAudioStreamBuilder *);
extern int aa_start(AAudioStream *);
extern int aa_write(AAudioStream *, const void *, int, long long);
extern int pth_create(uthread *, const void *, void *(*)(void *), void *);
extern int pth_detach(uthread);
typedef struct { volatile const short *src; volatile int len; volatile int pos; volatile int used; } Voice;
typedef struct {
 void *stream;
 void *orig;
 volatile int muteN;
 volatile u64 mute[8];
 const short *hit; volatile int hitN;
 const short *kill; volatile int killN;
 volatile int stop;
 volatile int on;            /* settings > COD20 hit sound; 0 = pass original engine audio */
 Voice v[16];
} SND;
extern SND snd;
static void snd_trig(const short *p, int n){
 if(!snd.on) return;
 if(!p || n<=0) return;
 for(int i=0;i<16;i++){
  if(!snd.v[i].used){
   snd.v[i].src=p; snd.v[i].len=n; snd.v[i].pos=0; snd.v[i].used=1; return;
  }
 }
}
static void *snd_thread(void *arg){
 float buf[512*2];
 for(;;){
  if(snd.stop) break;
  int n=512*2;
  for(int i=0;i<n;i++) buf[i]=0.0f;
  for(int vi=0;vi<16;vi++){
   if(!snd.on){ snd.v[vi].used=0; continue; }
   if(!snd.v[vi].used) continue;
   int p=snd.v[vi].pos;
   int len=snd.v[vi].len;
   const volatile short *src=snd.v[vi].src;
   if(p<0 || p>=len || !src){ snd.v[vi].used=0; continue; }
   for(int i=0;i<512 && p<len;i++,p++){
    float x=((float)src[p])*(1.0f/32768.0f);
    buf[2*i]+=x;
    buf[2*i+1]+=x;
   }
   snd.v[vi].pos=p;
   if(p>=len) snd.v[vi].used=0;
  }
  for(int i=0;i<n;i++){
   float x=buf[i];
   if(x>1.0f) x=1.0f;
   if(x<-1.0f) x=-1.0f;
   buf[i]=x;
  }
  int off=0;
  while(off<512){
   int r=aa_write((AAudioStream *)snd.stream,buf+off*2,512-off,100000000LL);
   /* A stream error must not change the user's choice: keep snd.on so the
      engine's original hit/kill layers stay muted. The thread exits; no
      silent fallback to the stock sounds. */
   if(r<0){ snd.stop=1; for(int i=0;i<16;i++) snd.v[i].used=0; return 0; }
   if(r>0) off+=r;
  }
 }
 return 0;
}
void snd_set_pcm(const short *hit, int hitN, const short *kill, int killN){
 snd.hit=hit; snd.hitN=hitN; snd.kill=kill; snd.killN=killN;
}
void snd_add_mute(u32 lo, u32 hi){
 if(snd.muteN>=8) return;
 snd.mute[snd.muteN]=((u64)hi<<32)|lo;
 snd.muteN++;
}
void snd_set_orig(void *p){ snd.orig=p; }
void snd_set_on(int v){ snd.on=v?1:0; }
int snd_start(void){
 for(int i=0;i<16;i++){ snd.v[i].src=0; snd.v[i].len=0; snd.v[i].pos=0; snd.v[i].used=0; }
 snd.stop=0;
 snd.on=1;
 AAudioStreamBuilder *b=0;
 int r=aa_create(&b);
 if(r) return r;
 aa_setRate(b,48000);
 aa_setChannels(b,2);
 aa_setDirection(b,0);
 aa_setFormat(b,2);
 aa_setSharing(b,1);
 aa_setPerf(b,12);
 AAudioStream *st=0;
 r=aa_open(b,&st);
 aa_builder_delete(b);
 if(r) return r;
 snd.stream=st;
 r=aa_start(st);
 if(r){ snd.stream=0; return r; }
 uthread th=0;
 r=pth_create(&th,0,snd_thread,0);
 if(r){ return r; }
 pth_detach(th);
 return 0;
}
void snd_hit(void){ snd_trig(snd.hit,snd.hitN); }
void snd_kill(void){ snd_trig(snd.kill,snd.killN); }
int snd_alias_voice(void *alias, u64 x1){
 if(snd.on&&alias){
  u64 asset=*(u64 *)((char *)alias+8);
  if(asset>0x10000){
   u64 id=*(u64 *)(asset+8);
   for(int i=0;i<snd.muteN;i++){
    if(snd.mute[i]==id) return 0;
   }
  }
 }
 if(snd.orig) return ((int (*)(void *,u64))snd.orig)(alias,x1);
 return 0;
}
