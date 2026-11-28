/* Only the marks reserved by this package are touched; keep the vendor's mwan bits. */
#include <arpa/inet.h>
#include <errno.h>
#include <string.h>
#include <stdio.h>
#include <lua.h>
#include <lauxlib.h>
#include <lualib.h>
#include <linux/netfilter/nf_conntrack_tcp.h>
#include <libnetfilter_conntrack/libnetfilter_conntrack.h>
struct cleanup { struct nfct_handle *writer; lua_State *policy; int inspect, secondary6, error; };

static int desired_route(lua_State *policy, struct nf_conntrack *ct, unsigned current) {
    int family=nfct_get_attr_u8(ct,ATTR_ORIG_L3PROTO), v4=family==AF_INET;
    const void *src=nfct_get_attr(ct,v4?ATTR_ORIG_IPV4_SRC:ATTR_ORIG_IPV6_SRC);
    const void *dst=nfct_get_attr(ct,v4?ATTR_ORIG_IPV4_DST:ATTR_ORIG_IPV6_DST);
    char source[INET6_ADDRSTRLEN], dest[INET6_ADDRSTRLEN];
    if (!src || !dst || !inet_ntop(family,src,source,sizeof source) || !inet_ntop(family,dst,dest,sizeof dest)) return 0;
    lua_pushvalue(policy,1);
    lua_pushinteger(policy,v4?4:6);
    lua_pushstring(policy,source);lua_pushstring(policy,dest);
    lua_pushinteger(policy,nfct_get_attr_u8(ct,ATTR_ORIG_L4PROTO));
    lua_pushinteger(policy,ntohs(nfct_get_attr_u16(ct,ATTR_ORIG_PORT_DST)));
    lua_pushinteger(policy,current);
    lua_pushinteger(policy,ntohs(nfct_get_attr_u16(ct,ATTR_ORIG_PORT_SRC)));
    /* Offloaded TCP tuples on the vendor kernel omit CTA_PROTOINFO_TCP. */
    lua_pushboolean(policy,!nfct_attr_is_set(ct,ATTR_TCP_STATE) ||
                    nfct_get_attr_u8(ct,ATTR_TCP_STATE)==TCP_CONNTRACK_ESTABLISHED);
    if (lua_pcall(policy,8,1,0)!=0) {fprintf(stderr,"policy lookup: %s\n",lua_tostring(policy,-1));return -1;}
    int route=lua_tointeger(policy,-1);lua_pop(policy,1);
    return route;
}
static int visit(enum nf_conntrack_msg_type type,struct nf_conntrack *ct,void *arg) {
    (void)type;
    struct cleanup *c=arg;
    uint32_t mark=nfct_get_attr_u32(ct,ATTR_MARK), own=mark & 0x30000000u;
    if (c->secondary6 && own!=0x20000000u) return NFCT_CB_CONTINUE;
    if (!own) return NFCT_CB_CONTINUE;
    if (c->policy && own==0x30000000u) return NFCT_CB_CONTINUE;
    if (c->inspect || own==0x30000000u) { c->error=1;return NFCT_CB_STOP; }
    if (c->policy) {
        int route=desired_route(c->policy,ct,own>>28);
        if (route<0) {c->error=1;return NFCT_CB_STOP;}
        if (!route || (uint32_t)route==(own>>28)) return NFCT_CB_CONTINUE;
    }
    struct nf_conntrack *key=nfct_new();
    if (!key) { c->error=1;return NFCT_CB_STOP; }
    nfct_copy(key,ct,NFCT_CP_ORIG);
    if (nfct_attr_is_set(ct,ATTR_ZONE)) nfct_copy_attr(key,ct,ATTR_ZONE);
    if (nfct_attr_is_set(ct,ATTR_ID)) nfct_copy_attr(key,ct,ATTR_ID);
    int remove=c->policy || own==0x20000000u;
    if (!remove) nfct_set_attr_u32(key,ATTR_MARK,mark & ~0x30000000u);
    if (nfct_query(c->writer,remove?NFCT_Q_DESTROY:NFCT_Q_UPDATE,key)<0 &&
        errno!=ENOENT && errno!=ESRCH) {perror("conntrack"); c->error=1;}
    nfct_destroy(key); return NFCT_CB_CONTINUE;
}
int main(int argc,char **argv) {
    if (argc!=2 || (strcmp(argv[1],"check") && strcmp(argv[1],"clear") && strcmp(argv[1],"clear6-secondary") && strcmp(argv[1],"reconcile"))) return 2;
    struct cleanup c={.inspect=!strcmp(argv[1],"check"),.secondary6=!strcmp(argv[1],"clear6-secondary")};
    if (!strcmp(argv[1],"reconcile")) {
        c.policy=luaL_newstate();if (!c.policy) return 1;
        luaL_openlibs(c.policy);
        if (luaL_dofile(c.policy,"/usr/lib/nradio-pdu/reconcile.lua") || !lua_isfunction(c.policy,1)) {
            fprintf(stderr,"load policy: %s\n",lua_tostring(c.policy,-1) ? lua_tostring(c.policy,-1) : "no classifier");return 1;
        }
    }
    struct nfct_handle *reader=nfct_open(CONNTRACK,0);
    c.writer=nfct_open(CONNTRACK,0);
    if (!reader || !c.writer) return 1;
    nfct_callback_register(reader,NFCT_T_ALL,visit,&c);
    uint8_t fam[]={AF_INET,AF_INET6};
    for (unsigned i=c.secondary6?1:0;i<2 && !c.error;i++) if (nfct_query(reader,NFCT_Q_DUMP,&fam[i])<0) c.error=1;
    nfct_close(reader);nfct_close(c.writer);if (c.policy) lua_close(c.policy);return c.error;
}
