/* video_mac.h - simple_video on macOS: the four calls, built from video_mac.m (AVFoundation's
   AVAssetReader asked for 32BGRA) into video_mac.o by `make -C Clib'. simple_video.ecf links
   the object and the AVFoundation, CoreMedia, CoreVideo and Foundation frameworks.

   Copyright (c) 2026 Larry Rix - MIT License */

#ifndef SIMPLE_VIDEO_MAC_H
#define SIMPLE_VIDEO_MAC_H

void* svid_open(const void* l_path, int* l_w, int* l_h, double* l_duration, double* l_fps);
int svid_read(void* l_handle, unsigned char* l_out, double* l_seconds);
int svid_seek(void* l_handle, double l_seconds);
void svid_close(void* l_handle);

#endif
