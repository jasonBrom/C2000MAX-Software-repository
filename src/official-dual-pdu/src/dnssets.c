/* Stock dnsmasq owns suffix sets. Observe only the router's outgoing LAN DNS
 * replies for operators that dnsmasq 2.85 does not implement. */
#define _DEFAULT_SOURCE
#include <arpa/inet.h>
#include <arpa/nameser.h>
#include <ctype.h>
#include <errno.h>
#include <libmnl/libmnl.h>
#include <linux/netfilter/nfnetlink.h>
#include <linux/netfilter/ipset/ip_set.h>
#include <netinet/in.h>
#include <pcap/pcap.h>
#include <poll.h>
#include <resolv.h>
#include <time.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <strings.h>
#include <unistd.h>

enum match { EXACT, CONTAINS, GLOB, SEEN, SUFFIX };
struct pattern { enum match op; char value[254],s4[32],s6[32]; };
static struct pattern *patterns;
static size_t count;
static struct mnl_socket *sets;
static int glob(const char *pat,const char *s) {
    const char *star=NULL,*resume=NULL;
    while (*s) {
        if (*pat=='*') {star=++pat;resume=s;continue;}
        if ((*pat=='?' && *s!='.') || (*pat && *pat==*s)) {
            if (*s=='.') star=NULL;
            pat++;s++;continue;
        }
        if (star && *resume && *resume!='.') {s=++resume;pat=star;continue;}
        return 0;
    }
    while (*pat=='*') pat++;
    return !*pat;
}
static void insert(const char *set,const unsigned char *addr,int v6,unsigned ttl) {
    char buf[256];
    struct nlmsghdr *msg=mnl_nlmsg_put_header(buf);
    msg->nlmsg_type=(NFNL_SUBSYS_IPSET<<8)|IPSET_CMD_ADD;
    msg->nlmsg_flags=NLM_F_REQUEST;
    struct nfgenmsg *hdr=mnl_nlmsg_put_extra_header(msg,sizeof *hdr);
    hdr->nfgen_family=v6?AF_INET6:AF_INET;
    mnl_attr_put_u8(msg,IPSET_ATTR_PROTOCOL,IPSET_PROTOCOL);
    mnl_attr_put_strz(msg,IPSET_ATTR_SETNAME,set);
    struct nlattr *data=mnl_attr_nest_start(msg,IPSET_ATTR_DATA);
    struct nlattr *ip=mnl_attr_nest_start(msg,IPSET_ATTR_IP);
    mnl_attr_put(msg,(v6?IPSET_ATTR_IPADDR_IPV6:IPSET_ATTR_IPADDR_IPV4)|NLA_F_NET_BYTEORDER,v6?16:4,addr);
    mnl_attr_nest_end(msg,ip);
    mnl_attr_put_u32(msg,IPSET_ATTR_TIMEOUT|NLA_F_NET_BYTEORDER,htonl(ttl));
    mnl_attr_nest_end(msg,data);
    if (mnl_socket_sendto(sets,msg,msg->nlmsg_len)<0 && errno!=ENOBUFS) perror("ipset");
}
static void response(const uint8_t *data,size_t size) {
    ns_msg msg;ns_rr question,rr;
    if (size<12 || ns_initparse(data,(int)size,&msg)<0 || !ns_msg_getflag(msg,ns_f_qr)
        || ns_msg_getflag(msg,ns_f_tc) || ns_msg_getflag(msg,ns_f_rcode)
        || ns_msg_count(msg,ns_s_qd)!=1 || ns_parserr(&msg,ns_s_qd,0,&question)<0
        || ns_rr_class(question)!=ns_c_in) return;
    char query[NS_MAXDNAME];snprintf(query,sizeof query,"%s",ns_rr_name(question));
    for (char *c=query;*c;c++) *c=tolower((unsigned char)*c);
    int n=ns_msg_count(msg,ns_s_an);
    if (!n || n>192) return;
    /* Follow only CNAMEs reached from the question, never unrelated additional records. */
    char owner[NS_MAXDNAME];strcpy(owner,query);
    unsigned ttl=3600;
    for (int hop=0;hop<12;hop++) {
        int moved=0;
        for (int i=0;i<n;i++) {
            if (ns_parserr(&msg,ns_s_an,i,&rr)<0) return;
            if (ns_rr_class(rr)==ns_c_in && ns_rr_type(rr)==ns_t_cname && !strcasecmp(ns_rr_name(rr),owner)) {
                if (ns_name_uncompress(data,data+size,ns_rr_rdata(rr),owner,sizeof owner)<0) return;
                if (ns_rr_ttl(rr)<ttl) ttl=ns_rr_ttl(rr);
                moved=1;break;
            }
        }
        if (!moved) break;
    }
    unsigned char matched[384];
    for (size_t k=0;k<count;k++) {
        const struct pattern *p=&patterns[k];
        size_t n=strlen(query),m=strlen(p->value);
        switch(p->op) {
        case SEEN: matched[k]=1;break;
        case SUFFIX: matched[k]=n>=m && !strcmp(query+n-m,p->value) && (n==m || query[n-m-1]=='.');break;
        case EXACT: matched[k]=!strcmp(p->value,query);break;
        case CONTAINS: matched[k]=strstr(query,p->value)!=NULL;break;
        default: matched[k]=glob(p->value,query);break;
        }
    }
    for (int i=0;i<n;i++) {
        if (ns_parserr(&msg,ns_s_an,i,&rr)<0) return;
        int v6=ns_rr_type(rr)==ns_t_aaaa;
        if ((!v6 && ns_rr_type(rr)!=ns_t_a) || ns_rr_rdlen(rr)!=(v6?16:4) || ns_rr_class(rr)!=ns_c_in || strcasecmp(ns_rr_name(rr),owner)) continue;
        unsigned life=ns_rr_ttl(rr)<ttl?ns_rr_ttl(rr):ttl;
        for (size_t k=0;k<count;k++) if (matched[k]) insert(v6?patterns[k].s6:patterns[k].s4,ns_rr_rdata(rr),v6,life?life:1);
    }
}
static unsigned u16(const uint8_t *p) {return (unsigned)p[0]*256+p[1];}
static uint32_t u32(const uint8_t *p) {return ((uint32_t)u16(p)<<16)|u16(p+2);}
struct stream {
    unsigned char endpoints[32];unsigned port;uint32_t next;size_t used;time_t time;
    uint8_t *bytes;
};
static struct stream streams[8];
static void tcp(const uint8_t *addr,size_t addrlen,const uint8_t *p,size_t len,time_t now) {
    if (len<20) return;
    size_t h=(p[12]>>4)*4;if(h<20 || h>len)return;
    unsigned char key[32]={0};memcpy(key,addr,addrlen);
    unsigned port=u16(p+2);uint32_t seq=u32(p+4);
    struct stream *s=NULL,*oldest=&streams[0];
    for (size_t i=0;i<8;i++) {
        if (streams[i].port==port && !memcmp(streams[i].endpoints,key,32)) s=&streams[i];
        if (streams[i].time<oldest->time) oldest=&streams[i];
    }
    if (p[13]&2) {
        if (!s) s=oldest;
        memcpy(s->endpoints,key,32);s->port=port;s->used=0;s->next=++seq;s->time=now;
    }
    if (!s) return;
    if (p[13]&4) {s->port=0;s->time=0;return;}
    p+=h;len-=h;
    int32_t gap=(int32_t)(seq-s->next);
    if (gap>0) {s->port=0;s->time=0;return;}
    if (gap<0) {uint32_t skip=s->next-seq;if(skip>=len)return;p+=skip;len-=skip;}
    if (!len) return;
    if (!s->bytes) s->bytes=malloc(65537);
    if (!s->bytes) return;
    s->time=now;s->next+=(uint32_t)len;
    while (len) {
        size_t take=65537-s->used;if(take>len)take=len;
        memcpy(s->bytes+s->used,p,take);s->used+=take;p+=take;len-=take;
        size_t off=0;
        while (s->used-off>=2) {
            size_t frame=u16(s->bytes+off)+2;
            if (frame>s->used-off) break;
            response(s->bytes+off+2,frame-2);off+=frame;
        }
        if(off){s->used-=off;memmove(s->bytes,s->bytes+off,s->used);}
    }
}
static void packet(u_char *unused,const struct pcap_pkthdr *hdr,const u_char *p) {
    (void)unused;
    size_t n=hdr->caplen;
    if (n<14) return;
    unsigned ether=u16(p+12);p+=14;n-=14;
    size_t skip,bytes,addrlen;const uint8_t *addr;int proto;
    if (ether==0x0800 && n>=20) {
        skip=(p[0]&15)*4;bytes=u16(p+2);addr=p+12;addrlen=8;proto=p[9];
        if(skip<20 || (u16(p+6)&0x3fff))return;
    } else if(ether==0x86dd && n>=40) {
        skip=40;bytes=40+u16(p+4);addr=p+8;addrlen=32;proto=p[6];
    } else return;
    if (bytes>n || skip+8>bytes) return;
    p+=skip;n=bytes-skip;
    if (u16(p)!=53) return;
    if (proto==IPPROTO_UDP) {size_t len=u16(p+4);if (len>=8 && len<=n) response(p+8,len-8);}
    if (proto==IPPROTO_TCP) tcp(addr,addrlen,p,n,hdr->ts.tv_sec);
}
struct query { char name[254]; unsigned type; int done; };
static int64_t milliseconds(void) {
    struct timespec t;clock_gettime(CLOCK_MONOTONIC,&t);return (int64_t)t.tv_sec*1000+t.tv_nsec/1000000;
}
/* A bounded, one-shot lookup through the stock LAN resolver. This also seeds
 * exact-name sets whose normal observer sees only replies sent to clients. */
