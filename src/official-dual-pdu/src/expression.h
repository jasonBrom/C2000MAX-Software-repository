/* Called by the configuration compiler only. Source IDs are shared by both families. */
enum source_type { GROUP, SUFFIX, EXACT, CONTAINS, GLOB, SEEN };
struct source { enum source_type type; char value[254], set[2][32]; };
#define SOURCE_LIMIT 384
static struct source sources[SOURCE_LIMIT];
static int source_count;
static int add_source(enum source_type type, const char *value) {
    for (int i=0;i<source_count;i++)
        if (sources[i].type==type && !strcasecmp(sources[i].value,value)) return i;
    if (source_count==SOURCE_LIMIT) return -1;
    struct source *s=&sources[source_count];
    s->type=type;
    for (int j=0;value[j];j++)
        s->value[j]=(type==GROUP ? toupper((unsigned char)value[j]) : tolower((unsigned char)value[j]));
    for (int j=0;j<2;j++) {
        int family=j?6:4;
        if (type==GROUP) snprintf(s->set[j],32,"npdu%d_%.10s",family,value);
        else {
            /* Keep the old suffix hash across upgrades. Other operators use different sets. */
            uint64_t h=UINT64_C(14695981039346656037);
            if (type!=SUFFIX) h=(h^(unsigned)type)*UINT64_C(1099511628211);
            for (const unsigned char *p=(void*)s->value;*p;p++) h=(h^*p)*UINT64_C(1099511628211);
            snprintf(s->set[j],32,"npdu%d_%016" PRIx64,family,h);
        }
    }
    return source_count++;
}
enum field { F_AND, F_OR, F_NOT, F_IP, F_PROTO, F_PORT, F_SOURCE };
struct expr { enum field field; struct expr *left,*right; char *value; int source,family,negative,id; };
struct parser { char *tok[97]; int n,pos,atoms; const char *error; };
static void free_expr(struct expr *n) {
    if (n) { free_expr(n->left); free_expr(n->right); free(n->value); free(n); }
}
static struct expr *branch(enum field f,struct expr *l,struct expr *r) {
    struct expr *n=calloc(1,sizeof *n);
    if (!n) { perror("分流规则");exit(1); }
    n->field=f;n->left=l;n->right=r;return n;
}
static int eat(struct parser *p,const char *word) {
    if (p->pos>=p->n || strcasecmp(p->tok[p->pos],word)) return 0;
    p->pos++; return 1;
}
static int port_number(const char *s) {
    return *s && strlen(s)<=5 && strspn(s,"0123456789")==strlen(s) && atoi(s)>0 && atoi(s)<=65535;
}
/* Store ranges in xt_multiport format. Up to 15 entries per kernel match are emitted at a time. */
static int normalize_ports(char *value) {
    char copy[254]; strcpy(copy,value);
    char *rest=copy,*item;
    while ((item=strsep(&rest,","))!=NULL) {
        char *end=strchr(item,'-');
        if (end) *end++=0;
        if (!port_number(item) || (end && (!port_number(end) || atoi(end)<atoi(item)))) return 0;
    }
    for (char *c=value;*c;c++) if (*c=='-') *c=':';
    return 1;
}
static struct expr *parse_or(struct parser *,int);
static struct expr *unary(struct parser *p,int depth) {
    if (depth>12) {p->error="括号或 NOT 最多嵌套 12 层";return NULL;}
    if (eat(p,"not")) {
        struct expr *child=unary(p,depth+1);
        return child?branch(F_NOT,child,NULL):NULL;
    }
    if (eat(p,"(")) {
        struct expr *child=parse_or(p,depth+1);
        if (child && !eat(p,")")) {free_expr(child);p->error="缺少右括号";return NULL;}
        return child;
    }
    if (p->pos+3>p->n) {p->error="条件需要字段、运算符和值";return NULL;}
    const char *f=p->tok[p->pos++],*op=p->tok[p->pos++];
    char *v=p->tok[p->pos++];
    if (!*v || strlen(v)>253) {p->error="匹配值过长或为空";return NULL;}
    struct expr *n=branch(F_SOURCE,NULL,NULL);
    n->id=p->atoms++;
    n->negative=!strcasecmp(op,"ne") || !strcasecmp(op,"notcontains");
    if (n->negative) op=!strcasecmp(op,"ne")?"eq":"contains";
    int eq=!strcasecmp(op,"eq"),in=!strcasecmp(op,"in");
    if (!strcasecmp(f,"ip")) {
        n->field=F_IP;n->family=address(v,1);
        if (!(eq||in) || !n->family) {p->error="IP 条件需要有效的 IPv4、IPv6 地址或网段";goto bad;}
    } else if (!strcasecmp(f,"port")) {
        n->field=F_PORT;
        if (!(eq||in) || !normalize_ports(v)) {p->error="端口应为 1–65535，列表用逗号，范围用短横线";goto bad;}
    } else if (!strcasecmp(f,"proto")) {
        n->field=F_PROTO;
        if (!eq || (strcmp(v,"tcp") && strcmp(v,"udp") && strcmp(v,"icmp"))) {p->error="协议支持 tcp、udp、icmp，使用 eq 或 ne";goto bad;}
    } else if (!strcasecmp(f,"country") || !strcasecmp(f,"asn")) {
        char group[16];
        if (!strcasecmp(f,"asn") && (!strcasecmp(v,"13335") || !strcasecmp(v,"as13335"))) strcpy(group,"AS13335");
        else if (!strcasecmp(f,"country") && (!strcasecmp(v,"cn") || !strcasecmp(v,"hk") || !strcasecmp(v,"tw") || !strcasecmp(v,"jp"))) {
            group[0]=toupper((unsigned char)v[0]);group[1]=toupper((unsigned char)v[1]);group[2]=0;
        } else {p->error="官方版地址库含 CN、HK、TW、JP 和 AS13335";goto bad;}
        if (!eq) {p->error="地区与 ASN 使用 eq 或 ne";goto bad;}
        n->source=add_source(GROUP,group);
    } else if (!strcasecmp(f,"domain")) {
        enum source_type type;
        if (eq) type=EXACT;
        else if (!strcmp(op,"contains")) type=CONTAINS;
        else if (!strcmp(op,"suffix")) type=SUFFIX;
        else if (!strcmp(op,"glob")) type=GLOB;
        else {p->error="域名支持 eq、ne、suffix、contains、notcontains、glob";goto bad;}
        if (strspn(v,type==GLOB?"abcdefghijklmnopqrstuvwxyz0123456789.-*?":"abcdefghijklmnopqrstuvwxyz0123456789.-")!=strlen(v)
            || strstr(v,"..") || (type!=CONTAINS && (v[0]=='.'||v[strlen(v)-1]=='.'))) {
            p->error="域名格式无效，只有 glob 可使用 * 或 ?";goto bad;
        }
        n->source=add_source(type,v);
    } else {p->error="可选字段为 domain、ip、proto、port、country、asn";goto bad;}
    if (n->field==F_SOURCE && n->source<0) {p->error="匹配集合数量超过上限";goto bad;}
    n->value=strdup(v);
    if (!n->value) {perror("分流规则");exit(1);}
    return n;
bad: free_expr(n); return NULL;
}
static struct expr *parse_and(struct parser *p,int depth) {
    struct expr *a=unary(p,depth);
    while (a && eat(p,"and")) {
        struct expr *b=unary(p,depth);if (!b) {free_expr(a);return NULL;}
        a=branch(F_AND,a,b);
    }
    return a;
}
static struct expr *parse_or(struct parser *p,int depth) {
    struct expr *a=parse_and(p,depth);
    while (a && eat(p,"or")) {
        struct expr *b=parse_and(p,depth);if (!b) {free_expr(a);return NULL;}
        a=branch(F_OR,a,b);
    }
    return a;
}
static struct expr *compile_expr(const char *s,const char **error) {
    size_t len=strlen(s);
    if (!len || len>1024) {*error="表达式最多 1024 个字符";return NULL;}
    char buf[3073],*out=buf;
    for (;*s;s++) {
        if (*s=='(' || *s==')') { *out++=' '; *out++=*s; *out++=' '; }
        else *out++=tolower((unsigned char)*s);
    }
    *out=0;struct parser p={0};char *ctx=NULL;
    for (char *t=strtok_r(buf," \t\r\n",&ctx);t;t=strtok_r(NULL," \t\r\n",&ctx)) {
        if (p.n==96) {*error="表达式最多 96 个词";return NULL;}
        p.tok[p.n++]=t;
    }
    struct expr *root=parse_or(&p,0);
    if (root && p.pos!=p.n) {free_expr(root);root=NULL;p.error="条件之间需要 AND 或 OR，请检查括号";}
    *error=p.error;return root;
}
static int seen_id=-1;
static int prepare_expr(const struct expr *n,int not) {
    if (!n) return 1;
    if (n->field==F_NOT) return prepare_expr(n->left,!not);
    if (n->field==F_AND || n->field==F_OR) return prepare_expr(n->left,not) && prepare_expr(n->right,not);
    if (n->field==F_SOURCE && sources[n->source].type!=GROUP && not!=n->negative) {
        seen_id=add_source(SEEN,"all");return seen_id>=0;
    }
    return 1;
}
/* Short-circuit decision graph. Each leaf has success/failure continuations; goto
 * leaves no return address. Only the initial jump returns to the ordered rule list. */
