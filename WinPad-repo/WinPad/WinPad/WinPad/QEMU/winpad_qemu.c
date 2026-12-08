// Runs QEMU (built as a shared library by UTM's scripts) inside the app process.
// Approach follows UTM's UTMProcess/UTMQemuSystem (Apache-2.0).
#include "winpad_qemu.h"
#include <dlfcn.h>
#include <pthread.h>
#include <pthread/qos.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

typedef int (*qemu_init_fn)(int, const char **, const char **);
typedef void (*qemu_void_fn)(void);

extern char **environ;

static pthread_t g_thread;
static volatile int g_running = 0;
static void *g_handle = NULL;
static qemu_init_fn g_init;
static qemu_void_fn g_loop, g_cleanup;
static int g_argc = 0;
static char **g_argv = NULL;
static winpad_exit_cb g_cb = NULL;
static void *g_ctx = NULL;
static int g_atexit_registered = 0;

static void free_args(void) {
    if (!g_argv) return;
    for (int i = 0; i < g_argc; i++) free(g_argv[i]);
    free(g_argv);
    g_argv = NULL;
    g_argc = 0;
}

// QEMU calls exit() on fatal errors. Don't let it kill the whole app:
// if exit() is called from the QEMU thread, end only that thread.
static void winpad_atexit(void) {
    if (g_running && pthread_equal(pthread_self(), g_thread)) {
        g_running = 0;
        if (g_cb) g_cb(-1, 1, g_ctx);
        pthread_exit(NULL);
    }
}

static void *qemu_thread_main(void *unused) {
    (void)unused;
    int status = g_init(g_argc, (const char **)g_argv, (const char **)environ);
    if (status == 0) {
        g_loop();
        g_cleanup();
    }
    g_running = 0;
    dlclose(g_handle);
    g_handle = NULL;
    free_args();
    if (g_cb) g_cb(status, 0, g_ctx);
    return NULL;
}

int winpad_qemu_running(void) { return g_running; }

int winpad_qemu_start(const char *dylib_path, int argc, const char *const *argv,
                      winpad_exit_cb cb, void *ctx, char *err, size_t errlen) {
    if (g_running) {
        snprintf(err, errlen, "QEMU уже запущен");
        return -1;
    }
    g_handle = dlopen(dylib_path, RTLD_LOCAL | RTLD_NOW);
    if (!g_handle) {
        snprintf(err, errlen, "dlopen: %s", dlerror());
        return -1;
    }
    g_init = (qemu_init_fn)dlsym(g_handle, "qemu_init");
    g_loop = (qemu_void_fn)dlsym(g_handle, "qemu_main_loop");
    g_cleanup = (qemu_void_fn)dlsym(g_handle, "qemu_cleanup");
    if (!g_init || !g_loop || !g_cleanup) {
        snprintf(err, errlen, "В фреймворке нет qemu_init/qemu_main_loop/qemu_cleanup");
        dlclose(g_handle);
        g_handle = NULL;
        return -1;
    }
    free_args();
    g_argv = calloc((size_t)argc + 1, sizeof(char *));
    for (int i = 0; i < argc; i++) g_argv[i] = strdup(argv[i]);
    g_argc = argc;
    g_cb = cb;
    g_ctx = ctx;
    if (!g_atexit_registered) {
        atexit(winpad_atexit);
        g_atexit_registered = 1;
    }

    pthread_attr_t attr;
    pthread_attr_init(&attr);
    pthread_attr_set_qos_class_np(&attr, QOS_CLASS_USER_INTERACTIVE, 0);
    pthread_attr_setstacksize(&attr, 8 * 1024 * 1024);
    g_running = 1;
    int rc = pthread_create(&g_thread, &attr, qemu_thread_main, NULL);
    pthread_attr_destroy(&attr);
    if (rc != 0) {
        g_running = 0;
        snprintf(err, errlen, "pthread_create: %d", rc);
        dlclose(g_handle);
        g_handle = NULL;
        return -1;
    }
    return 0;
}

void winpad_redirect_logs(const char *path) {
    FILE *f = freopen(path, "a", stderr);
    if (f) {
        setvbuf(stderr, NULL, _IONBF, 0);
        dup2(fileno(stderr), fileno(stdout));
    }
}

// CS_DEBUGGED is set once a debugger (Xcode, StikDebug, SideStore "Enable JIT") has attached:
// that is what actually allows executable memory for JIT on stock iOS.
extern int csops(pid_t pid, unsigned int ops, void *useraddr, size_t usersize);
int winpad_cs_debugged(void) {
    int flags = 0;
    return csops(getpid(), 0, &flags, sizeof(flags)) == 0 && (flags & 0x10000000) != 0;
}
