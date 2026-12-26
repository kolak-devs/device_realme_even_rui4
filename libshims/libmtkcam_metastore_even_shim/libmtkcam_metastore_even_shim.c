/*
 * Copyright (C) 2026 The LineageOS Project
 *
 * SPDX-License-Identifier: Apache-2.0
 *
 * Dual-handle dlsym dispatcher for libmtkcam_metastore.so.
 *
 * Routes EVEN/EVENC sensor-specific constructCust*Metadata_* lookups to the
 * stock realme even companion library (libmtkcam_metastore_even.so) while
 * keeping COMMON/DEVICE/AIDL lookups on the primary libmtkcam_metastore.so.
 *
 * Exported as "mydls" (exact 5-char replacement for "dlsym" in .dynstr).
 */

#define LOG_TAG "EvenMetaShim"

#include <android/log.h>
#include <dlfcn.h>
#include <pthread.h>
#include <string.h>

#define EVEN_METASTORE_LIB "libmtkcam_metastore_even.so"

static pthread_once_t g_init_once = PTHREAD_ONCE_INIT;
static void *g_even_handle = NULL;

static void init_even_handle(void) {
    g_even_handle = dlopen(EVEN_METASTORE_LIB, RTLD_GLOBAL);
    if (!g_even_handle) {
        __android_log_print(ANDROID_LOG_WARN, LOG_TAG,
                            "dlopen(%s) failed: %s", EVEN_METASTORE_LIB,
                            dlerror());
        return;
    }
    __android_log_print(ANDROID_LOG_INFO, LOG_TAG,
                        "Loaded %s (%p)", EVEN_METASTORE_LIB, g_even_handle);
}

void *mydls(void *orig_handle, const char *sym) {
    pthread_once(&g_init_once, init_even_handle);

    if (g_even_handle && sym &&
        (strstr(sym, "_EVEN_") || strstr(sym, "_EVENC_"))) {
        void *fn = dlsym(g_even_handle, sym);
        if (fn) {
            return fn;
        }
    }

    return dlsym(orig_handle, sym);
}