static int first_leaf(const struct expr *n) {while(n->left)n=n->left;return n->id;}
static void target(char *buf,int rule,int dest) {
    if (dest==-1) strcpy(buf,"-j RETURN");
    else if (dest==-2 || dest==-3) strcpy(buf,dest==-2?"-g NPDU_ONE":"-g NPDU_TWO");
    else sprintf(buf,"-g NPDU_X%d_%d",rule,dest);
}
static void emit_ports(const char *chain,const char *ports,const char *hit) {
    char copy[254],chunk[254]="";strcpy(copy,ports);
    char *rest=copy,*item;int count=0;
    while ((item=strsep(&rest,","))!=NULL) {
        int cost=strchr(item,':')?2:1;
        if (count+cost>15) {
            printf("-A %s -p tcp -m multiport --dports %s %s\n-A %s -p udp -m multiport --dports %s %s\n",chain,chunk,hit,chain,chunk,hit);
            count=0;chunk[0]=0;
        }
        if (count) strcat(chunk,",");
        strcat(chunk,item);count+=cost;
    }
    printf("-A %s -p tcp -m multiport --dports %s %s\n-A %s -p udp -m multiport --dports %s %s\n",chain,chunk,hit,chain,chunk,hit);
}
static void emit_expr(const struct expr *n,int family,int rule,int yes,int no,int invert) {
    if (n->field==F_NOT) {emit_expr(n->left,family,rule,yes,no,!invert);return;}
    if (n->left) {
        int conjunction=(n->field==F_AND)!=invert, right=first_leaf(n->right);
        emit_expr(n->left,family,rule,conjunction?right:yes,conjunction?no:right,invert);
        emit_expr(n->right,family,rule,yes,no,invert);return;
    }
    char chain[28],hit[40],miss[40],failure[40];int neg=invert!=n->negative;
    sprintf(chain,"NPDU_X%d_%d",rule,n->id);
    target(hit,rule,neg?no:yes);target(miss,rule,neg?yes:no);target(failure,rule,no);
    if (n->field==F_SOURCE) {
        if (neg && sources[n->source].type!=GROUP)
            printf("-A %s -m set ! --match-set %s dst %s\n",chain,sources[seen_id].set[family==6],failure);
        printf("-A %s -m set --match-set %s dst %s\n",chain,sources[n->source].set[family==6],hit);
    } else if (n->field==F_PORT) emit_ports(chain,n->value,hit);
    else if (n->field==F_IP && family==n->family) printf("-A %s -d %s %s\n",chain,n->value,hit);
    else if (n->field==F_PROTO)
        printf("-A %s -p %s %s\n",chain,family==6 && !strcmp(n->value,"icmp")?"ipv6-icmp":n->value,hit);
    printf("-A %s %s\n",chain,miss);
}
static void declare_expr(const struct expr *n,int rule) {
    if (n->left) {declare_expr(n->left,rule);if(n->right)declare_expr(n->right,rule);}
    else printf("-N NPDU_X%d_%d\n",rule,n->id);
}
