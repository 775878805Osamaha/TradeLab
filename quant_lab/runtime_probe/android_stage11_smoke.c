/* Offline CLI for an isolated Android NDK device smoke, not an APK. */
#define _POSIX_C_SOURCE 200809L
#include <stdio.h>
#include <stdlib.h>
#include <stdint.h>
#include <string.h>
#include <stdatomic.h>
#include <pthread.h>
#include <time.h>
#include "native.h"

#define MAX_FRAME (16u * 1024u * 1024u)

static int execute(const char *filename) {
    FILE *f = fopen(filename, "rb");
    if (!f) return TL_INVALID;
    uint8_t *data = malloc(MAX_FRAME + 1u);
    if (!data) {
        fclose(f);
        return TL_NOMEM;
    }
    size_t size = fread(data, 1, MAX_FRAME + 1u, f);
    int input_error = ferror(f);
    fclose(f);
    if (input_error || !size || size > MAX_FRAME) {
        free(data);
        return TL_INVALID;
    }
    struct tl_job *job = tl_job_new();
    if (!job) {
        free(data);
        return TL_NOMEM;
    }
    const uint8_t *output = NULL;
    size_t n = 0;
    int rc = tl_job_run(job, data, size, &output, &n);
    if (rc == TL_OK &&
        (!output || !n || fwrite(output, 1, n, stdout) != n ||
         fputc('\n', stdout) == EOF)) {
        rc = TL_RUNTIME;
    }
    if (rc == TL_OK) {
        /* One-shot ABI contract: the same completed job cannot be used again. */
        const uint8_t *next = output;
        size_t next_n = n;
        if (tl_job_run(job, data, size, &next, &next_n) != TL_INVALID ||
            next != NULL || next_n != 0) {
            rc = TL_RUNTIME;
        }
    }
    tl_job_free(job);
    free(data);
    return rc;
}

static int cancel_before_start(void) {
    struct tl_job *job = tl_job_new();
    if (!job) return TL_NOMEM;
    const uint8_t frame[] = "{}";
    const uint8_t *output = frame;
    size_t n = sizeof(frame);
    int ok = !tl_job_is_running(job) && tl_job_cancel(job) == TL_OK &&
        tl_job_run(job, frame, sizeof(frame) - 1u, &output, &n) == TL_CANCELLED &&
        output == NULL && n == 0 && !tl_job_is_running(job);
    tl_job_free(job);
    return ok ? TL_OK : TL_RUNTIME;
}

struct cancel_trial {
    struct tl_job *job;
    const uint8_t *data;
    size_t size;
    _Atomic int done;
    int rc;
    const uint8_t *output;
    size_t out_size;
};

static void *trial_run(void *arg) {
    struct cancel_trial *t = arg;
    t->rc = tl_job_run(t->job, t->data, t->size, &t->output, &t->out_size);
    atomic_store(&t->done, 1);
    return NULL;
}

static int cancel_in_flight(const char *filename) {
    FILE *f = fopen(filename, "rb");
    if (!f) return TL_INVALID;
    uint8_t *data = malloc(MAX_FRAME + 1u);
    if (!data) {
        fclose(f);
        return TL_NOMEM;
    }
    size_t n = fread(data, 1, MAX_FRAME + 1u, f);
    int error = ferror(f);
    fclose(f);
    if (error || !n || n > MAX_FRAME) {
        free(data);
        return TL_INVALID;
    }
    struct tl_job *job = tl_job_new();
    if (!job) {
        free(data);
        return TL_NOMEM;
    }
    struct cancel_trial t = {.job = job, .data = data, .size = n, .rc = TL_RUNTIME};
    atomic_init(&t.done, 0);
    pthread_t th;
    if (pthread_create(&th, NULL, trial_run, &t) != 0) {
        tl_job_free(job);
        free(data);
        return TL_RUNTIME;
    }
    int observed = 0;
    const struct timespec delay = { .tv_sec = 0, .tv_nsec = 1000000 };
    for (unsigned i = 0; i < 3000 && !atomic_load(&t.done); i++) {
        if (tl_job_is_running(job)) { observed = 1; break; }
        nanosleep(&delay, NULL);
    }
    int requested = tl_job_cancel(job);
    // Always join before release, including failure or timeout of observation.
    if (pthread_join(th, NULL) != 0) abort();
    int ok = observed && requested == TL_OK && t.rc == TL_CANCELLED &&
        t.output == NULL && t.out_size == 0 && !tl_job_is_running(job);
    tl_job_free(job);
    free(data);
    return ok ? TL_OK : TL_RUNTIME;
}

int main(int argc, char **argv) {
    if (argc < 4) {
        fputs("usage: smoke PYTHON_HOME MODULES FRAME [FRAME|-cancel|-cancel-in-flight FRAME ...]\n", stderr);
        return TL_INVALID;
    }
    if (tl_runtime_abi() != 1) return TL_RUNTIME;
    /* Caller owns the two trusted absolute installation paths. */
    int rc = tl_runtime_init(argv[1], argv[2]);
    if (rc != TL_OK) {
        fprintf(stderr, "runtime init failed: %d\n", rc);
        return rc;
    }
    for (int i = 3; i < argc; i++) {
        if (!strcmp(argv[i], "-cancel")) {
            rc = cancel_before_start();
        } else if (!strcmp(argv[i], "-cancel-in-flight")) {
            if (++i == argc) return TL_INVALID;
            rc = cancel_in_flight(argv[i]);
        } else {
            rc = execute(argv[i]);
        }
        if (rc != TL_OK) {
            fprintf(stderr, "frame %d transport failed: %d\n", i - 3, rc);
            return rc;
        }
    }
    return fflush(stdout) == 0 ? TL_OK : TL_RUNTIME;
}
