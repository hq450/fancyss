/* IPv4 lab client. One UDP socket per invocation, never connect() it.
 * Usage: probe source sport destination port [port ...] < private-token
 * Use dns or tcpdns instead of a port for the DNS controls. */
#include <arpa/inet.h>
#include <errno.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/time.h>
#include <unistd.h>

static uint16_t port(const char *v) {
    char *end;
    long n = strtol(v, &end, 10);
    if (*end || n < 1 || n > 65535) exit(2);
    return htons((uint16_t)n);
}

int main(int argc, char **argv) {
    if (argc < 5 || argc > 9) return 2;
    struct sockaddr_in local = {.sin_family = AF_INET, .sin_port = port(argv[2])};
    struct sockaddr_in peer = {.sin_family = AF_INET}, from;
    if (inet_pton(AF_INET, argv[1], &local.sin_addr) != 1 ||
        inet_pton(AF_INET, argv[3], &peer.sin_addr) != 1) return 2;
    int tcp = !strcmp(argv[4], "tcpdns"), dns = tcp || !strcmp(argv[4], "dns");
    int fd = socket(AF_INET, tcp ? SOCK_STREAM : SOCK_DGRAM, 0);
    struct timeval wait = {.tv_sec = 2};
    if (fd < 0 || bind(fd, (void *)&local, sizeof local) ||
        setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &wait, sizeof wait) ||
        setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &wait, sizeof wait)) return 3;
    char token[33], buf[1024], msg[80];
    if (dns) {
        unsigned char q[] = {0,31,0x14,0x73,1,0,0,1,0,0,0,0,0,0,
                             3,'w','w','w',5,'b','a','i','d','u',3,'c','o','m',0,0,1,0,1};
        peer.sin_port = htons(53);
        if (connect(fd, (void *)&peer, sizeof peer)) return 4;
        int off = tcp ? 0 : 2;
        if (send(fd, q+off, sizeof(q)-off, 0) != (ssize_t)sizeof(q)-off ||
            recv(fd, buf, 14-off, MSG_WAITALL) < 14-off) return 5;
        unsigned char *r = (unsigned char *)buf+2-off;
        if (r[0]!=0x14 || r[1]!=0x73 || !(r[2]&128) || (r[3]&15) || !(r[6]|r[7])) return 6;
        puts("DNS OK");
        return 0;
    }
    if (scanf("%32[0-9a-f]", token)!=1 || strlen(token)!=32) return 7;
    for (int i=4; i<argc; ++i) {
        peer.sin_port = port(argv[i]);
        int len = snprintf(msg, sizeof msg, "%s %s-%d", token, argv[2], i-4);
        if (sendto(fd, msg, len, 0, (void *)&peer, sizeof peer)!=len) return 8;
        socklen_t size = sizeof from;
        ssize_t got = recvfrom(fd, buf, sizeof buf-1, 0, (void *)&from, &size);
        if (got < 0) {
            if (errno!=EAGAIN && errno!=ECONNREFUSED) return 9;
            printf("%s none 0\n", argv[i]);
            continue;
        }
        buf[got]=0;
        char key[24], role[12];
        unsigned int nat;
        if (from.sin_addr.s_addr!=peer.sin_addr.s_addr || from.sin_port!=peer.sin_port ||
            sscanf(buf, "%23s %11s %u",key,role,&nat)!=3 || strcmp(key,msg+33)) return 10;
        printf("%s %s %u\n", argv[i], role, nat);
    }
    close(fd);
    return 0;
}
