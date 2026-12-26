#pragma once

/* Only the WSTP owner thread may send an abort. Waits return 1 for an
 * interrupt, 0 for a timeout and -1 for an error. Never poll while idle. */
#ifdef _WIN32
#include <windows.h>
#include <stdint.h>
#include <stdlib.h>

static HANDLE interrupt_event;

static bool init_interrupts(void) {
    /* jupyter_client passes an inherited, auto-reset event, not SIGINT. */
    const char *value = getenv("JPY_INTERRUPT_EVENT");
    if (!value || !*value) return false;
    char *end;
    uintptr_t handle = (uintptr_t)strtoull(value, &end, 10);
    if (!handle || *end) return false;
    interrupt_event = (HANDLE)handle;
    return SetHandleInformation(interrupt_event, HANDLE_FLAG_INHERIT, 0) != 0;
}

static int wait_interrupt(unsigned ms) {
    switch (WaitForSingleObject(interrupt_event, ms)) {
        case WAIT_OBJECT_0: return 1;
        case WAIT_TIMEOUT: return 0;
        default: return -1;
    }
}
#else
#include <errno.h>
#include <signal.h>
#include <time.h>

static sigset_t interrupts;

static bool init_interrupts(void) {
    /* Block before WSTP creates threads and the child. The kernel's own
     * terminal handler would exit and destroy the session on group SIGINT. */
    sigemptyset(&interrupts);
    sigaddset(&interrupts, SIGINT);
    return sigprocmask(SIG_BLOCK, &interrupts, NULL) == 0;
}

static inline int wait_interrupt(unsigned ms) {
    struct timespec timeout = {.tv_nsec = ms * 1000000L};
#ifdef __APPLE__
    /* Darwin lacks sigtimedwait. SIGINT stays blocked in every thread, so
     * only this thread can consume a pending signal with sigwait. */
    if (ms && nanosleep(&timeout, NULL) && errno != EINTR) return -1;
    sigset_t pending;
    if (sigpending(&pending)) return -1;
    if (!sigismember(&pending, SIGINT)) return 0;
    int sig;
    return sigwait(&interrupts, &sig) == 0 ? 1 : -1;
#else
    int sig = sigtimedwait(&interrupts, NULL, &timeout);
    if (sig < 0 && errno != EAGAIN && errno != EINTR) return -1;
    return sig == SIGINT;
#endif
}
#endif
