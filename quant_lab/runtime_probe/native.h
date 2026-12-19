#ifndef TRADELAB_RUNTIME_PROBE_NATIVE_H
#define TRADELAB_RUNTIME_PROBE_NATIVE_H

#include <stddef.h>
#include <stdint.h>

#if defined(__GNUC__)
#define TL_API __attribute__((visibility("default")))
#else
#define TL_API
#endif
#ifdef __cplusplus
extern "C" {
#endif

struct tl_job;
struct tl_replay;

enum tl_status {
    TL_OK = 0,         /* Check the wire response's own "ok" before using it. */
    TL_INVALID = 1,    /* Bad argument or repeated run. */
    TL_CANCELLED = 2,  /* No response was published. */
    TL_RUNTIME = 3,    /* Interpreter initialization or transport failed. */
    TL_NOMEM = 4,
    /* Embedded Replay only. No output buffer is published on these failures. */
    TL_REPLAY_NATIVE_IMPORT = 5,
    TL_REPLAY_PRIVATE_DIRECTORY = 6,
    TL_REPLAY_STORE = 7,
    TL_REPLAY_DISPATCH = 8
};

/* Call once before creating jobs, on trusted host-provided installation paths.
 * When already called from an initialized Python host, pass NULL, NULL.
 * Otherwise home and modules must be absolute; modules contains runtime_probe/.
 * A standalone interpreter remains initialized for the process lifetime. */
TL_API int tl_runtime_init(const char *home, const char *modules);
TL_API uint32_t tl_runtime_abi(void);
TL_API struct tl_job *tl_job_new(void);
TL_API int tl_job_is_running(const struct tl_job *job);
/* Non-final closed-bar acknowledgements only; zero outside a running job. */
TL_API uint32_t tl_job_processed(const struct tl_job *job);
TL_API int tl_job_cancel(struct tl_job *job);

#ifdef TL_ENABLE_HOST_BACKTEST_CONTROL
/* Optional isolated host experiment; not exported by production ABI1 builds.
 * Token is zero before the first admitted progress or after retirement.
 * Caller must keep the exact job alive until all control calls and its run
 * have joined. Cancellation remains irreversible and takes precedence. */
TL_API uint64_t tl_job_backtest_control_token(const struct tl_job *job);
TL_API int tl_job_set_backtest_paused(struct tl_job *job, uint64_t token, int paused);
/* Observed worker state: 0 unavailable, 1 running, 2 pause requested,
 * 3 paused at a worker boundary, 4 resume requested. */
TL_API int tl_job_backtest_pause_state(const struct tl_job *job, uint64_t token);
#endif

/* One call per job; call from a background isolate, never the UI thread.
 * Request/response are independent of the Python allocator. Request must remain
 * valid for the call. Output buffer belongs to job, valid until tl_job_free.
 * Cross-thread cancellation is supported. Before freeing a job, join its run
 * and ensure no cancellation or status calls can still reference it. */
TL_API int tl_job_run(struct tl_job *job, const uint8_t *request, size_t size,
                      const uint8_t **output, size_t *output_size);
TL_API void tl_job_free(struct tl_job *job);

#ifdef TL_ENABLE_EMBEDDED_REPLAY
/* Optional preview-only, in-process Replay state. No network, disk store or
 * path can be enabled by requests. Join all calls before free. */
TL_API struct tl_replay *tl_replay_new(void);
TL_API int tl_replay_run(struct tl_replay *replay, struct tl_job *job,
                         const uint8_t *request, size_t size,
                         const uint8_t **output, size_t *output_size);
TL_API void tl_replay_free(struct tl_replay *replay);
#endif

#ifdef __cplusplus
}
#endif
#endif
