// B10 foreground fixture. A private pipe owns the process. EOF, inactivity
// or a command error closes every FD. Never forward traffic or signal a PID.
#define _GNU_SOURCE
#include <arpa/inet.h>
#include <net/if.h>
#include <signal.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

enum { FIRST = 3341, LAST = 3399, COUNT = LAST - FIRST + 1 };
static const char *const kinds[] = {"tcp4", "udp4", "tcp6", "udp6", "tcp6w", "udp6w"};
enum { K = sizeof(kinds) / sizeof(*kinds) };
static int fds[COUNT][K];

static int listener(int port, int kind) {
    int af = kind < 2 ? AF_INET : AF_INET6, datagram = kind % 2, yes = 1;
    int fd = socket(af, datagram ? SOCK_DGRAM : SOCK_STREAM, 0);
    if (fd < 0) return -1;
    if (af == AF_INET) {
        struct sockaddr_in a = {.sin_family = AF_INET, .sin_port = htons(port), .sin_addr.s_addr = htonl(INADDR_LOOPBACK)};
        if (bind(fd, (struct sockaddr *)&a, sizeof(a))) return -1;
    } else {
        struct sockaddr_in6 a = {.sin6_family = AF_INET6, .sin6_port = htons(port), .sin6_addr = in6addr_loopback};
        if (kind >= 4) {
            // Use a real IPv6 wildcard in /proc, restricted to the loopback interface.
            if (setsockopt(fd, SOL_SOCKET, SO_BINDTODEVICE, "lo", 3)) return -1;
            a.sin6_addr = in6addr_any;
        } else if (setsockopt(fd, IPPROTO_IPV6, IPV6_V6ONLY, &yes, sizeof(yes))) return -1;
        if (bind(fd, (struct sockaddr *)&a, sizeof(a))) return -1;
    }
    if (!datagram && listen(fd, 2)) return -1;
    return fd;
}

int main(void) {
    char line[8192], stat[1024];
    int client = -1, peer = -1;
    FILE *in = fopen("/proc/self/stat", "r");
    if (!in || !fgets(stat, sizeof stat, in)) return 2;
    fclose(in);
    char *field = strtok(strrchr(stat, ')') + 1, " ");
    for (int n = 3; n < 22 && field; ++n) field = strtok(NULL, " ");
    if (!field) return 2;
    setvbuf(stdout, NULL, _IOLBF, 0);
    printf("%d %s\n", getpid(), field);
    for (;;) {
        alarm(150);
        if (!fgets(line, sizeof line, stdin)) return 0;
        if (!strncmp(line, "connect ", 8)) {
            int p = atoi(line + 8);
            if (p < FIRST || p > LAST || !fds[p - FIRST][0] || client >= 0) return 3;
            struct sockaddr_in a = {.sin_family = AF_INET, .sin_port = htons(p), .sin_addr.s_addr = htonl(INADDR_LOOPBACK)};
            client = socket(AF_INET, SOCK_STREAM, 0);
            if (client < 0 || connect(client, (struct sockaddr *)&a, sizeof(a))) return 4;
            peer = accept(fds[p - FIRST][0], NULL, NULL);
            if (peer < 0) return 5;
        } else if (!strcmp(line, "drain\n")) {
            if (client < 0 || close(client) || close(peer)) return 6;
            client = peer = -1;
        } else if (!strcmp(line, "ping\n")) {
            if (client >= 0) {
                char c;
                if (write(client, "x", 1) != 1 || read(peer, &c, 1) != 1 || c != 'x') return 7;
            }
        } else {
            int want[COUNT][K] = {{0}};
            for (char *t = strtok(line, " \n"); t; t = strtok(NULL, " \n")) {
                char *sep = strchr(t, ':');
                if (!sep) return 8;
                *sep++ = 0;
                int k = 0, p = atoi(sep);
                while (k < K && strcmp(t, kinds[k])) ++k;
                if (k == K || p < FIRST || p > LAST) return 9;
                want[p - FIRST][k] = 1;
            }
            for (int p = 0; p < COUNT; ++p) for (int k = 0; k < K; ++k) {
                if (fds[p][k] && !want[p][k]) {
                    close(fds[p][k]);
                    fds[p][k] = 0;
                }
            }
            for (int p = 0; p < COUNT; ++p) for (int k = 0; k < K; ++k) {
                if (!fds[p][k] && want[p][k]) {
                    fds[p][k] = listener(FIRST + p, k);
                    if (fds[p][k] < 0) { perror("fixture bind"); return 10; }
                }
            }
        }
        puts("ok");
    }
}
