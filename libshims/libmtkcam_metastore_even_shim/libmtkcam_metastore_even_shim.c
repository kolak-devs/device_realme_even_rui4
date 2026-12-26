/*
 * Copyright (C) 2026 The LineageOS Project
 *
 * SPDX-License-Identifier: Apache-2.0
 *
 * Dual-handle dlsym dispatcher for libmtkcam_metastore.so.
 *
 * 1. Routes EVEN/EVENC sensor-specific constructCust*Metadata_* lookups to the
 *    stock realme even companion library (libmtkcam_metastore_even.so) while
 *    keeping COMMON/DEVICE/AIDL lookups on the primary libmtkcam_metastore.so.
 * 2. Wraps constructCustStaticMetadata_PLATFORM_PROJECT_SENSOR_DRVNAME_EVEN_SHINETECH_MAIN_S5KJN103
 *    to expose native 50MP (8160x6144) JPEG output via 0xd0003 and 0xd001d,
 *    and RAW_SENSOR (32) output via 0xd001d for Pro mode DNG capture.
 * 3. Strips SYSTEM_CAMERA from Macro OV02B10 so Aperture and third-party camera
 *    apps can open it directly.
 *
 * Exported as "mydls" (exact 5-char replacement for "dlsym" in .dynstr).
 */

#define LOG_TAG "EvenMetaShim"

#include <android/log.h>
#include <dlfcn.h>
#include <pthread.h>
#include <string.h>

#define EVEN_METASTORE_LIB "libmtkcam_metastore_even.so"
#define EVEN_S5KJN103_PROJECT_SYM \
    "constructCustStaticMetadata_PLATFORM_PROJECT_SENSOR_DRVNAME_EVEN_SHINETECH_MAIN_S5KJN103"
#define EVENC_MACRO_OV02B10_PROJECT_SYM \
    "constructCustStaticMetadata_PLATFORM_PROJECT_SENSOR_DRVNAME_EVENC_SHENGTAI_MACRO_OV02B10"
#define EVEN_MACRO_OV02B10_PROJECT_SYM \
    "constructCustStaticMetadata_PLATFORM_PROJECT_SENSOR_DRVNAME_EVEN_SHENGTAI_MACRO_OV02B10"

#define TAG_REQUEST_AVAIL_CAPS        0xc000cu
#define TAG_SCALER_AVAIL_JPEG_SIZES   0xd0003u
#define TAG_SCALER_AVAIL_CFG_WITH_DUR 0xd001du
#define CAP_SYSTEM_CAMERA             14u

typedef struct { char b[64]; } IEntry;
typedef struct { int w; int h; } MSize;
typedef void (*cust_meta_fn_t)(void *meta);

extern IEntry _ZNK5NSCam9IMetadata8entryForEji(void *m, unsigned int t, int ta);
extern void _ZN5NSCam9IMetadata6IEntryC1Ej(void *e, unsigned int t);
extern void _ZN5NSCam9IMetadata6IEntryD1Ev(void *e);
extern unsigned int _ZNK5NSCam9IMetadata6IEntry5countEv(void *e);
extern int _ZN5NSCam9IMetadata6updateEjRKNS0_6IEntryE(void *m, unsigned int t, const void *e);
extern void _ZN5NSCam9IMetadata6IEntry9push_backERKlNS_9Type2TypeIlEE(void *e, const long *v);
extern void _ZN5NSCam9IMetadata6IEntry9push_backERKNS_5MSizeENS_9Type2TypeIS2_EE(void *e, const MSize *v);
extern unsigned char _ZNK5NSCam9IMetadata6IEntry6itemAtEjNS_9Type2TypeIhEE(void *e, unsigned int i);
extern int _ZN5NSCam9IMetadata6IEntry8removeAtEj(void *e, unsigned int i);

static pthread_once_t g_init_once = PTHREAD_ONCE_INIT;
static void *g_even_handle = NULL;
static cust_meta_fn_t g_orig_project_fn = NULL;
static cust_meta_fn_t g_orig_macro_evenc_fn = NULL;
static cust_meta_fn_t g_orig_macro_even_fn = NULL;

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

