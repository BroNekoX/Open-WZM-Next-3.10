/* snd_out.c - MW2023 hit/kill feedback and native combat trigger filters.
 * Evidence: reverse/findings/research/snd-deep.md 10 (0x40a4a90/0x1caa2b8/
 * 0x1cab868 fields).  The three combat hooks are Gum onEnter listeners so the
 * engine entry points keep their original bodies.  localClientNum is sampled
 * by the existing 500ms LAN tick; native hooks read only the cached value.
 * The mutex owns all cross-thread queue and worker transitions.
 */
#include <gum/guminterceptor.h>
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
extern int aa_close(AAudioStream *);
extern int pth_create(uthread *, const void *, void *(*)(void *), void *);
extern int pth_detach(uthread);
extern int pth_mutex_init(void *, void *);
extern int pth_mutex_lock(void *);
extern int pth_mutex_unlock(void *);
extern int clk_gettime(int, void *);
typedef struct { long sec; long nsec; } Timespec;
typedef struct { const short *src; int len; int pos; int used; } Voice;
/* Bionic arm64 pthread_mutex_t is 40 bytes; reserve 64 with uniform alignment. */
typedef struct { u64 pad[8]; } Lock;
typedef struct {
 void *stream;
 void *orig;
 volatile int muteN;
 volatile u64 mute[8];
 const short *hit; volatile int hitN;
 const short *kill; volatile int killN;
 volatile int stop;             /* keep at +0x74: diagnostics read this cell */
 volatile int on;               /* settings > COD20 hit sound */
 Voice v[16];
 volatile u64 hit_alias[4];
 volatile int hit_alias_n;
 volatile int initialized;
 volatile int cn;
 volatile u64 last_hit;
 volatile u64 last_kill;
 volatile u32 alias_hits;
 volatile u32 restarts;
 Lock lock;
} SND;
extern SND snd;

typedef int (*orig_alias_fn)(void *, u64);

static u64 now_ms(void){
 Timespec t;
 if(clk_gettime(1, &t)!=0) return 0;
 return (u64)t.sec*1000u+(u64)t.nsec/1000000u;
}
static void lock_voices(void){ pth_mutex_lock(&snd.lock); }
static void unlock_voices(void){ pth_mutex_unlock(&snd.lock); }
static void clear_voices_locked(void){
 for(int i=0;i<16;i++){
  snd.v[i].used=0; snd.v[i].src=0; snd.v[i].len=0; snd.v[i].pos=0;
 }
}
static void enqueue_locked(const short *p, int n){
 if(!p || n<=0) return;
 for(int i=0;i<16;i++) if(!snd.v[i].used){
  snd.v[i].src=p; snd.v[i].len=n; snd.v[i].pos=0; snd.v[i].used=1;
  return;
 }
}
/* Called with lock held. A negative write result leaves stop set so the next feedback
   event is the single retry point; the user's on setting is never changed. */
static void *snd_thread(void *arg);
static int start_locked(void){
 if(snd.stream) return 0;
 clear_voices_locked();
 snd.stop=1;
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
 if(r){ snd.stream=0; aa_close(st); return r; }
 uthread th=0;
 /* The worker receives its own stream: a later retry may replace snd.stream
    while an errored worker is closing its old handle. */
 r=pth_create(&th,0,snd_thread,(void *)st);
 if(r){ snd.stream=0; aa_close(st); return r; }
 pth_detach(th);
 snd.stop=0;
 return 0;
}
static void *snd_thread(void *arg){
 AAudioStream *stream=(AAudioStream *)arg;
 float buf[1024];
 for(;;){
  const short *srcs[16]; int starts[16], ends[16], used[16];
  lock_voices();
  if(snd.stop){ unlock_voices(); return 0; }
  if(!snd.on) clear_voices_locked();
  for(int i=0;i<16;i++){
   used[i]=0; srcs[i]=0; starts[i]=ends[i]=0;
   if(!snd.v[i].used) continue;
   int at=snd.v[i].pos, len=snd.v[i].len;
   const short *src=snd.v[i].src;
   if(!src || at<0 || at>=len){ snd.v[i].used=0; continue; }
   int end=at+512; if(end>len) end=len;
   srcs[i]=src; starts[i]=at; ends[i]=end; used[i]=1;
   snd.v[i].pos=end;
   if(end>=len) snd.v[i].used=0;
  }
  unlock_voices();
  for(int i=0;i<1024;i++) buf[i]=0.0f;
  for(int vi=0;vi<16;vi++) if(used[vi]){
   const short *src=srcs[vi];
   int at=starts[vi], end=ends[vi];
   while(at<end){
    float x=((float)src[at])*(1.0f/32768.0f);
    int out=(at-starts[vi])*2;
    buf[out]+=x; buf[out+1]+=x;
    at++;
   }
  }
  for(int i=0;i<1024;i++){
   float x=buf[i];
   if(x>1.0f) x=1.0f;
   if(x<-1.0f) x=-1.0f;
   buf[i]=x;
  }
  int off=0;
  while(off<512){
   int r=aa_write(stream,buf+off*2,512-off,100000000LL);
   if(r<0){
    lock_voices();
    clear_voices_locked();
    snd.stop=1;
    if(snd.stream==stream) snd.stream=0;
    unlock_voices();
    aa_close(stream);
    return 0;
   }
   if(r>0) off+=r;
  }
 }
}
int snd_init(void){
 if(snd.initialized) return 0;
 int r=pth_mutex_init(&snd.lock,0);
 if(!r){ snd.cn=-1; snd.initialized=1; }
 return r;
}
void snd_set_pcm(const short *hit, int hitN, const short *kill, int killN){
 snd.hit=hit; snd.hitN=hitN; snd.kill=kill; snd.killN=killN;
}
void snd_add_mute(u32 lo, u32 hi){
 if(snd.muteN>=8) return;
 snd.mute[snd.muteN]=((u64)hi<<32)|lo;
 snd.muteN++;
}
void snd_add_hit_alias(u32 lo, u32 hi){
 if(snd.hit_alias_n>=4) return;
 snd.hit_alias[snd.hit_alias_n]=((u64)hi<<32)|lo;
 snd.hit_alias_n++;
}
void snd_set_orig(void *p){ snd.orig=p; }
void snd_set_client_num(int cn){
 lock_voices();
 snd.cn=cn;
 unlock_voices();
}
void snd_set_on(int v){
 lock_voices();
 snd.on=v?1:0;
 if(!snd.on) clear_voices_locked();
 unlock_voices();
}
int snd_start(void){
 lock_voices();
 int r=start_locked();
 unlock_voices();
 return r;
}
int snd_stop_cell(void){ return snd.stop; }
int snd_alias_hit_count(void){ return (int)snd.alias_hits; }
int snd_restart_count(void){ return (int)snd.restarts; }
static int local_cn_locked(void){ return snd.cn; }
int snd_client_num(void){
 lock_voices();
 int cn=local_cn_locked();
 unlock_voices();
 return cn;
}
/* Called under the queue lock with on/CN already checked. A negative write result leaves
   stop set; this is the single retry point and concurrent game threads cannot
   create two workers because the restart and timestamp stay under the lock. */
