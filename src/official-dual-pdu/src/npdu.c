/* NR 2.3.9: compile kernel rules only on configuration changes. */
#define _GNU_SOURCE
#include <arpa/inet.h>
#include <ctype.h>
#include <dirent.h>
#include <errno.h>
#include <limits.h>
#include <net/if.h>
#include <stdint.h>
#include <inttypes.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

#define LIMIT 96
#define MASK "0x30000000"
#define MARK1 "0x10000000/" MASK
#define MARK2 "0x20000000/" MASK
struct rule { char kind[16], value[254], transport[4], ports[64]; int pdu, family,source; struct expr *expr; };
struct policy { struct rule rules[LIMIT]; int count, priority, enabled; };

static int domain(const char *s) {
    size_t n = strlen(s), label = 0;
    if (!n || n > 253 || !strchr(s,'.')) return 0;
    for (size_t i=0; i<n; i++) {
        unsigned char c=s[i];
        if (c=='.') {
            if (!label || s[i-1]=='-') return 0;
            label=0;
        } else {
            if (!(isalnum(c) || c=='-') || (!label && c=='-') || ++label>63) return 0;
        }
    }
    return label && s[n-1]!='-';
}
static int address(const char *s, int network) {
    char a[254]; unsigned char ip[16];
    if (strlen(s)>=sizeof a) return 0;
    strcpy(a,s);
    char *prefix=strchr(a,'/');
    if (prefix) *prefix++=0;
    int family=inet_pton(AF_INET,a,ip)==1 ? 4 : inet_pton(AF_INET6,a,ip)==1 ? 6 : 0;
    if (!family || !prefix) return family;
    if (!network || !*prefix || strspn(prefix,"0123456789")!=strlen(prefix) || strlen(prefix)>3) return 0;
    return atoi(prefix)<=(family==4?32:128) ? family : 0;
}
#include "expression.h"
static int valid(struct rule *r) {
    char *s=r->value;
    if (!strcmp(r->kind,"protect") || !strcmp(r->kind,"device")) {
        if ((!strcmp(r->kind,"protect") && r->pdu!=1) || strlen(s)!=17) return 0;
        for (int i=0;i<17;i++)
            if (i%3==2 ? s[i]!=':' : !isxdigit((unsigned char)s[i])) return 0;
        return 1;
    }
    if (!strcmp(r->kind,"cidr")) return (r->family=address(s,1))!=0;
    if (!strcmp(r->kind,"domain")) return domain(s);
    if (!strcmp(r->kind,"group"))
        return !strcmp(s,"CN") || !strcmp(s,"HK") || !strcmp(s,"TW") || !strcmp(s,"JP") || !strcmp(s,"AS13335");
    if (!strcmp(r->kind,"tcp") || !strcmp(r->kind,"udp"))
        return *s && strlen(s)<=5 && strspn(s,"0123456789")==strlen(s) && atoi(s)>0 && atoi(s)<=65535;
    return 0;
}
static int ports(struct rule *r, char *input) {
    char *colon=strchr(input,':');
    if (!colon) return 0;
    *colon++=0;
    if (strcmp(input,"tcp") && strcmp(input,"udp")) return 0;
    if (strcmp(r->kind,"cidr") && strcmp(r->kind,"domain") && strcmp(r->kind,"group")) return 0;
    if (!*colon || strlen(colon)>=sizeof r->ports) return 0;
    strcpy(r->transport,input); strcpy(r->ports,colon);
    unsigned count=0;
    while (colon) {
        char *item=strsep(&colon,",");
        if (!*item || strlen(item)>5 || strspn(item,"0123456789")!=strlen(item) ||
            atoi(item)<1 || atoi(item)>65535 || ++count>15) return 0;
    }
    return 1;
}
static int parse(FILE *f, struct policy *p) {
    char line[1080], extra; int lineno=0;
    while (fgets(line,sizeof line,f)) {
        char key[16], value[254], num[8], qualifier[72];
        lineno++;
        if (!strchr(line,'\n') && !feof(f)) goto invalid;
        if (strspn(line," \t\r\n")==strlen(line)) continue;
        int offset=0;
        if (sscanf(line,"%15s %7s %n",key,num,&offset)==2 && !strcmp(key,"expr")) {
            if ((strcmp(num,"1") && strcmp(num,"2")) || p->count==LIMIT) goto invalid;
            struct rule *r=&p->rules[p->count++];
            line[strcspn(line,"\r\n")]=0;
            const char *error=NULL;
            r->expr=compile_expr(line+offset,&error);
            if (!r->expr || !prepare_expr(r->expr,0)) {
                fprintf(stderr,"第 %d 行：%s\n",lineno,error?error:"匹配集合数量超过上限");return 1;
            }
            r->pdu=num[0]-'0';strcpy(r->kind,"expr");continue;
        }
        int parts=sscanf(line,"%15s %7s %253s %71s %c",key,num,value,qualifier,&extra);
        if ((parts!=3 && parts!=4) || strlen(num)!=1 || !strchr("012",num[0])) goto invalid;
        if (!strcmp(key,"priority")) {
            if (parts==3 && !strcmp(value,"-") && num[0]!='2' && lineno==1) {p->enabled=num[0]=='1'; continue;}
            goto invalid;
        }
        if (p->count==LIMIT || num[0]=='0') goto invalid;
        struct rule *r=&p->rules[p->count++];
        strcpy(r->kind,key); strcpy(r->value,value); r->pdu=num[0]-'0';
        if (!valid(r) || (parts==4 && !ports(r,qualifier))) goto invalid;
        if (!strcmp(key,"domain") || !strcmp(key,"group")) {
            r->source=add_source(!strcmp(key,"domain")?SUFFIX:GROUP,value);
            if (r->source<0) goto invalid;
        }
        if (!strcmp(key,"protect")) p->priority++;
    }
    return ferror(f) ? 1 : 0;
invalid:
    fprintf(stderr,"规则第 %d 行格式无效或超过 %d 条。\n",lineno,LIMIT); return 1;
}
static const char *mark(int pdu) { return pdu==1?MARK1:MARK2; }
static void emit(const struct policy *p,int family) {
    puts("*mangle\n:NPDU_POLICY - [0:0]\n:NPDU_PICK - [0:0]\n:NPDU_ONE - [0:0]\n:NPDU_TWO - [0:0]");
    puts("-F NPDU_POLICY\n-F NPDU_PICK\n-F NPDU_ONE\n-F NPDU_TWO");
    for (int i=0;i<p->count;i++) if (p->rules[i].expr) declare_expr(p->rules[i].expr,i);
    const char *exclude4[]={"0.0.0.0/8","10.0.0.0/8","100.64.0.0/10","127.0.0.0/8","169.254.0.0/16","172.16.0.0/12","192.168.0.0/16","224.0.0.0/4","240.0.0.0/4",NULL};
    if (family==4) {
        for (int i=0;exclude4[i];i++) printf("-A NPDU_POLICY -d %s -j RETURN\n",exclude4[i]);
    } else puts("-A NPDU_POLICY ! -d 2000::/3 -j RETURN");
    puts("-A NPDU_POLICY -m addrtype --dst-type LOCAL -j RETURN");
    puts("-A NPDU_POLICY -m conntrack --ctstate DNAT -j RETURN");
    puts("-A NPDU_POLICY -m connmark --mark 0/" MASK " -j NPDU_PICK");
    puts("-A NPDU_POLICY -j CONNMARK --restore-mark --nfmask " MASK " --ctmask " MASK);
    printf("-A NPDU_ONE -j CONNMARK --set-xmark %s\n-A NPDU_TWO -j CONNMARK --set-xmark %s\n",mark(1),mark(2));
    for (int stage=0;stage<3;stage++) for (int i=0;i<p->count;i++) {
        const struct rule *r=&p->rules[i];
        int protected=!strcmp(r->kind,"protect"), device=!strcmp(r->kind,"device");
        if (stage!=(protected?0:device?1:2) || (protected && !p->enabled) || (r->family && r->family!=family)) continue;
        if (r->expr) {
            printf("-A NPDU_PICK -j NPDU_X%d_%d\n",i,first_leaf(r->expr));
            printf("-A NPDU_PICK -m connmark ! --mark 0/" MASK " -j RETURN\n");
            emit_expr(r->expr,family,i,r->pdu==1?-2:-3,-1,0);continue;
        }
        printf("-A NPDU_PICK ");
        if (protected || device) printf("-m mac --mac-source %s",r->value);
        else if (!strcmp(r->kind,"cidr")) printf("-d %s",r->value);
        else if (!strcmp(r->kind,"domain") || !strcmp(r->kind,"group")) {
            printf("-m set --match-set %s dst",sources[r->source].set[family==6]);
        }
        else printf("-p %s --dport %s",r->kind,r->value);
        if (*r->transport) printf(" -p %s -m multiport --dports %s",r->transport,r->ports);
        if (!protected && !device) printf(" -m comment --comment npdu_rule_%d",i);
        printf(" -g NPDU_%s\n",r->pdu==1?"ONE":"TWO");
    }
    printf("-A NPDU_PICK -g NPDU_%s\nCOMMIT\n",p->enabled && p->priority?"TWO":"ONE");
}
static int readval(const char *file,char *buf,size_t size) {
    FILE *f=fopen(file,"r"); if (!f) return 0;
    int ok=fgets(buf,size,f)!=NULL; fclose(f); buf[strcspn(buf,"\r\n")]=0; return ok;
}
static int interfaces(void) {
    DIR *dir=opendir("/sys/class/net"); if (!dir) return 1;
    char device[2][IF_NAMESIZE]={{0}}, parent[2][PATH_MAX]={{0}};
    struct dirent *de; int bad=0;
    while ((de=readdir(dir))) {
        char path[512],real[PATH_MAX],model[64]="",number[16]="";
        const char *name=de->d_name; size_t len=strlen(name);
        if (!len || len>=IF_NAMESIZE || strspn(name,"abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789_-")!=len) continue;
        snprintf(path,sizeof path,"/sys/class/net/%s/device/driver",name);
        if (!realpath(path,real) || strcmp(strrchr(real,'/')+1,"cdc_ncm")) continue;
        snprintf(path,sizeof path,"/sys/class/net/%s/device/../idVendor",name);
        if (!readval(path,model,sizeof model) || strcmp(model,"3466")) continue;
        snprintf(path,sizeof path,"/sys/class/net/%s/device/../idProduct",name);
        if (!readval(path,model,sizeof model) || strcmp(model,"3301")) continue;
        snprintf(path,sizeof path,"/sys/class/net/%s/device/bInterfaceNumber",name);
        if (!readval(path,number,sizeof number)) continue;
        int idx=!strcmp(number,"00")?0:!strcmp(number,"02")?1:-1;
        if (idx<0) continue;
        snprintf(path,sizeof path,"/sys/class/net/%s/device/..",name);
        if (*device[idx] || !realpath(path,parent[idx])) {bad=1;break;}
        strcpy(device[idx],name);
    }
    closedir(dir);
    if (bad || !*device[0]) return 1;
    if (*device[1] && strcmp(parent[0],parent[1])) return 1;
    printf("%s %s\n",device[0],device[1]); return 0;
}
int main(int argc,char **argv) {
    if (argc==2 && !strcmp(argv[1],"interfaces")) return interfaces();
    if (argc==3 && !strcmp(argv[1],"ip4")) return address(argv[2],0)!=4;
    if (argc==3 && !strcmp(argv[1],"ip6")) return address(argv[2],0)!=6;
    if (argc!=3) return 2;
    FILE *f=!strcmp(argv[2],"-")?stdin:fopen(argv[2],"r"); if (!f) {perror("读取规则");return 1;}
    struct policy p={0}; int err=parse(f,&p); fclose(f);
    if (err || !strcmp(argv[1],"check")) return err;
    if (!strcmp(argv[1],"v4") || !strcmp(argv[1],"v6")) emit(&p,argv[1][1]-'0');
    else if (!strcmp(argv[1],"sets") || !strcmp(argv[1],"dns") || !strcmp(argv[1],"patterns") || !strcmp(argv[1],"seed") || !strcmp(argv[1],"seed-names")) {
        for (int i=0;i<source_count;i++) {
            const struct source *s=&sources[i];
            if (!strcmp(argv[1],"seed-names")) {
                /* A contains/glob operand can itself be a complete DNS name. */
                if (s->type==EXACT || s->type==SUFFIX ||
                    ((s->type==CONTAINS || s->type==GLOB) && domain(s->value) && !address(s->value,0)))
                    puts(s->value);
            } else if (!strcmp(argv[1],"dns")) {
                if (s->type!=SUFFIX) continue;
                printf("ipset=/%s/%s,%s",s->value,s->set[0],s->set[1]);
                for (const char *suffix=strchr(s->value,'.');suffix;suffix=strchr(suffix+1,'.'))
                    for (int j=0;j<source_count;j++) if (sources[j].type==SUFFIX && !strcmp(suffix+1,sources[j].value))
                        printf(",%s,%s",sources[j].set[0],sources[j].set[1]);
                puts("");
            } else if (!strcmp(argv[1],"patterns") || !strcmp(argv[1],"seed")) {
                if (s->type>=EXACT || (s->type==SUFFIX && !strcmp(argv[1],"seed")))
                    printf("%s %s %s %s\n",s->type==SUFFIX?"suffix":s->type==EXACT?"eq":s->type==CONTAINS?"contains":s->type==GLOB?"glob":"seen",s->value,s->set[0],s->set[1]);
            } else {
                const char *kind=s->type==GROUP?"group":"domain";
                printf("%s inet %s\n%s inet6 %s\n",s->set[0],kind,s->set[1],kind);
            }
        }
    } else return 2;
    return ferror(stdout)!=0;
}