static void strip_system_camera(void *meta) {
    IEntry e = _ZNK5NSCam9IMetadata8entryForEji(meta, TAG_REQUEST_AVAIL_CAPS, 0);
    unsigned int cnt = _ZNK5NSCam9IMetadata6IEntry5countEv(&e);
    int removed = 0;

    for (int i = (int)cnt - 1; i >= 0; i--) {
        if (_ZNK5NSCam9IMetadata6IEntry6itemAtEjNS_9Type2TypeIhEE(&e, (unsigned int)i) ==
            CAP_SYSTEM_CAMERA) {
            _ZN5NSCam9IMetadata6IEntry8removeAtEj(&e, (unsigned int)i);
            removed++;
        }
    }

    if (removed) {
        _ZN5NSCam9IMetadata6updateEjRKNS0_6IEntryE(meta, TAG_REQUEST_AVAIL_CAPS, &e);
    }
    _ZN5NSCam9IMetadata6IEntryD1Ev(&e);
}

static void wrapped_macro_evenc(void *meta) {
    if (g_orig_macro_evenc_fn) {
        g_orig_macro_evenc_fn(meta);
    }
    strip_system_camera(meta);
}

static void wrapped_macro_even(void *meta) {
    if (g_orig_macro_even_fn) {
        g_orig_macro_even_fn(meta);
    }
    strip_system_camera(meta);
}

static void wrapped_project_s5kjn103(void *meta) {
    if (g_orig_project_fn) {
        g_orig_project_fn(meta);
    }

    /* Expose 8160x6144 in android.scaler.availableJpegSizes (0xd0003) */
    MSize sz = { 8160, 6144 };
    IEntry ej;
    _ZN5NSCam9IMetadata6IEntryC1Ej(&ej, TAG_SCALER_AVAIL_JPEG_SIZES);
    _ZN5NSCam9IMetadata6IEntry9push_backERKNS_5MSizeENS_9Type2TypeIS2_EE(&ej, &sz);
    _ZN5NSCam9IMetadata6updateEjRKNS0_6IEntryE(meta, TAG_SCALER_AVAIL_JPEG_SIZES, &ej);
    _ZN5NSCam9IMetadata6IEntryD1Ev(&ej);

    /* Append JPEG (33) 8160x6144 and RAW_SENSOR (32) OUTPUT (0) to 0xd001d
     * (fmt, w, h, dir, min_dur_ns, stall_dur_ns) */
    IEntry e_1d = _ZNK5NSCam9IMetadata8entryForEji(meta, TAG_SCALER_AVAIL_CFG_WITH_DUR, 0);
    unsigned int c1d = _ZNK5NSCam9IMetadata6IEntry5countEv(&e_1d);
    if (c1d > 0 && (c1d % 6) == 0) {
        const long tuples[][6] = {
            { 33L, 8160L, 6144L, 0L, 100000000L, 100000000L },
            { 32L, 2040L, 1536L, 0L,  66666667L,  66666667L },
        };
        for (size_t t = 0; t < sizeof(tuples) / sizeof(tuples[0]); t++) {
            for (int i = 0; i < 6; i++) {
                _ZN5NSCam9IMetadata6IEntry9push_backERKlNS_9Type2TypeIlEE(&e_1d, &tuples[t][i]);
            }
        }
        _ZN5NSCam9IMetadata6updateEjRKNS0_6IEntryE(meta, TAG_SCALER_AVAIL_CFG_WITH_DUR, &e_1d);
    }
    _ZN5NSCam9IMetadata6IEntryD1Ev(&e_1d);
}

void *mydls(void *orig_handle, const char *sym) {
    pthread_once(&g_init_once, init_even_handle);

    if (g_even_handle && sym) {
        if (strcmp(sym, EVEN_S5KJN103_PROJECT_SYM) == 0) {
            void *fn = dlsym(g_even_handle, sym);
            if (fn) {
                g_orig_project_fn = (cust_meta_fn_t)fn;
                return (void *)wrapped_project_s5kjn103;
            }
        }
        if (strcmp(sym, EVENC_MACRO_OV02B10_PROJECT_SYM) == 0) {
            void *fn = dlsym(g_even_handle, sym);
            if (fn) {
                g_orig_macro_evenc_fn = (cust_meta_fn_t)fn;
                return (void *)wrapped_macro_evenc;
            }
        }
        if (strcmp(sym, EVEN_MACRO_OV02B10_PROJECT_SYM) == 0) {
            void *fn = dlsym(g_even_handle, sym);
            if (fn) {
                g_orig_macro_even_fn = (cust_meta_fn_t)fn;
                return (void *)wrapped_macro_even;
            }
        }
        if (strstr(sym, "_EVEN_") || strstr(sym, "_EVENC_")) {
            void *fn = dlsym(g_even_handle, sym);
            if (fn) {
                return fn;
            }
        }
    }

    return dlsym(orig_handle, sym);
}
