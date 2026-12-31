// The small part of the NDI runtime interface Feedline uses. The library itself is loaded at run
// time from a program that has it. NDI is a registered trademark of Vizrt NDI AB.
#pragma once
#include <stdbool.h>
#include <stdint.h>

typedef struct { const char *name; const char *address; } ndi_source;
typedef struct { bool show_local; const char *groups; const char *extra_ips; } ndi_find_settings;
typedef struct { ndi_source source; int color_format; int bandwidth; bool allow_fields; const char *name; } ndi_receive_settings;
typedef struct {
    int width, height;
    uint32_t fourcc;
    int rate_numerator, rate_denominator;
    float aspect;
    int frame_format;
    int64_t timecode;
    uint8_t *data;
    int stride;
    const char *metadata;
    int64_t timestamp;
} ndi_video;
typedef struct {
    int rate, channels, samples;
    int64_t timecode;
    /// One channel after the other, `stride` bytes apart.
    float *data;
    int stride;
    const char *metadata;
    int64_t timestamp;
} ndi_audio;

typedef bool (*ndi_initialize_fn)(void);
typedef void *(*ndi_find_create_fn)(const ndi_find_settings *);
typedef void (*ndi_destroy_fn)(void *);
typedef const ndi_source *(*ndi_find_sources_fn)(void *, uint32_t *);
typedef void *(*ndi_receive_create_fn)(const ndi_receive_settings *);
typedef int (*ndi_receive_capture_fn)(void *, ndi_video *, void *, void *, uint32_t);
typedef void (*ndi_receive_free_fn)(void *, const ndi_video *);
typedef void (*ndi_receive_free_audio_fn)(void *, const ndi_audio *);
