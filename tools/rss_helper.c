/*
 * Minimal RSS report launcher for the measurement harness (M3-F/M3-G).
 *
 * Spawned by tools/measure.py, this tiny executable forks the target,
 * waits for it with wait4, and writes the target's ru_maxrss plus the
 * CLOCK_MONOTONIC start/end nanoseconds around fork/wait to a report
 * file. A Python parent's own RSS would otherwise contaminate the
 * child's ru_maxrss on Linux; this launcher keeps the pre-exec
 * footprint to ~1 MiB so the reported peak RSS reflects the measured
 * candidate, and its timing excludes Python-to-helper launch overhead.
 * It writes nothing to stdout/stderr and mirrors the child's exit/signal
 * status. Original harness code, no third-party material.
 */
#include <signal.h>
#include <stdio.h>
#include <stdlib.h>
#include <sys/resource.h>
#include <sys/types.h>
#include <sys/wait.h>
#include <time.h>
#include <unistd.h>

int main(int argc, char **argv) {
    if (argc < 3) {
        return 2;
    }
    const char *report_path = argv[1];
    struct timespec start_ts, end_ts;
    clock_gettime(CLOCK_MONOTONIC, &start_ts);
    pid_t pid = fork();
    if (pid < 0) {
        return 111;
    }
    if (pid == 0) {
        execvp(argv[2], &argv[2]);
        _exit(127);
    }
    int status = 0;
    struct rusage ru;
    if (wait4(pid, &status, 0, &ru) < 0) {
        return 112;
    }
    clock_gettime(CLOCK_MONOTONIC, &end_ts);
    long long start_ns = (long long)start_ts.tv_sec * 1000000000LL + start_ts.tv_nsec;
    long long end_ns = (long long)end_ts.tv_sec * 1000000000LL + end_ts.tv_nsec;
    FILE *f = fopen(report_path, "w");
    if (f != NULL) {
        fprintf(f, "%ld %lld %lld\n", (long)ru.ru_maxrss, start_ns, end_ns);
        fclose(f);
    }
    if (WIFEXITED(status)) {
        return WEXITSTATUS(status);
    }
    if (WIFSIGNALED(status)) {
        int sig = WTERMSIG(status);
        signal(sig, SIG_DFL);
        raise(sig);
        return 128 + sig;
    }
    return 1;
}
