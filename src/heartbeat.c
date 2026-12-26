// A Jupyter heartbeat must keep running even while WolframKernel is evaluating.
#include <WolframLibrary.h>
#include <errno.h>
#include <stdio.h>
#include <zmq.h>
#ifndef _WIN32
#include <pthread.h>
#endif

static void *context;
#ifdef _WIN32
static void *worker;
static void echo(void *socket) {
#else
static pthread_t worker;
static void *echo(void *socket) {
#endif
    for (;;) {
        zmq_msg_t msg;
        if (zmq_msg_init(&msg) != 0) break;
        int rc;
        do rc = zmq_msg_recv(&msg, socket, 0); while (rc < 0 && errno == EINTR);
        if (rc >= 0) {
            int flags = zmq_msg_more(&msg) ? ZMQ_SNDMORE : 0;
            do rc = zmq_msg_send(&msg, socket, flags); while (rc < 0 && errno == EINTR);
        }
        zmq_msg_close(&msg);
        if (rc < 0) break;
    }
    zmq_close(socket);
#ifndef _WIN32
    return NULL;
#endif
}

static int start_worker(void *socket) {
#ifdef _WIN32
    worker = zmq_threadstart(echo, socket);
    return worker == NULL;
#else
    return pthread_create(&worker, NULL, echo, socket);
#endif
}

DLLEXPORT mint WolframLibrary_getVersion(void) { return WolframLibraryVersion; }
DLLEXPORT int WolframLibrary_initialize(WolframLibraryData lib) { (void)lib; return 0; }
DLLEXPORT void WolframLibrary_uninitialize(WolframLibraryData lib) {
    (void)lib;
    if (context) {
        zmq_ctx_shutdown(context);
#ifdef _WIN32
        zmq_threadclose(worker);
#else
        pthread_join(worker, NULL);
#endif
        zmq_ctx_term(context);
        context = NULL;
    }
}

DLLEXPORT int startHeartbeat(WolframLibraryData lib, mint n, MArgument *args, MArgument result) {
    (void)lib;
    if (n != 1 || context) return LIBRARY_FUNCTION_ERROR;
    mint port = MArgument_getInteger(args[0]);
    if (port < 1 || port > 65535) return LIBRARY_FUNCTION_ERROR;
    char address[32];
    snprintf(address, sizeof address, "tcp://127.0.0.1:%d", (int)port);
    void *ctx = zmq_ctx_new();
    if (!ctx) return LIBRARY_FUNCTION_ERROR;
    void *socket = zmq_socket(ctx, ZMQ_REP);
    const int linger = 0;
    if (!socket || zmq_setsockopt(socket, ZMQ_LINGER, &linger, sizeof linger) ||
        zmq_bind(socket, address) || start_worker(socket)) {
        if (socket) zmq_close(socket);
        zmq_ctx_term(ctx);
        return LIBRARY_FUNCTION_ERROR;
    }
    context = ctx;
    MArgument_setInteger(result, 1);
    return LIBRARY_NO_ERROR;
}
