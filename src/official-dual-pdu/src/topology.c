/* A page-triggered sample, shared by all browsers. No packet hooks or events. */
#define _GNU_SOURCE
#include <arpa/inet.h>
#include <errno.h>
#include <fcntl.h>
#include <inttypes.h>
#include <json-c/json.h>
#include <libnetfilter_conntrack/libnetfilter_conntrack.h>
#include <linux/rtnetlink.h>
#include <net/if.h>
#include <stdbool.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/file.h>
#include <sys/socket.h>
#include <sys/stat.h>
#include <sys/time.h>
#include <time.h>
#include <unistd.h>

#define STATE "/tmp/nradio-pdu"
#define RUN STATE "/topology-"
enum { MAX_FLOWS=4096, MAX_CLIENTS=512, MAX_ROUTES=128 };
struct addr { unsigned char b[16]; };
struct client { struct addr ip; char mac[18]; uint64_t bytes[2][2]; };
struct session { unsigned index; struct addr v4,v6; };
struct key { struct addr src,dst; uint32_t id; uint16_t sport,dport; uint8_t proto,pad[3]; };
struct flow { struct key key; uint64_t up,down; };
struct iface_sample { unsigned index; uint64_t bytes[2]; };
struct header { int64_t ms; uint32_t count, version; struct iface_sample interfaces[2]; };
static struct client clients[MAX_CLIENTS];
static struct session pdus[2];
static struct flow prev[MAX_FLOWS],curr[MAX_FLOWS];
static struct header old;
static unsigned nclients,nflows,walked,lookups,lan;
static int rfd=-1;
static bool partial, ready;

static bool address(const char *s,struct addr *a) {
 if (!s || !*s) return false;
 if (strchr(s,':')) return inet_pton(AF_INET6,s,a->b)==1;
 a->b[10]=a->b[11]=255;
 return inet_pton(AF_INET,s,a->b+12)==1;
}
static const char *field(json_object *o,const char *k) {
 json_object *v=NULL;
 return json_object_object_get_ex(o,k,&v) && json_object_is_type(v,json_type_string) ? json_object_get_string(v) : "";
}
static int byaddr(const void *a,const void *b){return memcmp(a,b,sizeof(struct addr));}
static int bykey(const void *a,const void *b){return memcmp(a,b,sizeof(struct key));}
static bool config(const char *text) {
 json_object *o=json_tokener_parse(text),*arr=NULL;
 if (!o) return false;
 lan=if_nametoindex(field(o,"lan"));
 json_object_object_get_ex(o,"links",&arr);
 for (unsigned i=0;i<2;i++) {
  json_object *p=arr && json_object_is_type(arr,json_type_array)?json_object_array_get_idx(arr,i):NULL;
  if (!p) continue;
  pdus[i].index=if_nametoindex(field(p,"device"));
  address(field(p,"v4"),&pdus[i].v4); address(field(p,"v6"),&pdus[i].v6);
 }
 if (json_object_object_get_ex(o,"clients",&arr) && json_object_is_type(arr,json_type_object)) {
  json_object_object_foreach(arr,ip,v) {
   const char *mac=json_object_get_string(v);
   if (nclients==MAX_CLIENTS){partial=true;break;}
   struct client c={0};
   if (!mac || strlen(mac)!=17 || strspn(mac,"0123456789abcdef:")!=17 || !address(ip,&c.ip)) continue;
   memcpy(c.mac,mac,18);clients[nclients++]=c;
  }
 }
 json_object_put(o);qsort(clients,nclients,sizeof(*clients),byaddr);
 return lan!=0;
}

/* Native IPv6 often has no NAT and no mark. Ask the forwarding FIB with the
 * actual incoming LAN, source, destination and mark. Other output devices,
 * local traffic, failed lookups and ambiguous sessions stay out of the chart. */
