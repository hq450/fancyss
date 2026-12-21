/* IPv4 UDP test counter only. Input: interface, two exact addresses, first
 * and last source port. Output: source and destination ports. The kernel
 * filter truncates at the end of the UDP header. No promiscuous mode. */
#include <arpa/inet.h>
#include <linux/filter.h>
#include <linux/if_ether.h>
#include <linux/if_packet.h>
#include <net/if.h>
#include <poll.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <sys/socket.h>
#include <time.h>

int main(int argc, char **argv) {
    if (argc!=6) return 1;
    struct in_addr src, dst;
    int lo=atoi(argv[4]), hi=atoi(argv[5]);
    if (inet_pton(AF_INET,argv[2],&src)!=1 || inet_pton(AF_INET,argv[3],&dst)!=1 ||
        lo<1024 || hi<lo || hi-lo>=128 || hi>65535) return 2;
    struct sock_filter f[] = {
        BPF_STMT(BPF_LD|BPF_B|BPF_ABS,0),
        BPF_JUMP(BPF_JMP|BPF_JEQ|BPF_K,0x45,0,12),
        BPF_STMT(BPF_LD|BPF_B|BPF_ABS,9),
        BPF_JUMP(BPF_JMP|BPF_JEQ|BPF_K,17,0,10),
        BPF_STMT(BPF_LD|BPF_W|BPF_ABS,12),
        BPF_JUMP(BPF_JMP|BPF_JEQ|BPF_K,ntohl(src.s_addr),0,8),
        BPF_STMT(BPF_LD|BPF_W|BPF_ABS,16),
        BPF_JUMP(BPF_JMP|BPF_JEQ|BPF_K,ntohl(dst.s_addr),0,6),
        BPF_STMT(BPF_LD|BPF_H|BPF_ABS,20),
        BPF_JUMP(BPF_JMP|BPF_JGE|BPF_K,lo,0,4),
        BPF_JUMP(BPF_JMP|BPF_JGT|BPF_K,hi,3,0),
        BPF_STMT(BPF_LD|BPF_H|BPF_ABS,6),
        BPF_JUMP(BPF_JMP|BPF_JSET|BPF_K,0x1fff,1,0),
        BPF_STMT(BPF_RET|BPF_K,28), BPF_STMT(BPF_RET|BPF_K,0)
    };
    struct sock_fprog filter = {sizeof f / sizeof *f, f};
    int s=socket(AF_PACKET,SOCK_DGRAM,0);
    struct sockaddr_ll a={.sll_family=AF_PACKET,.sll_protocol=htons(ETH_P_IP),.sll_ifindex=if_nametoindex(argv[1])};
    if (s<0 || !a.sll_ifindex || setsockopt(s,SOL_SOCKET,SO_ATTACH_FILTER,&filter,sizeof filter)
        || bind(s,(void *)&a,sizeof a)) return 3;
    struct pollfd events[]={{0,POLLIN,0},{s,POLLIN,0}};
    setvbuf(stdout,NULL,_IOLBF,0);
    puts("ready");
    time_t end=time(NULL)+120;
    while (time(NULL)<end && poll(events,2,5000)>=0) {
        if (events[0].revents) return 0;
        unsigned char buf[28];
        if (events[1].revents && recv(s,buf,sizeof buf,0)==sizeof buf)
            printf("%d %d\n",buf[20]*256+buf[21],buf[22]*256+buf[23]);
    }
    return 4;
}
