/* Isolated test link. Run at both ends of a private stdin/stdout stream.
 * No bridge, no persistent tap, no promiscuous mode or IP configuration. */
#include <errno.h>
#include <fcntl.h>
#include <linux/if.h>
#include <linux/if_tun.h>
#include <poll.h>
#include <stdint.h>
#include <stdio.h>
#include <string.h>
#include <sys/ioctl.h>
#include <unistd.h>

static int transfer(int fd, unsigned char *p, int len, int output) {
    while (len>0) {
        ssize_t size=output ? write(fd,p,len) : read(fd,p,len);
        if (size<0 && errno==EINTR) continue;
        if (size<=0) return 0;
        p+=size;
        len-=size;
    }
    return 1;
}

int main(int argc, char **argv) {
    struct ifreq req={0};
    if (argc!=2 || strlen(argv[1])!=12 ||
        (strncmp(argv[1],"b15c",4) && strncmp(argv[1],"b15w",4)) ||
        strspn(argv[1]+4,"0123456789abcdef")!=8) return 2;
    int fd=open("/dev/net/tun",O_RDWR);
    req.ifr_flags=(short)(IFF_TAP|IFF_NO_PI|IFF_TUN_EXCL);
    strcpy(req.ifr_name,argv[1]);
    if (fd<0 || ioctl(fd,TUNSETIFF,&req)<0) {
        perror("laboratory TAP");
        return 3;
    }
    struct pollfd watch[]={{0,POLLIN,0},{fd,POLLIN,0}};
    unsigned char data[65537];
    while (poll(watch,2,120000)>0) {
        if (watch[0].revents) {
            if (!transfer(0,data,2,0)) break;
            int len=256*data[0]+data[1];
            if (len<14 || !transfer(0,data,len,0)) break;
            if (write(fd,data,len)<0 && errno!=EIO) return 4;
        }
        if (watch[1].revents) {
            ssize_t len=read(fd,data+2,65535);
            if (len<=0) break;
            data[0]=len>>8;
            data[1]=len&255;
            if (!transfer(1,data,len+2,1)) break;
        }
    }
    close(fd);
    return 0;
}
