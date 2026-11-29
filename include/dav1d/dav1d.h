/* SPDX-License-Identifier: Apache-2.0
 * Copyright (c) 2026 buntatoes
 *
 * Tumbler independent AV1 decoder (C-ABI compatibility layer, not affiliated with VideoLAN or dav1d).
 */
#ifndef TUMBLER_DAV1D_H
#define TUMBLER_DAV1D_H

#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

typedef struct Dav1dContext Dav1dContext;

typedef struct Dav1dSettings {
    int n_threads;
    int max_frame_delay;
    int apply_grain;
    int operating_point;
    int all_layers;
    unsigned frame_size_limit;
    int strict_std_compliance;
    int output_invisible_frames;
    unsigned inloop_filters;
    unsigned decode_frame_type;
} Dav1dSettings;

typedef struct Dav1dData {
    const uint8_t *data;
    size_t sz;
    void *ref;
    int64_t m_timestamp;
    int64_t m_duration;
    int64_t m_offset;
    size_t m_size;
    void *m_user_data;
} Dav1dData;

typedef struct Dav1dPicture {
    void *seq_hdr;
    void *frame_hdr;
    void *data[3];
    ptrdiff_t stride[2];
    int width;
    int height;
    int bpc;
} Dav1dPicture;

const char *dav1d_version(void);
void dav1d_default_settings(Dav1dSettings *s);
int dav1d_open(Dav1dContext **c_out, const Dav1dSettings *s);
void dav1d_close(Dav1dContext **c_out);
void dav1d_flush(Dav1dContext *c);
int dav1d_send_data(Dav1dContext *c, Dav1dData *in_data);
int dav1d_get_picture(Dav1dContext *c, Dav1dPicture *out);
void dav1d_picture_unref(Dav1dPicture *p);
void dav1d_data_unref(Dav1dData *d);

#ifdef __cplusplus
}
#endif

#endif /* TUMBLER_DAV1D_H */
