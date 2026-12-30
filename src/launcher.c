#ifndef _WIN32
#define _POSIX_C_SOURCE 200809L
#endif
#include <limits.h>
#include <stdbool.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#ifdef __linux__
#include <sys/wait.h>
#endif
#include "interrupts.h"
#include <wstp.h>

#define PRIVATE "WolframLanguageForJupyter`Private`"

enum phase { FAILED, EXECUTE, COMM, DONE, SHUTDOWN };

#ifdef _WIN32
typedef wchar_t path_char;
static bool put_path(WSLINK link, const path_char *path) {
    size_t len = wcslen(path);
    return len <= INT_MAX && WSPutUTF16String(link, (const unsigned short *)path, (int)len);
}
#else
typedef char path_char;
static bool put_path(WSLINK link, const path_char *path) {
    size_t len = strlen(path);
    return len <= INT_MAX && WSPutUTF8String(link, (const unsigned char *)path, (int)len);
}
#endif

/* Paths are string atoms, never interpolated into source or the launch command. */
static bool start(WSLINK link, const path_char *script, const path_char *connection) {
    return WSPutFunction(link, "EvaluatePacket", 1) &&
           WSPutFunction(link, "CompoundExpression", 2) &&
           WSPutFunction(link, "Set", 2) && WSPutSymbol(link, PRIVATE "connectionFile") &&
           put_path(link, connection) && WSPutFunction(link, "Get", 1) &&
           put_path(link, script) && WSEndPacket(link) && WSFlush(link);
}

static bool call(WSLINK link, const char *function) {
    return WSPutFunction(link, "EvaluatePacket", 1) && WSPutFunction(link, function, 0) &&
           WSEndPacket(link) && WSFlush(link);
}

/* At idle WSNextPacket blocks; only poll while executing. */
static enum phase receive(WSLINK link, bool executing) {
    bool sent = false;
    for (;;) {
        while (executing && !WSReady(link)) {
            if (WSError(link)) return FAILED;
            int interrupted = wait_interrupt(5);
            if (interrupted < 0) return FAILED;
            if (interrupted && !sent && !WSReady(link)) {
                if (!WSPutMessage(link, WSAbortMessage)) return FAILED;
                sent = true;
            }
        }
        int packet = WSNextPacket(link);
        if (!packet) return FAILED;
        if (packet == RETURNPKT) {
            const char *s;
            if (!WSGetString(link, &s)) return FAILED;
            enum phase phase = FAILED;
            if (!strcmp(s, "execute")) phase = EXECUTE;
            if (!strcmp(s, "comm")) phase = COMM;
            if (!strcmp(s, "done")) phase = DONE;
            if (!strcmp(s, "shutdown")) phase = SHUTDOWN;
            WSReleaseString(link, s);
            return WSNewPacket(link) ? phase : FAILED;
        }
        if (packet == TEXTPKT) {
            const unsigned char *s;
            int bytes, chars;
            if (!WSGetUTF8String(link, &s, &bytes, &chars)) return FAILED;
            fwrite(s, 1, (size_t)bytes, stderr);
            WSReleaseUTF8String(link, s, bytes);
        } else if (packet != MESSAGEPKT && packet != INPUTNAMEPKT) {
            fprintf(stderr, "Unexpected WSTP packet %d\n", packet);
            return FAILED;
        }
        if (!WSNewPacket(link)) return FAILED;
    }
}

static bool serve(WSLINK link, const path_char *script, const path_char *connection) {
    if (!WSActivate(link) || !start(link, script, connection)) return false;
    for (;;) {
        enum phase phase = receive(link, false);
        if (phase == SHUTDOWN) return true;
        if (phase != EXECUTE && phase != COMM) return false;
        /* The adapter hasn't published busy yet. Discard idle/stale interrupts. */
        int pending;
        while ((pending = wait_interrupt(0)) > 0) {}
        if (pending < 0) return false;
        if (!call(link, phase == COMM ? PRIVATE "dispatchComm" : PRIVATE "execute") ||
            receive(link, true) != DONE ||
            !call(link, PRIVATE "loop")) return false;
    }
}

#ifdef __linux__
/* WSTP can close the link before the Engine exits. Only WSTP spawns
 * children here; after deinitialization the launcher is their sole reaper.
 * Block before checking so an exit between waitpid and sigtimedwait wakes us. */
static bool wait_for_engine(void) {
    sigset_t exits;
    sigemptyset(&exits);
    sigaddset(&exits, SIGCHLD);
    struct timespec deadline;
    if (sigprocmask(SIG_BLOCK, &exits, NULL) || signal(SIGCHLD, SIG_DFL) == SIG_ERR ||
        clock_gettime(CLOCK_MONOTONIC, &deadline)) return false;
    deadline.tv_sec += 2;  /* Below jupyter_client's default 2.5 s before SIGTERM. */
    for (;;) {
        pid_t child = waitpid(-1, NULL, WNOHANG);
        if (child > 0) continue;
        if (child < 0 && errno != EINTR) return errno == ECHILD;

        struct timespec left;
        if (clock_gettime(CLOCK_MONOTONIC, &left)) return false;
        left.tv_sec = deadline.tv_sec - left.tv_sec;
        left.tv_nsec = deadline.tv_nsec - left.tv_nsec;
        if (left.tv_nsec < 0) {
            left.tv_sec--;
            left.tv_nsec += 1000000000L;
        }
        if (left.tv_sec < 0) {
            errno = ETIMEDOUT;
            return false;
        }
        if (sigtimedwait(&exits, NULL, &left) < 0 && errno != EAGAIN && errno != EINTR) return false;
    }
}
#endif

#ifdef _WIN32
int wmain(int argc, wchar_t **argv) {
#else
int main(int argc, char **argv) {
#endif
    if (argc != 3) {
        fprintf(stderr, "usage: launcher ADAPTER.wl CONNECTION.json\n");
        return EXIT_FAILURE;
    }
    if (!init_interrupts()) {
        fprintf(stderr, "Cannot initialize Jupyter interrupt handling\n");
        return EXIT_FAILURE;
    }
    WSENV env = WSInitialize(NULL);
    if (!env) return EXIT_FAILURE;
    char *args[] = {"launcher", "-linkmode", "launch", "-linkname", LYSITHEA_KERNEL_COMMAND, NULL};
    int error = 0;
    WSLINK link = WSOpenArgcArgv(env, 5, args, &error);
    bool ok = link && serve(link, argv[1], argv[2]);
    if (!ok) fprintf(stderr, "Wolfram adapter failed (WSTP error %d)\n", link ? WSError(link) : error);
    if (link) WSClose(link);
    WSDeinitialize(env);
#ifdef __linux__
    if (!wait_for_engine()) {
        if (errno == ETIMEDOUT) fprintf(stderr, "Wolfram Engine shutdown timed out\n");
        else perror("Waiting for Wolfram Engine");
        return EXIT_FAILURE;
    }
#endif
    return ok ? EXIT_SUCCESS : EXIT_FAILURE;
}
