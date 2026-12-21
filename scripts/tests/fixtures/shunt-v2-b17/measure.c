/* Run the private candidate compiler once. No node metadata in stdout. */
#define _GNU_SOURCE
#include <sys/resource.h>
#include <sys/wait.h>
#include <fcntl.h>
#include <time.h>
#include <unistd.h>
#include <stdio.h>
#include <stdint.h>

static int64_t ms(void) {
    struct timespec value;
    if(clock_gettime(CLOCK_MONOTONIC,&value)) return -1;
    return (int64_t)value.tv_sec*1000+value.tv_nsec/1000000;
}

int main(int argc,char **argv) {
    int status;
    struct rusage usage;
    int64_t begin=ms();
    if(argc!=2 && argc!=4) return 1;
    pid_t p=fork();
    if(p<0)return 2;
    if(!p) {
        int nullfd=open("/dev/null",O_WRONLY);
        if(nullfd<0 || dup2(nullfd,1)<0)_exit(2);
        close(nullfd);
        execl("./node-tool","node-tool","shunt-ondemand","--file","snapshot.json","--output-dir",argv[1],
              "--bin-dir",argc==4?argv[2]:"/koolshare/bin",
              "--dat-dir",argc==4?argv[3]:"/koolshare/ss/rules_ng2/dat",(char *)NULL);
        _exit(3);
    }
    if(wait4(p,&status,0,&usage)!=p || !WIFEXITED(status) || WEXITSTATUS(status))return 4;
    printf("{\"elapsedMs\":%lld,\"peakKiB\":%ld}\n",(long long)(ms()-begin),usage.ru_maxrss);
    return 0;
}
