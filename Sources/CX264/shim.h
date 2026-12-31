#include <stdint.h>
#include <x264.h>

/* x264_encoder_open is a macro, which Swift can't see. */
static inline x264_t *x264_open(x264_param_t *settings) { return x264_encoder_open(settings); }
