#define _GNU_SOURCE
#include "cxsys.h"
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>
#ifdef __APPLE__
#include <libproc.h>
#include <sys/sysctl.h>

int cx_group(pid_t group, pid_t *pids, int n) {
    int count = proc_listpgrppids(group, pids, n * (int)sizeof(pid_t));
    return count < 0 ? 0 : count > n ? n : count;
}

int cx_program(pid_t pid, char *words, size_t *size, char *folder, size_t folder_size) {
    struct proc_vnodepathinfo at;
    if (proc_pidinfo(pid, PROC_PIDVNODEPATHINFO, 0, &at, sizeof at) != sizeof at) return -1;
    strlcpy(folder, at.pvi_cdir.vip_path, folder_size);

    int most = 0, ask[] = {CTL_KERN, KERN_ARGMAX};
    size_t n = sizeof most;
    if (sysctl(ask, 2, &most, &n, NULL, 0) != 0 || most <= 0) return -1;
    char *all = malloc((size_t)most);
    if (!all) return -1;
    int of[] = {CTL_KERN, KERN_PROCARGS2, pid}, count = 0, out = -1;
    n = (size_t)most;
    // How many words there are, the path of the program, zeros, the words.
    if (sysctl(of, 3, all, &n, NULL, 0) == 0 && n > sizeof count) {
        memcpy(&count, all, sizeof count);
        char *p = all + sizeof count, *end = all + n;
        p += strnlen(p, (size_t)(end - p));
        while (p < end && *p == 0) p++;
        char *from = p;
        while (count > 0 && p < end) {
            p += strnlen(p, (size_t)(end - p));
            if (p < end) { p++; count--; }
        }
        if (count == 0 && (size_t)(p - from) <= *size) {
            *size = (size_t)(p - from);
            memcpy(words, from, *size);
            out = 0;
        }
    }
    free(all);
    return out;
}
#else
#include <dirent.h>

int cx_group(pid_t group, pid_t *pids, int n) {
    DIR *all = opendir("/proc");
    if (!all) return 0;
    int count = 0;
    struct dirent *e;
    while (count < n && (e = readdir(all))) {
        char *rest, path[64], stat[512];
        long pid = strtol(e->d_name, &rest, 10);
        if (*rest || pid <= 0) continue;
        snprintf(path, sizeof path, "/proc/%ld/stat", pid);
        FILE *f = fopen(path, "re");
        if (!f) continue;
        size_t got = fread(stat, 1, sizeof stat - 1, f);
        fclose(f);
        stat[got] = 0;
        // The name may have anything in it, also a bracket.
        char *after = strrchr(stat, ')');
        int its;
        if (after && sscanf(after + 1, " %*c %*d %d", &its) == 1 && its == group) pids[count++] = (pid_t)pid;
    }
    closedir(all);
    return count;
}

int cx_program(pid_t pid, char *words, size_t *size, char *folder, size_t folder_size) {
    char path[64];
    snprintf(path, sizeof path, "/proc/%d/cwd", (int)pid);
    ssize_t at = readlink(path, folder, folder_size - 1);
    if (at < 0) return -1;
    folder[at] = 0;
    snprintf(path, sizeof path, "/proc/%d/cmdline", (int)pid);
    FILE *f = fopen(path, "re");
    if (!f) return -1;
    size_t n = fread(words, 1, *size, f);
    int isAll = n < *size || fgetc(f) == EOF;
    fclose(f);
    // Nothing at all is one that has ended and still has a number.
    if (n == 0 || !isAll) return -1;
    *size = n;
    return 0;
}
#endif
