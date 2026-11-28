obj-m := nf_socket_ipv4.o nf_socket_ipv6.o xt_socket.o
ccflags-y += -DCONFIG_NF_SOCKET_IPV4_MODULE=1 -DCONFIG_NF_SOCKET_IPV6_MODULE=1 -DCONFIG_NETFILTER_XT_MATCH_SOCKET_MODULE=1
# Match the vendor net_device layout used by its exported networking functions.
ccflags-y += -DCONFIG_WIRELESS_EXT=1 -DCONFIG_WEXT_CORE=1 -DCONFIG_WEXT_PRIV=1 -DCONFIG_WEXT_PROC=1 -DCONFIG_WEXT_SPY=1
