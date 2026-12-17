/* PID 1 for the offline RealView 2.6.36 package smoke test. */
#include <signal.h>
#include <stdio.h>
#include <string.h>
#include <sys/mount.h>
#include <sys/reboot.h>
#include <sys/stat.h>
#include <sys/utsname.h>
#include <sys/wait.h>
#include <unistd.h>

static int run(char *const argv[], char *output, size_t size)
{
    int fd[2], status;
    size_t used = 0;
    ssize_t n;
    output[0] = '\0';
    if (pipe(fd) < 0)
        return 0;
    pid_t pid = fork();
    if (pid == 0) {
        close(fd[0]);
        dup2(fd[1], STDOUT_FILENO);
        dup2(fd[1], STDERR_FILENO);
        close(fd[1]);
        alarm(6);
        execv(argv[0], argv);
        _exit(127);
    }
    close(fd[1]);
    if (pid < 0) {
        close(fd[0]);
        return 0;
    }
    char chunk[512];
    while ((n = read(fd[0], chunk, sizeof(chunk))) > 0) {
        size_t take = (size_t)n < size - 1 - used ? (size_t)n : size - 1 - used;
        memcpy(output + used, chunk, take);
        used += take;
    }
    close(fd[0]);
    output[used] = '\0';
    if (waitpid(pid, &status, 0) != pid)
        return 0;
    return WIFEXITED(status) && WEXITSTATUS(status) == 0;
}

static int webtest_ping(void)
{
    const char *socket = "/tmp/webtest.sock";
    pid_t daemon = fork();
    if (daemon == 0) {
        execl("/bin/webtest-tool", "webtest-tool", "webtestd", "--socket-path", socket, NULL);
        _exit(127);
    }
    if (daemon < 0)
        return 0;
    struct stat st;
    char output[128];
    int ok = 0;
    for (int i = 0; i < 100; i++) {
        if (lstat(socket, &st) == 0 && S_ISSOCK(st.st_mode)) {
            char *args[] = {"/bin/webtestctl", "--socket-path", "/tmp/webtest.sock", "ping", NULL};
            ok = run(args, output, sizeof(output)) && strcmp(output, "pong\n") == 0;
            break;
        }
        usleep(20000);
    }
    kill(daemon, SIGKILL);
    waitpid(daemon, NULL, 0);
    printf("WebTest Unix socket ping: %s\n", ok ? "PASS" : "FAIL");
    return ok;
}

static int checks(void)
{
    struct utsname kernel;
    if (uname(&kernel) < 0 || strcmp(kernel.release, "2.6.36") != 0)
        return 0;
    printf("kernel %s %s\n", kernel.release, kernel.machine);
    FILE *list = fopen("/versions", "r");
    if (!list)
        return 0;
    char path[80], option[24], version[32], output[2048];
    unsigned count = 0, expected = 0;
    int all = 1;
    FILE *cntf = fopen("/versions_count", "r");
    if (!cntf || fscanf(cntf, "%u", &expected) != 1 || expected == 0) {
        if (cntf) fclose(cntf);
        fclose(list);
        return 0;
    }
    fclose(cntf);
    while (fscanf(list, "%79s %23s %31s", path, option, version) == 3) {
        char *args[] = {path, option, NULL};
        int ok = run(args, output, sizeof(output));
        output[strcspn(output, "\r\n")] = '\0';
        ok = ok && strcmp(output, version) == 0;
        printf("%s %s %s\n", path, version, ok ? "PASS" : "FAIL");
        all &= ok;
        count++;
    }
    fclose(list);
    char *probe[] = {"/bin/status-tool", "once", "--config", "/probe.json", NULL};
    int config = run(probe, output, sizeof(output)) && strstr(output, "offline-probe");
    const char *ok = strstr(output, "\"ok\"");
    const char *value = ok ? strchr(ok, ':') : NULL;
    if (value) {
        value++;
        value += strspn(value, " \t\r\n");
    }
    config = config && value && strncmp(value, "false", 5) == 0;
    if (!config) printf("probe output: %s\n", output);
    printf("read probe configuration and report closed endpoint: %s\n", config ? "PASS" : "FAIL");
    return all && count == expected && config && webtest_ping();
}

int main(void)
{
    setvbuf(stdout, NULL, _IONBF, 0);
    if (mount("proc", "/proc", "proc", 0, NULL) == 0 && checks())
        puts("FSS_ARM26_PASS");
    else
        puts("FSS_ARM26_FAIL");
    sync();
    reboot(RB_AUTOBOOT);
    for (;;) pause();
}