struct route_query { struct nlmsghdr h; struct rtmsg rt; char attrs[96]; };
static void attr(struct route_query *q,int type,const void *data,size_t len) {
 struct rtattr *a=(void *)((char *)q+NLMSG_ALIGN(q->h.nlmsg_len));
 a->rta_type=type;a->rta_len=RTA_LENGTH(len);memcpy(RTA_DATA(a),data,len);
 q->h.nlmsg_len=NLMSG_ALIGN(q->h.nlmsg_len)+RTA_ALIGN(a->rta_len);
}
static int route(unsigned family,const struct key *k,uint32_t mark) {
 if (lookups>=MAX_ROUTES){partial=true;return -1;}
 if (rfd<0) return -1;
 struct route_query q={0};
 q.h.nlmsg_type=RTM_GETROUTE;q.h.nlmsg_flags=NLM_F_REQUEST;q.h.nlmsg_seq=++lookups;
 q.h.nlmsg_len=NLMSG_LENGTH(sizeof(q.rt));q.rt.rtm_family=family;
 size_t len=family==AF_INET?4:16;
 q.rt.rtm_src_len=q.rt.rtm_dst_len=len*8;
 attr(&q,RTA_SRC,k->src.b+16-len,len);attr(&q,RTA_DST,k->dst.b+16-len,len);
 attr(&q,RTA_IIF,&lan,sizeof(lan));if(mark)attr(&q,RTA_MARK,&mark,sizeof(mark));
 struct sockaddr_nl kernel={.nl_family=AF_NETLINK};
 if(sendto(rfd,&q,q.h.nlmsg_len,0,(void *)&kernel,sizeof(kernel))<0){partial=true;return -1;}
 char buf[4096];int n=recv(rfd,buf,sizeof(buf),0);
 if(n<0){close(rfd);rfd=-1;partial=true;return -1;}
 for(struct nlmsghdr *h=(void *)buf;NLMSG_OK(h,n);h=NLMSG_NEXT(h,n)){
  if(h->nlmsg_seq!=q.h.nlmsg_seq || h->nlmsg_type!=RTM_NEWROUTE)continue;
  struct rtmsg *r=NLMSG_DATA(h);if(r->rtm_type!=RTN_UNICAST)return -1;
  int left=RTM_PAYLOAD(h);
  for(struct rtattr *a=RTM_RTA(r);RTA_OK(a,left);a=RTA_NEXT(a,left)) if(a->rta_type==RTA_OIF && RTA_PAYLOAD(a)==sizeof(unsigned)){
   unsigned out;memcpy(&out,RTA_DATA(a),sizeof(out));
   if(pdus[0].index!=pdus[1].index)for(int i=0;i<2;i++)if(pdus[i].index==out)return i;
  }
 }
 return -1;
}
static bool ctaddr(struct nf_conntrack *ct,enum nf_conntrack_attr type,unsigned family,struct addr *a){
 const void *p=nfct_get_attr(ct,type);
 if(!p)return false;
 if(family==AF_INET){a->b[10]=a->b[11]=255;memcpy(a->b+12,p,4);}
 else memcpy(a->b,p,16);
 return true;
}
static int row(enum nf_conntrack_msg_type type,struct nf_conntrack *ct,void *unused){
 (void)type;(void)unused;
 if(++walked>32768){partial=true;return NFCT_CB_STOP;}
 unsigned family=nfct_get_attr_u8(ct,ATTR_ORIG_L3PROTO);
 uint8_t proto=nfct_get_attr_u8(ct,ATTR_ORIG_L4PROTO);
 if((family!=AF_INET && family!=AF_INET6) || (proto!=IPPROTO_TCP && proto!=IPPROTO_UDP))return NFCT_CB_CONTINUE;
 bool v4=family==AF_INET;
 struct flow f={0};
 if(!ctaddr(ct,v4?ATTR_ORIG_IPV4_SRC:ATTR_ORIG_IPV6_SRC,family,&f.key.src))return NFCT_CB_CONTINUE;
 struct client *client=bsearch(&f.key.src,clients,nclients,sizeof(*clients),byaddr);
 if(!client || !nfct_attr_is_set(ct,ATTR_ORIG_COUNTER_BYTES) || !nfct_attr_is_set(ct,ATTR_REPL_COUNTER_BYTES))return NFCT_CB_CONTINUE;
 struct addr rsrc={0},rdst={0};
 if(!ctaddr(ct,v4?ATTR_ORIG_IPV4_DST:ATTR_ORIG_IPV6_DST,family,&f.key.dst) ||
    !ctaddr(ct,v4?ATTR_REPL_IPV4_SRC:ATTR_REPL_IPV6_SRC,family,&rsrc) ||
    !ctaddr(ct,v4?ATTR_REPL_IPV4_DST:ATTR_REPL_IPV6_DST,family,&rdst) || byaddr(&f.key.dst,&rsrc))return NFCT_CB_CONTINUE;
 if(nflows==MAX_FLOWS){partial=true;return NFCT_CB_STOP;}
 f.key.proto=proto;f.key.id=nfct_get_attr_u32(ct,ATTR_ID);
 f.key.sport=nfct_get_attr_u16(ct,ATTR_ORIG_PORT_SRC);f.key.dport=nfct_get_attr_u16(ct,ATTR_ORIG_PORT_DST);
 f.up=nfct_get_attr_u64(ct,ATTR_ORIG_COUNTER_BYTES);f.down=nfct_get_attr_u64(ct,ATTR_REPL_COUNTER_BYTES);
 curr[nflows++]=f;
 const struct flow *p=ready?bsearch(&f.key,prev,old.count,sizeof(*prev),bykey):NULL;
 if(!p || f.up<p->up || f.down<p->down || (p->up==f.up && p->down==f.down))return NFCT_CB_CONTINUE;
 int out=-1;
 if(byaddr(&rdst,&f.key.src)){
  bool a=pdus[0].index && !byaddr(&rdst,v4?&pdus[0].v4:&pdus[0].v6);
  bool b=pdus[1].index && !byaddr(&rdst,v4?&pdus[1].v4:&pdus[1].v6);
  if(a!=b)out=b?1:0;
 }else out=route(family,&f.key,nfct_get_attr_u32(ct,ATTR_MARK));
 if(out>=0){client->bytes[out][0]+=f.up-p->up;client->bytes[out][1]+=f.down-p->down;}
 return NFCT_CB_CONTINUE;
}