static int fire_locked(const short *pcm, int count, volatile u64 *last, u64 gap, u64 now, int alias){
 if(!now) return 0;
 if(*last && now<*last) *last=0;
 if(*last && now-*last<gap) return 0;
 if(snd.stop){
  if(start_locked()!=0) return 0;
  snd.restarts++;
 }
 *last=now;
 if(alias) snd.alias_hits++;
 enqueue_locked(pcm,count);
 return 1;
}
static void trigger_hit(void){
 if(!snd.on) return;
 lock_voices();
 if(snd.on){
  u64 now=now_ms();
  if(now) fire_locked(snd.hit,snd.hitN,&snd.last_hit,12,now,0);
 }
 unlock_voices();
}
static void trigger_alias_hit(void){
 if(!snd.on) return;
 lock_voices();
 if(snd.on && local_cn_locked()>0){
  u64 now=now_ms();
  if(now) fire_locked(snd.hit,snd.hitN,&snd.last_hit,12,now,1);
 }
 unlock_voices();
}
static void trigger_kill_cn(int attacker){
 if(!snd.on) return;
 lock_voices();
 if(snd.on){
  int cn=local_cn_locked();
  if(cn>=0 && attacker==cn){
   u64 now=now_ms();
   if(now) fire_locked(snd.kill,snd.killN,&snd.last_kill,80,now,0);
  }
 }
 unlock_voices();
}
static void trigger_damage(void *ent){
 if(!snd.on || !ent) return;
 lock_voices();
 if(snd.on){
  int cn=local_cn_locked();
  u64 now=now_ms();
  if(now && cn>=0){
   volatile void *psv=*(volatile void **)((char *)ent+0x168);
   void *ps=(void *)psv;
   if(ps && *(volatile int *)((char *)ps+0x2c0)==cn)
    fire_locked(snd.hit,snd.hitN,&snd.last_hit,12,now,0);
  }
 }
 unlock_voices();
}
void snd_hit(void){ trigger_hit(); }
void snd_kill(void){
 lock_voices();
 if(snd.on){
  u64 now=now_ms();
  if(now) fire_locked(snd.kill,snd.killN,&snd.last_kill,80,now,0);
 }
 unlock_voices();
}
static int mute_id(u64 id){
 for(int i=0;i<snd.muteN;i++) if(snd.mute[i]==id) return 1;
 return 0;
}
static int hit_alias_id(u64 id){
 for(int i=0;i<snd.hit_alias_n;i++) if(snd.hit_alias[i]==id) return 1;
 return 0;
}
int snd_alias_voice(void *alias, u64 x1){
 u64 id=0;
 if(snd.on && alias){
  u64 asset=*(volatile u64 *)((char *)alias+8);
  if(asset>0x10000){
   id=*(volatile u64 *)(asset+8);
   if(hit_alias_id(id)) trigger_alias_hit();
   if(mute_id(id)) return 0;
  }
 }
 /* Replacement is installed during boot before gameplay. A missing
    trampoline is reported by the synchronous setter; never spin here because
    Frida may stop the calling thread while completing the next replacement. */
 orig_alias_fn f=(orig_alias_fn)snd.orig;
 if(!f) return 0;
 return f(alias,x1);
}
/* Listeners read the original argument slots and never replace the engine
   entry body, so combat code and other Interceptor listeners keep running. */
void snd_damage_enter(GumInvocationContext *ic){
 void *ent=(void *)gum_invocation_context_get_nth_argument(ic,2);
 trigger_damage(ent);
}
void snd_kill2_enter(GumInvocationContext *ic){
 int attacker=(int)(gsize)gum_invocation_context_get_nth_argument(ic,1);
 trigger_kill_cn(attacker);
}
void snd_kill4_enter(GumInvocationContext *ic){
 int attacker=(int)(gsize)gum_invocation_context_get_nth_argument(ic,1);
 trigger_kill_cn(attacker);
}
