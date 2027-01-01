/* Host executable test for the production BR director. The test runner transforms IMG()
 * references into a simulated image and instruments only two decision sites. No game code runs here. */
#include <gum/guminterceptor.h>
#include <glib.h>
#define MAXBOTS 128
#define NODES 60000
#define MEMSIZE 0xf000000U

extern int printf(const char *, ...);
static unsigned char g_mem[MEMSIZE];
static unsigned char g_ents[MAXBOTS][0x6d8];
static unsigned char g_ps[MAXBOTS][0x8c40];
static unsigned char g_clients[MAXBOTS][0xb380];
static unsigned char g_bot_objs[MAXBOTS][16];
static void *g_client_ptrs[MAXBOTS];
static void *g_ent_holder;
static int g_maxc;
static unsigned char g_level[0x100];
static unsigned char g_path_table[0x40];
static unsigned char g_nodes[NODES * 0xc8];
static void *g_circle_slot;
int g_now;

static long long g_decisions, g_stage_decisions, g_nearest;
static long long g_goal_calls, g_goal_ok, g_clear_calls, g_teleports, g_circle_calls;
static float g_spawns[MAXBOTS][3]; static int g_spawn_count;
static long long g_type_calls[6];
static int g_reject_type5, g_stage_goals, g_first_stage_time = -1, g_stage_start, g_reject_n; static int g_reject_times[16];
static long long g_stage_bots, g_stage_events; static long long g_stage_distinct;
static int g_goal_stamp[1024]; static int g_goal_types[1024]; static int g_goal_count;
static float g_circle_x = 15000.f, g_circle_y = 15000.f, g_circle_r = 40000.f;
static GMutex brd_mx;
static GumInvocationContext g_ctx;

void brd_sim_decision(void) { g_decisions++; }
void brd_sim_stage_decision(void) { g_stage_decisions++; }
void g_mutex_lock(GMutex *m) { (void)m; }
void g_mutex_unlock(GMutex *m) { (void)m; }
void *gum_invocation_context_get_nth_argument(GumInvocationContext *c, unsigned n) { (void)n; return c->arg; }
void **gum_invocation_context_get_listener_invocation_data(GumInvocationContext *c, unsigned size) { static void *data[8]; (void)c;(void)size; return data; }
static unsigned char *image(unsigned x) {
    switch (x) {
    case 0x2210f9c: case 0x21e9e14: case 0x407ff18: case 0x4359fd4: case 0x435a108: case 0x21ef5d8: return 0;
    default: return g_mem + x;
    }
}
static long long fake_goal(long long a,long long b,long long c,long long d,long long e,long long f,long long g);
static long long fake_clear(long long a,long long b,long long c,long long d,long long e,long long f,long long g);
static long long fake_teleport(long long a,long long b,long long c,long long d,long long e,long long f,long long g);
static long long fake_circle(long long a,long long b,long long c,long long d,long long e,long long f,long long g);
static long long fake_skill(long long a,long long b,long long c,long long d,long long e,long long f,long long g);
#define IMG(x) ((unsigned char *)((x)==0x2210f9c ? (unsigned char*)fake_goal : (x)==0x21e9e14 ? (unsigned char*)fake_clear : (x)==0x407ff18 ? (unsigned char*)fake_teleport : ((x)==0x4359fd4||(x)==0x435a108) ? (unsigned char*)fake_circle : (x)==0x21ef5d8 ? (unsigned char*)fake_skill : image((unsigned)(x))))
#include "br_director_instrumented.inc"
unsigned int config[16 + MAXBOTS * 8];
BrdState brd_st;

