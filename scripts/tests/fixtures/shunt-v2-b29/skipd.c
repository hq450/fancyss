// B29 fixture only. Fixed relative socket and flat keys in a disposable
// directory. Accept one connection at a time, keep only counts/key names.
#define _GNU_SOURCE
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <signal.h>
#include <unistd.h>
#include <sys/socket.h>
#include <sys/un.h>
#include <sys/stat.h>
#include <dirent.h>

static void reply(FILE *f,const char *type,const char *key,const char *val) {
    char *out=NULL;
    int n=asprintf(&out,"%s %s%s%s\n",type,key,val?" ":"",val?val:"");
    if (n<=0||n>9999999) exit(2);
    fprintf(f,"magicv1 %07d %s",n,out);
    fflush(f);
    free(out);
}
static int safe(const char *key) {
    return *key && strlen(key)<160 && !key[strspn(key,"abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ_0123456789")];
}
static void item(FILE *f,const char *cmd,const char *key) {
    char *line=NULL;
    size_t len=0;
    FILE *file=fopen(key,"r");
    if (file) {
        if(getline(&line,&len,file)<0){free(line);line=NULL;}
        fclose(file);
    }
    if(line)line[strcspn(line,"\r\n")]=0;
    reply(f,cmd,key,line?line:"none");
    free(line);
}
static void client(FILE *f) {
    char header[17]={0};
    while(fread(header,1,16,f)==16) {
        if(strncmp(header,"magicv1 ",8))return;
        long n=strtol(header+8,NULL,10);
        if(n<=0||n>1048576)return;
        char *raw=calloc(1,n+1);
        if(!raw||fread(raw,1,n,f)!=(size_t)n){free(raw);return;}
        raw[strcspn(raw,"\n")]=0;
        char *p=raw,*cmd=strsep(&p," "),*k=strsep(&p," ");
        if(!k||!safe(k)){free(raw);return;}
        if(!strcmp(cmd,"get"))item(f,cmd,k);
        else if(!strcmp(cmd,"list")){
            DIR *dir=opendir(".");
            struct dirent *e;
            while((e=readdir(dir)))if(safe(e->d_name)&&!strncmp(e->d_name,k,strlen(k)))item(f,cmd,e->d_name);
            closedir(dir);reply(f,"list","__end__",NULL);
        }else if(!strcmp(cmd,"set")||!strcmp(cmd,"remove")){
            if(p){FILE *out=fopen(k,"w");if(!out)exit(3);fputs(p,out);fclose(out);}
            else unlink(k);
            FILE *log=fopen(".calls","a");fprintf(log,"%s %s\n",cmd,k);fclose(log);
            reply(f,cmd,"ok",NULL);
        }
        free(raw);
    }
}
int main(void) {
    umask(077);
    signal(SIGPIPE,SIG_IGN);
    if(chdir("b29.store"))return 1;
    int s=socket(AF_UNIX,SOCK_STREAM,0);
    struct sockaddr_un a={.sun_family=AF_UNIX,.sun_path="private.sock"};
    if(s<0||bind(s,(void*)&a,sizeof(a))||listen(s,16))return 2;
    for(;;){
        int fd=accept(s,NULL,NULL);
        if(fd<0)break;
        FILE *f=fdopen(fd,"r+");if(!f) return 3;
        setvbuf(f,NULL,_IONBF,0);client(f);fclose(f);
    }
    return 0;
}
