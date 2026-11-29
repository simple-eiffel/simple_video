/* simple_video.h - video frames for Eiffel: open a video file, read its frames in order as
   32-bit BGRA pixels (top row first, alpha 255; Cairo's ARGB32 on a little-endian machine),
   seek, close. One C interface, three platforms:

     Windows  video_win.h    Media Foundation source reader, RGB32 through its video processor
     macOS    video_mac.h    AVFoundation AVAssetReader, 32BGRA (video_mac.m, built by make -C Clib)
     Linux    video_linux.h  FFmpeg's libavformat, libavcodec and libswscale

   The interface (every platform):

     void* svid_open (const void* path, int* width, int* height, double* duration, double* fps)
         path: wchar_t* on Windows, UTF-8 elsewhere (what NATIVE_STRING holds). NULL when the
         file cannot be opened or has no video the platform decodes. fps 0 when unknown.
     int svid_read (void* h, unsigned char* frame, double* seconds)
         The next frame, width * height * 4 bytes, tightly packed. 1 with its presentation
         time, 0 at the end, -1 on an error.
     int svid_seek (void* h, double seconds)
         Move so the next read starts at a key frame at or before `seconds'. 1, or 0 on failure.
     void svid_close (void* h)

   svid_scale, below, is the one scaler every platform uses, so a scaled frame is the same
   pixels everywhere.

   Copyright (c) 2026 Larry Rix - MIT License */

#ifndef SIMPLE_VIDEO_H
#define SIMPLE_VIDEO_H

#include <stdlib.h>
#include <string.h>

/* Copy a top-down BGRA frame of `l_sw' by `l_sh' pixels onto one of `l_dw' by `l_dh'.
   Shrinking averages every source pixel under the target pixel (a box filter); growing
   repeats the nearest source pixel. The same size is a plain copy. */
static void svid_scale(const unsigned char* l_src, int l_sw, int l_sh, unsigned char* l_dst, int l_dw, int l_dh) {
    int l_y, l_x;
    if (!l_src || !l_dst || l_sw <= 0 || l_sh <= 0 || l_dw <= 0 || l_dh <= 0) return;
    if (l_sw == l_dw && l_sh == l_dh) {
        memcpy(l_dst, l_src, (size_t)l_sw * l_sh * 4);
        return;
    }
    for (l_y = 0; l_y < l_dh; l_y++) {
        int l_y0 = (int)((long long)l_y * l_sh / l_dh);
        int l_y1 = (int)((long long)(l_y + 1) * l_sh / l_dh);
        unsigned char* l_out = l_dst + (size_t)l_y * l_dw * 4;
        if (l_y1 <= l_y0) l_y1 = l_y0 + 1;
        if (l_y1 > l_sh) l_y1 = l_sh;
        for (l_x = 0; l_x < l_dw; l_x++) {
            int l_x0 = (int)((long long)l_x * l_sw / l_dw);
            int l_x1 = (int)((long long)(l_x + 1) * l_sw / l_dw);
            unsigned int l_b = 0, l_g = 0, l_r = 0, l_n = 0;
            int l_yy, l_xx;
            if (l_x1 <= l_x0) l_x1 = l_x0 + 1;
            if (l_x1 > l_sw) l_x1 = l_sw;
            for (l_yy = l_y0; l_yy < l_y1; l_yy++) {
                const unsigned char* l_p = l_src + ((size_t)l_yy * l_sw + l_x0) * 4;
                for (l_xx = l_x0; l_xx < l_x1; l_xx++) {
                    l_b += l_p[0]; l_g += l_p[1]; l_r += l_p[2];
                    l_n++;
                    l_p += 4;
                }
            }
            l_out[0] = (unsigned char)((l_b + l_n / 2) / l_n);
            l_out[1] = (unsigned char)((l_g + l_n / 2) / l_n);
            l_out[2] = (unsigned char)((l_r + l_n / 2) / l_n);
            l_out[3] = 255;
            l_out += 4;
        }
    }
}

#if defined(__APPLE__)
#include "video_mac.h"
#elif defined(__linux__)
#include "video_linux.h"
#elif defined(_WIN32) || defined(EIF_WINDOWS)
#include "video_win.h"
#else
static void* svid_open(const void* l_path, int* l_w, int* l_h, double* l_d, double* l_fps) { (void)l_path; (void)l_w; (void)l_h; (void)l_d; (void)l_fps; return NULL; }
static int svid_read(void* l_h, unsigned char* l_f, double* l_s) { (void)l_h; (void)l_f; (void)l_s; return -1; }
static int svid_seek(void* l_h, double l_s) { (void)l_h; (void)l_s; return 0; }
static void svid_close(void* l_h) { (void)l_h; }
#endif

/* Seconds on a steady clock (never set back), for timing pictures against sound. */
#if defined(_WIN32) || defined(EIF_WINDOWS)
static double svid_now(void) {
    LARGE_INTEGER l_f, l_c;
    QueryPerformanceFrequency(&l_f);
    QueryPerformanceCounter(&l_c);
    return (double)l_c.QuadPart / (double)l_f.QuadPart;
}
#else
#include <time.h>
static double svid_now(void) {
    struct timespec l_t;
    clock_gettime(CLOCK_MONOTONIC, &l_t);
    return (double)l_t.tv_sec + (double)l_t.tv_nsec / 1.0e9;
}
#endif

#endif
