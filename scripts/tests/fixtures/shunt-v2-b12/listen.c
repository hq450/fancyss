// Offline, loopback-only sidecar double. No protocol handling or forwarding.
// The three binaries receive the real -c format and keep their own FDs.
#include <arpa/inet.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

int main(int argc, char **argv) {
    char data[65536] = {0};
    FILE *in = NULL;
    for (int i=1; i+1<argc; ++i)
        if (!strcmp(argv[i], "-c")) in = fopen(argv[i+1], "r");
    if (!in || !fread(data, 1, sizeof(data)-1, in)) return 2;
    fclose(in);
    if (strstr(data, "fail-start")) return 3;
    char *p = data;
    int count = 0;
    while (*p) {
        char *key = strstr(p, "\"local_port\":");
        if (key) p = key + strlen("\"local_port\":");
        else {
            key = strstr(p, "127.0.0.1:");
            if (!key) break;
            p = key + strlen("127.0.0.1:");
        }
        long port = strtol(p, &p, 10);
        if (port < 12000 || port > 31999) return 4;
        struct sockaddr_in sa = {.sin_family=AF_INET, .sin_port=htons(port), .sin_addr.s_addr=htonl(INADDR_LOOPBACK)};
        int fd = socket(AF_INET, SOCK_STREAM, 0);
        if (fd < 0 || bind(fd,(struct sockaddr *)&sa, sizeof(sa)) || listen(fd,8)) return 5;
        ++count;
        if (strstr(data,"omit-second")) break;
    }
    if (!count) return 6;
    alarm(120);
    for (;;) pause();
}