static int bot_id(long long p) { int i; for(i=0;i<MAXBOTS;i++) if((unsigned long long)p==(unsigned long long)g_bot_objs[i]) return i; return -1; }
static long long fake_goal(long long a,long long b,long long c,long long d,long long e,long long f,long long g) {
    int id=bot_id(a), type=(int)d; (void)c;(void)e;(void)f;(void)g;
    if(type<0||type>5) { printf("BAD_GOAL_TYPE %d\n",type); return 0; }
    g_goal_calls++; g_type_calls[type]++; if(type==5 && g_reject_type5){if(g_reject_n<16)g_reject_times[g_reject_n++]=g_now;return 0;}
    g_goal_ok++; if(g_goal_count<1024){g_goal_stamp[g_goal_count]=g_now;g_goal_types[g_goal_count]=type;g_goal_count++;}
    if(type==4) {
        float *p=(float*)(unsigned long long)b;
        if(p[0] < -50000.f) { g_stage_goals++; if(g_first_stage_time<0)g_first_stage_time=g_now-g_stage_start; if(id>=0&&id<64)g_stage_bots|=1LL<<id; g_stage_events++; }
    }
    return 1;
}
static long long fake_clear(long long a,long long b,long long c,long long d,long long e,long long f,long long g) { (void)a;(void)b;(void)c;(void)d;(void)e;(void)f;(void)g; g_clear_calls++; return 0; }
static long long fake_teleport(long long a,long long b,long long c,long long d,long long e,long long f,long long g) {
    unsigned char *ent=(unsigned char *)(unsigned long long)b; float *p=(float*)(unsigned long long)c; unsigned char *ps;
    (void)a;(void)d;(void)e;(void)f;(void)g; g_teleports++; if(!ent||!p)return 0; ps=(unsigned char*)*(unsigned long long*)(ent+0x168); if(!ps)return 0;
    *(float*)(ps+0x40)=p[0];*(float*)(ps+0x44)=p[1];*(float*)(ps+0x48)=p[2];
 {int id=*(short*)ent; if(id>=0&&id<MAXBOTS&&g_spawn_count<MAXBOTS){g_spawns[g_spawn_count][0]=p[0];g_spawns[g_spawn_count][1]=p[1];g_spawns[g_spawn_count][2]=p[2];g_spawn_count++;}} return 0;
}
static long long fake_circle(long long a,long long b,long long c,long long d,long long e,long long f,long long g) {
    float *o=(float*)(unsigned long long)d; int i; (void)a;(void)b;(void)c;(void)e;(void)f;(void)g; g_circle_calls++; if(!o)return 0;
    for(i=0;i<9;i++)o[i]=0.f; o[2]=g_circle_x;o[3]=g_circle_y;o[6]=g_circle_r;o[7]=g_circle_r; return 1;
}
static long long fake_skill(long long a,long long b,long long c,long long d,long long e,long long f,long long g) { (void)a;(void)b;(void)c;(void)d;(void)e;(void)f;(void)g; return 1; }
static void zero(void *p, unsigned long n) { memset(p,0,n); }
static void setp(unsigned off, void *p) { *(unsigned long long*)(g_mem+off)=(unsigned long long)p; }
static unsigned char *PS(int i) { return g_ps[i]; }
static float *POS(int i) { return (float*)(g_ps[i]+0x40); }

