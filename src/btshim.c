// SPDX-License-Identifier: GPL-2.0-or-later
// Copyright (C) 2026 Jeff Caldwell
// Stands in for libbluetooth and is preloaded into WowCube's uploader: its Bluetooth serial (RFCOMM) sockets become TCP
// connections to the bridge on the Mac ($BRIDGE_HOST:$BRIDGE_PORT), which first wants to hear $BRIDGE_TOKEN. The bridge looks up the cube's real serial service,
// so the service discovery (SDP) functions here just answer "channel 1".
#define _GNU_SOURCE
#include <arpa/inet.h>
#include <dlfcn.h>
#include <errno.h>
#include <fcntl.h>
#include <netdb.h>
#include <netinet/tcp.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/socket.h>
#include <bluetooth/bluetooth.h>
#include <bluetooth/sdp.h>
#include <bluetooth/sdp_lib.h>

// ---- sockets: Bluetooth ones are redirected, all others go to the C library

#define REAL(ret, name, ...)          \
    static ret (*real)(__VA_ARGS__);  \
    if (!real)                        \
        real = dlsym(RTLD_NEXT, name)

static int bridge_address(struct sockaddr_in *a)
{
    const char *host = getenv("BRIDGE_HOST"), *port = getenv("BRIDGE_PORT");
    struct hostent *e = host && port ? gethostbyname(host) : NULL;
    if (!e) {
        errno = EHOSTUNREACH;
        return -1;
    }
    memset(a, 0, sizeof *a);
    a->sin_family = AF_INET;
    a->sin_port = htons((uint16_t)atoi(port));
    memcpy(&a->sin_addr, e->h_addr, 4);
    return 0;
}

int socket(int domain, int type, int protocol)
{
    REAL(int, "socket", int, int, int);
    if (domain != AF_BLUETOOTH)
        return real(domain, type, protocol);
    int s = real(AF_INET, SOCK_STREAM | (type & ~0xF), 0), on = 1;      // keeps SOCK_NONBLOCK and SOCK_CLOEXEC
    if (s >= 0)
        setsockopt(s, IPPROTO_TCP, TCP_NODELAY, &on, sizeof on);
    return s;
}

int connect(int s, const struct sockaddr *a, socklen_t n)
{
    REAL(int, "connect", int, const struct sockaddr *, socklen_t);
    struct sockaddr_in t;
    if (a->sa_family != AF_BLUETOOTH)
        return real(s, a, n);
    if (bridge_address(&t))
        return -1;
    const char *token = getenv("BRIDGE_TOKEN");
    int flags = fcntl(s, F_GETFL), r;
    fcntl(s, F_SETFL, flags & ~O_NONBLOCK);      // the bridge is on this machine: wait for it, so that the token goes first
    r = real(s, (struct sockaddr *)&t, sizeof t);
    if (!r && (!token || send(s, token, strlen(token), MSG_NOSIGNAL) != (ssize_t)strlen(token))) {
        errno = ECONNREFUSED;
        r = -1;
    }
    int e = errno;
    fcntl(s, F_SETFL, flags);
    errno = e;
    return r;
}

int bind(int s, const struct sockaddr *a, socklen_t n)
{
    REAL(int, "bind", int, const struct sockaddr *, socklen_t);
    struct sockaddr_in t = {.sin_family = AF_INET, .sin_addr.s_addr = htonl(INADDR_LOOPBACK)};
    if (a->sa_family != AF_BLUETOOTH)
        return real(s, a, n);
    return real(s, (struct sockaddr *)&t, sizeof t);
}

int setsockopt(int s, int level, int option, const void *v, socklen_t n)
{
    REAL(int, "setsockopt", int, int, int, const void *, socklen_t);
    if (level == SOL_BLUETOOTH || level == SOL_RFCOMM)
        return 0;
    return real(s, level, option, v, n);
}

// ---- the parts of libbluetooth that the uploader calls

int str2ba(const char *s, bdaddr_t *b)
{
    unsigned v[6];
    if (sscanf(s, "%x:%x:%x:%x:%x:%x", v, v + 1, v + 2, v + 3, v + 4, v + 5) != 6)
        return -1;
    for (int i = 0; i < 6; i++)
        b->b[i] = (uint8_t)v[5 - i];
    return 0;
}

int ba2str(const bdaddr_t *b, char *s)
{
    return sprintf(s, "%02X:%02X:%02X:%02X:%02X:%02X", b->b[5], b->b[4], b->b[3], b->b[2], b->b[1], b->b[0]);
}

uuid_t *sdp_uuid16_create(uuid_t *u, uint16_t v)
{
    memset(u, 0, sizeof *u);
    u->type = SDP_UUID16;
    u->value.uuid16 = v;
    return u;
}

sdp_session_t *sdp_connect(const bdaddr_t *from, const bdaddr_t *to, uint32_t flags)
{
    (void)from; (void)to; (void)flags;
    return calloc(1, 256);
}

int sdp_close(sdp_session_t *s)
{
    free(s);
    return 0;
}

sdp_list_t *sdp_list_append(sdp_list_t *list, void *data)
{
    sdp_list_t *n = calloc(1, sizeof *n), *p = list;
    n->data = data;
    if (!list)
        return n;
    while (p->next)
        p = p->next;
    p->next = n;
    return list;
}

void sdp_list_free(sdp_list_t *list, sdp_free_func_t f)
{
    while (list) {
        sdp_list_t *next = list->next;
        if (f)
            f(list->data);
        free(list);
        list = next;
    }
}

void sdp_record_free(sdp_record_t *r) { free(r); }

int sdp_service_search_attr_req(sdp_session_t *s, const sdp_list_t *search, sdp_attrreq_type_t type, const sdp_list_t *attrs, sdp_list_t **out)
{
    (void)s; (void)search; (void)type; (void)attrs;
    *out = sdp_list_append(NULL, calloc(1, sizeof(sdp_record_t)));
    return 0;
}

int sdp_get_access_protos(const sdp_record_t *r, sdp_list_t **out)
{
    (void)r;
    *out = sdp_list_append(NULL, sdp_list_append(NULL, NULL));
    return 0;
}

int sdp_get_proto_port(const sdp_list_t *list, int protocol)
{
    (void)list;
    return protocol == RFCOMM_UUID ? 1 : 0;
}