static int64_t millis(void){
 struct timespec t;clock_gettime(CLOCK_MONOTONIC,&t);return (int64_t)t.tv_sec*1000+t.tv_nsec/1000000;
}
static void interface_sample(unsigned index, struct iface_sample *s) {
 char name[IF_NAMESIZE], path[128];
 if(!index || !if_indextoname(index,name))return;
 const char *files[]={"tx_bytes","rx_bytes"};
 for(unsigned d=0;d<2;d++){
  snprintf(path,sizeof(path),"/sys/class/net/%s/statistics/%s",name,files[d]);
  FILE *f=fopen(path,"r");if(!f)return;
  int rc=fscanf(f,"%" SCNu64,&s->bytes[d]);fclose(f);
  if(rc!=1)return;
 }
 s->index=index;
}
static bool collect(void){
 struct nfct_handle *h=nfct_open(CONNTRACK,0);if(!h)return false;
 rfd=socket(AF_NETLINK,SOCK_RAW|SOCK_CLOEXEC,NETLINK_ROUTE);
 struct timeval tv={.tv_usec=100000};
 if(rfd>=0)setsockopt(rfd,SOL_SOCKET,SO_RCVTIMEO,&tv,sizeof(tv));else partial=true;
 nfct_callback_register(h,NFCT_T_ALL,row,NULL);
 uint8_t family=AF_UNSPEC;int rc=nfct_query(h,NFCT_Q_DUMP,&family);
 nfct_close(h);if(rfd>=0)close(rfd);
 return rc>=0;
}
int main(int argc,char **argv){
 umask(0077);
 if(argc!=2 || (mkdir(STATE,0700)<0 && errno!=EEXIST) || chdir(STATE)<0 || access("removing",F_OK)==0)return 1;
 int lock=open(RUN "lock",O_CREAT|O_RDWR|O_CLOEXEC,0600);
 if(lock<0)return 1;
 alarm(3);
 if(flock(lock,LOCK_EX)<0)return 1;
 int64_t now=millis();
 FILE *f=fopen(RUN "snapshot","rb");
 if(f){
  if(fread(&old,sizeof(old),1,f)==1 && old.version==2 && old.count<=MAX_FLOWS && now>=old.ms && now-old.ms<=20000){
   if(now-old.ms<3500){
    json_object *cached=json_object_from_file(RUN "last.json"),*stamp=NULL;
    if(cached && json_object_object_get_ex(cached,"sample",&stamp) && json_object_get_int64(stamp)==old.ms){
     puts(json_object_to_json_string_ext(cached,JSON_C_TO_STRING_PLAIN));json_object_put(cached);fclose(f);return 0;
    }
    if(cached)json_object_put(cached);
   }
   ready=now-old.ms>=500 && fread(prev,sizeof(*prev),old.count,f)==old.count;
  }
  fclose(f);
 }
 if(!config(argv[1]))return 1;
 if(!collect())return 1;
 qsort(curr,nflows,sizeof(*curr),bykey);
 f=fopen(RUN "new","wb");if(!f)return 1;
 struct header next={.ms=now,.count=nflows,.version=2};
 for(unsigned i=0;i<2;i++)interface_sample(pdus[i].index,&next.interfaces[i]);
 bool ok=fwrite(&next,sizeof(next),1,f)==1 && fwrite(curr,sizeof(*curr),nflows,f)==nflows;
 if(fclose(f)!=0 || !ok || rename(RUN "new",RUN "snapshot")<0)return 1;
 json_object *o=json_object_new_object(),*edges=json_object_new_array();
 json_object_object_add(o,"sample",json_object_new_int64(now));
 json_object_object_add(o,"ms",json_object_new_int64(ready?now-old.ms:0));
 json_object_object_add(o,"partial",json_object_new_boolean(partial));
 /* Factory firmware exposes no per-device hardware byte reconciliation API. */
 json_object_object_add(o,"hardware_partial",json_object_new_boolean(true));
 json_object_object_add(o,"edges",edges);
 uint64_t assigned[2][2]={{0}};
 for(unsigned i=0;i<nclients;i++)for(int j=0;j<2;j++){
  const uint64_t *v=clients[i].bytes[j];if(!v[0] && !v[1])continue;
  assigned[j][0]+=v[0];assigned[j][1]+=v[1];
  json_object *e=json_object_new_array();
  json_object_array_add(e,json_object_new_string(clients[i].mac));json_object_array_add(e,json_object_new_int(j+1));
  json_object_array_add(e,json_object_new_int64(v[0]));json_object_array_add(e,json_object_new_int64(v[1]));
  json_object_array_add(edges,e);
 }
 json_object *unassigned=json_object_new_array();
 json_object_object_add(o,"unassigned",unassigned);
 for(unsigned i=0;i<2;i++){
  const struct iface_sample *a=&old.interfaces[i],*b=&next.interfaces[i];
  json_object *pair=json_object_new_array();
  for(unsigned d=0;d<2;d++){
   uint64_t delta=ready && b->index && a->index==b->index && a->bytes[d]<=b->bytes[d] ? b->bytes[d]-a->bytes[d] : 0;
   json_object_array_add(pair,json_object_new_uint64(delta>assigned[i][d]?delta-assigned[i][d]:0));
  }
  json_object_array_add(unassigned,pair);
 }
 const char *text=json_object_to_json_string_ext(o,JSON_C_TO_STRING_PLAIN);
 f=fopen(RUN "json-new","w");if(f){bool wrote=fputs(text,f)>=0;if(fclose(f)==0 && wrote)rename(RUN "json-new",RUN "last.json");}
 puts(text);json_object_put(o);return 0;
}