static void init_world(int n, int nodes, float circle_x, float circle_y, float radius) {
    int i,x,y,k,cols; zero(g_mem,sizeof g_mem); zero(config,sizeof config); zero(g_ents,sizeof g_ents); zero(g_ps,sizeof g_ps); zero(g_clients,sizeof g_clients); zero(g_bot_objs,sizeof g_bot_objs);
    g_now=0; g_spawn_count=0; g_decisions=g_stage_decisions=g_goal_calls=g_goal_ok=g_clear_calls=g_teleports=g_circle_calls=0; zero(g_type_calls,sizeof g_type_calls); g_reject_type5=0; g_stage_goals=0;g_first_stage_time=-1;g_stage_start=0;g_reject_n=0;g_stage_bots=0;g_stage_events=0;g_goal_count=0;
    brd_reset(); brd_set_diff(0); config[0]=1;
    g_circle_x=circle_x;g_circle_y=circle_y;g_circle_r=radius;
    setp(0x5657e08,g_level); setp(0x56579d0,&g_ent_holder); g_ent_holder=g_ents; setp(0x5657e70,g_client_ptrs); g_maxc=n; setp(0x5657ea0,&g_maxc); setp(0x5657f30,g_path_table); setp(0x56581f0,&g_circle_slot); g_circle_slot=(void*)1;
    *(int*)(g_path_table+8)=nodes; *(unsigned long long*)(g_path_table+0x10)=(unsigned long long)g_nodes; cols=nodes>=60000?200:100;
    for(k=0;k<nodes;k++){float*q=(float*)(g_nodes+k*0xc8+0x20);x=k%cols;y=k/cols;q[0]=(float)(x*300);q[1]=(float)(y*300);q[2]=10.f;}
    for(i=0;i<MAXBOTS;i++){unsigned char*e=g_ents[i],*p=PS(i),*c=g_clients[i]; g_client_ptrs[i]=c; *(unsigned long long*)g_bot_objs[i]=(unsigned long long)e;
        *(int*)(c+0xb360)=2; *(unsigned long long*)(c+0x6b0)=(unsigned long long)g_bot_objs[i];
        *(unsigned long long*)(e+0x168)=(unsigned long long)p; *(short*)e=(short)i; *(int*)(e+0x1d0)=100; *(int*)(p+0x10)=1; p[0x7bfc]=(unsigned char)(i%4);
    }
}
extern float sqrtf_test(float x);
static void tick(int advance_ms) {
    int i,j;
    if(advance_ms>0) g_now+=advance_ms; *(int*)(g_level+0x74)=g_now;
    for(i=1;i<g_maxc;i++){float *p=POS(i),*g=brd_st.brb[i].goal; if(*(int*)(g_ents[i]+0x1d0)>0 && brd_st.brb[i].mode){float dx=g[0]-p[0],dy=g[1]-p[1],d=dx*dx+dy*dy; if(d>1.f){float step=(float)advance_ms*0.025f; float m=step/sqrtf_test(d); if(m>1.f)m=1.f; p[0]+=dx*m;p[1]+=dy*m;}}}
    if((g_now&255)<advance_ms)brd_circle_tick(1);
    for(i=0;i<g_maxc;i++){g_ctx.arg=g_ents[i];brd_on_enter(&g_ctx);} brd_goals_enter(0);
    (void)j;
}
float sqrtf_test(float x){float r;if(x<=0.f)return 0.f;r=x;for(int i=0;i<12;i++)r=0.5f*(r+x/r);return r;}
static void eject(int n) {
    int i,t; float px=1000.f,py=1000.f;
    for(t=0;t<=800;t+=16){g_now=t;for(i=0;i<n;i++){*(int*)(PS(i)+0x10)=1;POS(i)[0]=px;POS(i)[1]=py;POS(i)[2]=1800.f;}px+=30.f;py+=30.f;tick(0);}
    for(i=0;i<n;i++){*(int*)(PS(i)+0x10)=0;} tick(0);
}
static void scenario_normal(int n,int seconds) {
    int i; float *p; init_world(n,10000,15000.f,15000.f,40000.f); eject(n);
    for(i=0;i<seconds*62;i++)tick(16);
    {int dep=0;for(i=0;i<n;i++)if(brd_st.brb[i].deployed&&S.spot[i][2]>0.f)dep++;printf("NORMAL n=%d sec=%d decisions=%lld stage_decisions=%lld goal_calls=%lld accepted=%lld teleports=%lld clear=%lld deployed=%d unique_drop_spots=",n,seconds,g_decisions,g_stage_decisions,g_goal_calls,g_goal_ok,g_teleports,g_clear_calls,dep);}
    {int uniq=0,a,b,found;for(a=1;a<n;a++){found=0;for(b=1;b<a;b++)if(S.spot[a][0]==S.spot[b][0]&&S.spot[a][1]==S.spot[b][1])found=1;if(!found)uniq++;}printf("%d\n",uniq);}
    printf("DROPS nused=%d first=",S.nused);for(i=1;i<n&&i<7;i++)printf("%s%.0f,%.0f/%.0f",i>1?"|":"",S.spot[i][0],S.spot[i][1],S.spot[i][2]);printf("\n"); (void)p;
}
static void scenario_gulag(int n) {
    int i,t; init_world(n,10000,15000.f,15000.f,40000.f); eject(n); for(t=0;t<3500;t+=16)tick(16);
    for(i=0;i<n;i++)*(int*)(g_ents[i]+0x1d0)=0; tick(16); tick(16);
    for(i=0;i<n;i++){float*p=POS(i);*(int*)(g_ents[i]+0x1d0)=100;*(int*)(p+0x10)=0;p[0]=-100000.f+(float)(i%8)*110.f;p[1]=-100000.f+(float)(i/8)*110.f;p[2]=20.f;p[0x7bfc]=(unsigned char)(i&1);}
    g_stage_start=g_now+16; for(t=0;t<4000;t+=16)tick(16);
    {long long b=g_stage_bots;g_stage_distinct=0;while(b){g_stage_distinct++;b&=b-1;}}
    printf("GULAG n=%d stage_decisions=%lld stage_goals=%d distinct_bots=%lld first_ms=%d total_goals=%lld clear=%lld teleports=%lld staging_left=",n,g_stage_decisions,g_stage_goals,g_stage_distinct,g_first_stage_time,g_goal_ok,g_clear_calls,g_teleports);
    {int stale=0;for(i=1;i<n;i++)if(brd_st.brb[i].mode)stale++;printf("%d\n",stale);}
    {long long goals_before=g_stage_goals;int q=0;for(i=0;i<n;i++){float*p=POS(i);p[0]=15000.f+(float)(i%10)*100.f;p[1]=15000.f+(float)(i/10)*100.f;p[2]=10.f;}for(t=0;t<3000;t+=16)tick(16);for(i=0;i<n;i++)if(brd_st.brb[i].stage_t)q++;printf("GULAG_RETURN n=%d new_staging_goals=%lld stage_state_left=%d\n",n,g_stage_goals-goals_before,q);}
}
static void scenario_duel(void) {
    init_world(6,10000,15000.f,15000.f,40000.f); eject(6);
    int id=1;
    *(int*)(g_ents[id]+0x1d0)=0; *(int*)(PS(id)+0x10)=1; tick(16);
    *(int*)(g_ents[id]+0x1d0)=100; *(int*)(PS(id)+0x10)=0;
    for(int i=0;i<6;i++) {
        POS(i)[0]=-100000.f+i*10.f; POS(i)[1]=-100000.f; POS(i)[2]=10.f;
        PS(i)[0x7bfc]=i==id||i==3 ? 1 : 2;
    }
    POS(0)[2]=190.f; PS(2)[0x8824]=1; POS(4)[0]+=600.f; POS(5)[0]+=900.f;
    tick(16); BrBot *b=&S.brb[id]; int immediate=b->stage_t!=0;
    tick(1100); int initial=b->rival, active=b->mode, issued=g_goal_calls, clears=g_clear_calls;
    POS(5)[0]=POS(id)[0]+10.f; tick(1100);
    int kept=b->rival, redundant=(int)g_goal_calls-issued+(int)g_clear_calls-clears;
    POS(4)[0]+=150.f; tick(1100); int followed=b->goal[0]==POS(4)[0];
    PS(4)[0x8824]=1; tick(1100); int swapped=b->rival;
    POS(5)[2]=-180.f; tick(1100);
    printf("DUEL immediate=%d initial=%d active=%d kept=%d redundant=%d followed=%d swapped=%d last=%d mode=%d\n",
           immediate,initial,active,kept,redundant,followed,swapped,b->rival,b->mode);
}
static void scenario_refusal(void) {
    int i,t; init_world(1,10000,15000.f,15000.f,1000.f); eject(1); POS(0)[0]=0.f;POS(0)[1]=0.f;POS(0)[2]=10.f;g_goal_count=0;g_reject_type5=1;
    for(t=0;t<13000;t+=16)tick(16);
    printf("REFUSAL type5_calls=%lld type5_times=",g_type_calls[5]); for(i=0;i<g_reject_n&&i<8;i++)printf("%s%d",i?",":"",g_reject_times[i]); printf(" mode=%d\n",brd_st.brb[0].mode);
}
static int spawn_bad(void) {
    int i,k,bad=0;
    for(i=0;i<g_spawn_count;i++){
        float*x=g_spawns[i]; int found=0;
        for(k=0;k<10000&&!found;k++){float*q=(float*)(g_nodes+k*0xc8+0x20);if(q[0]==x[0]&&q[1]==x[1]&&q[2]+40.f==x[2]&&!*(unsigned short*)(g_nodes+k*0xc8+0x38))found=1;}
        if(!found)bad++;
    }
    return bad;
}
static void scenario_spawn(void) {
    int i,k,count=0,unique=0,bad=0; float minx=3.4e38f,maxx=-3.4e38f,miny=3.4e38f,maxy=-3.4e38f;
    init_world(120,10000,15000.f,15000.f,40000.f); zero(g_nodes,NODES*0xc8);
    for(k=0;k<10000;k++){float*q=(float*)(g_nodes+k*0xc8+0x20);q[0]=(float)(k%100*300);q[1]=(float)(k/100*300);q[2]=10.f;
        if(k%11==0) *(unsigned short*)(g_nodes+k*0xc8+0x38)=1;
    }
    eject(120);
    for(i=0;i<g_spawn_count;i++){
        float*x=g_spawns[i]; int found=0; count++; if(x[0]<minx)minx=x[0];if(x[0]>maxx)maxx=x[0];if(x[1]<miny)miny=x[1];if(x[1]>maxy)maxy=x[1];
        for(k=0;k<10000&&!found;k++){float*q=(float*)(g_nodes+k*0xc8+0x20);if(q[0]==x[0]&&q[1]==x[1]&&q[2]+40.f==x[2]&&!*(unsigned short*)(g_nodes+k*0xc8+0x38))found=1;}
        if(!found)bad++;
        for(k=0;k<i;k++)if(g_spawns[k][0]==x[0]&&g_spawns[k][1]==x[1])break; if(k==i)unique++;
    }
    printf("SPAWN count=%d unique=%d bad=%d spread_x=%.0f spread_y=%.0f used=%d\n",count,unique,bad,maxx-minx,maxy-miny,S.nused);
}
static void scenario_regroup(void) {
    int k;
    init_world(16,10000,15000.f,15000.f,40000.f); zero(g_nodes,NODES*0xc8);
    for(k=0;k<10000;k++){float*q=(float*)(g_nodes+k*0xc8+0x20);q[0]=(float)(k%100*300);q[1]=(float)(k/100*300);q[2]=10.f;
        if(k%11==0) *(unsigned short*)(g_nodes+k*0xc8+0x38)=1;
    }
    *(int*)(g_clients[15]+0xb360)=0; *(unsigned long long*)(g_clients[15]+0x6b0)=0;
    eject(16);
    printf("REGROUP count=%d bad=%d used=%d\n",g_spawn_count,spawn_bad(),S.nused);
}
static void scenario_table_snapshot(void) {
    int i,found,stale,ok,again,bad,duplicate; u64 a=(u64)g_nodes; int n,index=-1,offmap; float out[3],p[2]={5.f,5.f};
    init_world(2,100,15000.f,15000.f,40000.f); zero(g_nodes,NODES*0xc8);
    for(i=0;i<4;i++){float*x=(float*)(g_nodes+i*0xc8+0x20);x[2]=10.f;}
    *(unsigned short*)(g_nodes+0x38)=1; *(float*)(g_nodes+0x20)=1.f; *(float*)(g_nodes+0x24)=1.f;
    *(float*)(g_nodes+0xc8+0x20)=5.f; *(float*)(g_nodes+0xc8+0x24)=5.f;
    *(float*)(g_nodes+2*0xc8+0x20)=5.f; *(float*)(g_nodes+2*0xc8+0x24)=5.f;
    *(float*)(g_nodes+3*0xc8+0x20)=100.f; *(float*)(g_nodes+3*0xc8+0x24)=10.f;
    found=brd_spawn_nearest2d(p,&a,&n,&index,&offmap);
    *(int*)(g_path_table+8)=99;
    stale=brd_spawn_reserve_snapshot(0,a,n,index,out); *(int*)(g_path_table+8)=n;
    ok=brd_spawn_reserve_snapshot(0,a,n,index,out);
    again=brd_spawn_reserve_snapshot(1,a,n,index,out);
    bad=brd_spawn_reserve_snapshot(1,a,n,n,out);
    for(i=0;i<3;i++){float*x=(float*)(g_nodes+i*0xc8+0x20);x[0]=1000.f;x[1]=1000.f;x[2]=10.f;}
    *(float*)(g_nodes+2*0xc8+0x20)=1100.f;
    duplicate=brd_pick_near(1,(float*)(g_nodes+0x20),out);
    printf("TABLE found=%d index=%d stale=%d ok=%d again=%d bad=%d used=%d duplicate=%d near_x=%.0f\n",found,index,stale,ok,again,bad,S.nused,duplicate,out[0]);
}
static void scenario_jump(void) {
    float q[3];
    init_world(2,10000,15000.f,15000.f,40000.f);
    *(int*)(g_clients[1]+0xb360)=0; *(unsigned long long*)(g_clients[1]+0x6b0)=0;
    *(unsigned short*)(g_nodes+9999*0xc8+0x38)=0;
    brd_spawn_reserve_snapshot(0,(u64)g_nodes,10000,9999,q);
    POS(1)[0]=80000.f; POS(1)[1]=80000.f; POS(1)[2]=1000.f;
    tick(16); *(int*)(PS(1)+0x10)=0; tick(16);
    printf("JUMP teleports=%d x=%.0f z=%.0f used=%d owner=%d guest=%d\n",g_spawn_count,POS(1)[0],POS(1)[2],S.nused,S.drop_node[0],S.drop_node[1]);
}
static void scenario_revive(void) {
    int before,death,exit;
    init_world(4,10000,15000.f,15000.f,40000.f); eject(4); before=S.nused;
    *(int*)(g_ents[0]+0x1d0)=0; tick(0); death=S.nused;
    *(int*)(PS(1)+0x10)=1; tick(0); *(int*)(PS(1)+0x10)=0; tick(0); exit=S.nused;
    printf("REVIVE before=%d death=%d exit=%d drop0=%d drop1=%d spot1=%d\n",before,death,exit,S.drop_node[0],S.drop_node[1],(int)S.spot[1][0]+(int)S.spot[1][1]+(int)S.spot[1][2]);
}
static void scenario_regroup_limit(void) {
    int i,t;
    init_world(16,1000,15000.f,15000.f,40000.f); zero(g_nodes,NODES*0xc8);
    for(i=0;i<1000;i++){float*q=(float*)(g_nodes+i*0xc8+0x20);q[0]=50000.f+(float)(i%100*300);q[1]=(float)(i/100*300);q[2]=10.f;}
    *(float*)(g_nodes+0x20)=1000.f; *(float*)(g_nodes+0x24)=1000.f;
    *(int*)(g_clients[15]+0xb360)=0; *(unsigned long long*)(g_clients[15]+0x6b0)=0;
    for(t=0;t<=800;t+=16){g_now=t;for(i=0;i<16;i++){*(int*)(PS(i)+0x10)=1;POS(i)[0]=2000.f+30.f*(float)t;POS(i)[1]=2000.f;POS(i)[2]=1800.f;}tick(0);}
    for(i=0;i<16;i++)*(int*)(PS(i)+0x10)=0;
    POS(15)[0]=1000.f; POS(15)[1]=1000.f; POS(15)[2]=10.f;
    tick(0);
    printf("LIMIT teleports=%d used=%d\n",g_spawn_count,S.nused);
}
static void scenario_large(void) {
    int i,dep=0,uniq=0,a,b,found; init_world(120,60000,15000.f,15000.f,40000.f); g_nearest=0; eject(120); printf("DROP_COST scans=%lld\n",g_nearest); for(i=0;i<45*62;i++)tick(16);
    for(i=0;i<120;i++)if(brd_st.brb[i].deployed&&S.spot[i][2]>0.f)dep++;
    for(a=1;a<120;a++){found=0;for(b=1;b<a;b++)if(S.spot[a][0]==S.spot[b][0]&&S.spot[a][1]==S.spot[b][1])found=1;if(!found)uniq++;}
    printf("LARGE nodes=60000 deployed=%d unique_drop_spots=%d decisions=%lld goal_calls=%lld accepted=%lld\n",dep,uniq,g_decisions,g_goal_calls,g_goal_ok);
}
static void scenario_late_nodes(void) {
    int i;
    init_world(8,10000,15000.f,15000.f,40000.f);
    zero(g_nodes,10000*0xc8);
    eject(8);
    printf("LATE initial=%lld ",g_teleports);
    for(i=0;i<10000;i++){float *q=(float*)(g_nodes+i*0xc8+0x20);q[0]=(float)(i%100*300);q[1]=(float)(i/100*300);q[2]=10.f;}
    for(i=0;i<30;i++)tick(16);
    printf("recovered=%lld ",g_teleports);
    S.dd_n[0]=1;S.dd_t[0]=42;S.dqn=1;S.gqn=1;
    brd_reset();
    printf("residual=%d\n",S.dd_n[0]+S.dd_t[0]+S.dqn+S.gqn+S.nused+S.drop_count);
}
static int verify_event_ring(void) {
    int row[40*10+1], i, j;
    brd_reset();
    row[400] = 0x1234;
    if (brd_drain(row,40) || brd_drain(row,0)) return 1;
    for (i=0;i<120;i++) evt(1,i,0,0,0,0,0,0,0);
    for (i=0;i<3;i++) {
        if (brd_drain(row,40)!=40) return 2;
        for(j=0;j<40;j++) if(row[j*10+1]!=i*40+j) return 3;
    }
    for (i=0;i<42;i++) evt(2,i,0,0,0,0,0,0,0);
    if (brd_drain(row,40)!=40 || row[400]!=0x1234) return 4;
    for(j=0;j<40;j++) if(row[j*10+1]!=j) return 5;
    if(brd_pop(row)!=1 || row[1]!=40 || brd_drain(row,40)!=1 || row[1]!=41) return 6;
    init_world(128,10000,15000.f,15000.f,40000.f);
    config[16+120*8]=0xcafe;
    eject(128);
    if (brd_maxc()!=120 || config[16+120*8]!=0xcafe) return 7;
    return 0;
}
int main(void){scenario_normal(16,45);scenario_normal(120,45);scenario_spawn();scenario_regroup();scenario_table_snapshot();scenario_jump();scenario_revive();scenario_regroup_limit();scenario_large();scenario_gulag(32);scenario_duel();scenario_refusal();scenario_late_nodes();scenario_normal(96,45);return verify_event_ring();}