static int seed(const char *path) {
    FILE *f=fopen(path,"r");if(!f)return 1;
    struct query *q=calloc(768,sizeof *q);if(!q){fclose(f);return 1;}
    size_t n=0;
    char name[254];
    while(n<768 && fscanf(f,"%253s",name)==1) {
        strcpy(q[n].name,name);q[n++].type=ns_t_a;
        strcpy(q[n].name,name);q[n++].type=ns_t_aaaa;
    }
    fclose(f);
    int fd=socket(AF_INET,SOCK_DGRAM|SOCK_NONBLOCK,0);
    struct sockaddr_in local={.sin_family=AF_INET,.sin_port=htons(53),.sin_addr={.s_addr=htonl(INADDR_LOOPBACK)}};
    if(fd<0 || connect(fd,(void*)&local,sizeof local)<0){free(q);if(fd>=0)close(fd);return 1;}
    unsigned char packet[4096];
    int64_t deadline=milliseconds()+1600, retry=milliseconds()+350;
    size_t next=0,done=0;
    while(done<n && milliseconds()<deadline) {
        for (size_t limit=next+16;next<n && next<limit;next++) {
            if(q[next].done)continue;
            int len=res_mkquery(ns_o_query,q[next].name,ns_c_in,q[next].type,NULL,0,NULL,packet,sizeof packet);
            if(len<=0){q[next].done=1;done++;continue;}
            packet[0]=(unsigned char)(next>>8);packet[1]=(unsigned char)next;
            send(fd,packet,(size_t)len,0);
        }
        struct pollfd p={.fd=fd,.events=POLLIN};
        if(poll(&p,1,25)>0) {
            ssize_t len;
            while((len=recv(fd,packet,sizeof packet,0))>=12) {
                size_t id=u16(packet);ns_msg msg;ns_rr question;
                if(id>=n || q[id].done || ns_initparse(packet,(int)len,&msg)<0 || !ns_msg_getflag(msg,ns_f_qr)
                   || ns_msg_count(msg,ns_s_qd)!=1 || ns_parserr(&msg,ns_s_qd,0,&question)<0
                   || (unsigned)ns_rr_type(question)!=q[id].type || strcasecmp(ns_rr_name(question),q[id].name))continue;
                response(packet,(size_t)len);q[id].done=1;done++;
            }
        }
        if(next==n && milliseconds()>=retry){next=0;retry=deadline;}
    }
    close(fd);free(q);return 0;
}
int main(int argc,char **argv) {
    int seeding=argc==4 && !strcmp(argv[1],"seed");
    if (argc!=3 && !seeding) return 2;
    FILE *f=fopen(argv[seeding?2:1],"r");if(!f)return 1;
    char op[10];struct pattern pattern;
    while(fscanf(f,"%9s %253s %31s %31s",op,pattern.value,pattern.s4,pattern.s6)==4) {
        if(count==384)return 1;
        pattern.op=!strcmp(op,"suffix")?SUFFIX:!strcmp(op,"eq")?EXACT:!strcmp(op,"glob")?GLOB:!strcmp(op,"contains")?CONTAINS:SEEN;
        struct pattern *more=realloc(patterns,(count+1)*sizeof pattern);if(!more)return 1;
        patterns=more;patterns[count++]=pattern;
    }
    fclose(f);if(!count)return 0;
    sets=mnl_socket_open(NETLINK_NETFILTER);
    if (!sets || mnl_socket_bind(sets,0,MNL_SOCKET_AUTOPID)<0)return 1;
    if(seeding)return seed(argv[3]);
    char err[PCAP_ERRBUF_SIZE],mac[18],filter[100];struct bpf_program bpf;
    f=fopen("/sys/class/net/br-lan/address","r");if(!f)return 1;
    int read=fscanf(f,"%17[0-9a-fA-F:]",mac);fclose(f);if(read!=1)return 1;
    snprintf(filter,sizeof filter,"ether src %s and (udp src port 53 or tcp src port 53)",mac);
    pcap_t *pc=pcap_create("br-lan",err);
    if (!pc || pcap_set_snaplen(pc,65535) || pcap_set_immediate_mode(pc,1) || pcap_set_buffer_size(pc,131072) ||
        pcap_activate(pc)<0 || pcap_datalink(pc)!=DLT_EN10MB || pcap_compile(pc,&bpf,filter,1,PCAP_NETMASK_UNKNOWN)<0 ||
        pcap_setfilter(pc,&bpf)<0 || pcap_setdirection(pc,PCAP_D_OUT)<0) return 1;
    pcap_freecode(&bpf);
    f=fopen(argv[2],"w");if(!f)return 1;
    fprintf(f,"%ld\n",(long)getpid());fclose(f);
    return pcap_loop(pc,-1,packet,NULL)<0;
}
