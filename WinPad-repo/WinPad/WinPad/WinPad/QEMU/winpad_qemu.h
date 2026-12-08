#ifndef winpad_qemu_h
#define winpad_qemu_h

#include <stddef.h>

/// Called on the QEMU thread when QEMU stops.
/// status: qemu_init result (0 = ok). fatal: 1 if QEMU called exit() (app must be restarted before next run).
typedef void (*winpad_exit_cb)(int status, int fatal, void *ctx);

/// Loads the QEMU framework and runs it on its own thread. Returns 0 on success, otherwise writes an error to err.
int winpad_qemu_start(const char *dylib_path, int argc, const char *const *argv,
                      winpad_exit_cb cb, void *ctx, char *err, size_t errlen);

/// 1 while QEMU is running.
int winpad_qemu_running(void);

/// Redirects stdout/stderr (QEMU messages) to a log file.
void winpad_redirect_logs(const char *path);

/// 1 if a debugger has attached (JIT allowed on stock iOS).
int winpad_cs_debugged(void);

#endif
