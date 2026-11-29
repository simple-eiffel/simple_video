/* video_win.h - simple_video on Windows: a Media Foundation source reader with its video
   processor on, asked for RGB32. Rows are copied through IMF2DBuffer when the buffer offers it
   (its pitch is the truth, padded or bottom-up), else from the contiguous buffer and the type's
   default stride. The picture is the type's minimum display aperture when it has one (a 184-row
   video may decode as 192 rows), else the whole frame.

   ISE builds C with _WIN32_WINNT/WINVER 0x0500, which hides the source reader; only the Media
   Foundation includes below see Windows 10 (the simple_audio 1.2.2 pattern). The started flag
   is __declspec(selectany): a static in a header would fork per generated C file.

   Media Foundation does not apply an MP4 edit list the way AVFoundation and FFmpeg do: a video
   with B-frames reached it two frames late (0.067 seconds at 30 a second, spike S5), and a video
   track that starts 0.1 seconds after its sound came out at 0.0 (2026-11-29). Its times do keep
   the file's spacing, so only the start is in doubt. svid_win_first_presentation reads, from the
   ISO base media boxes of MP4, M4V and MOV (moov/trak: edts/elst, mdia/mdhd, stbl/stts, ctts),
   when the first video picture is presented: the empty edits before the media, plus the earliest
   composition time of the first samples less the media time the first edit starts at. svid_open
   reads Media Foundation's time for the first picture and shifts every time by the difference,
   so times are presentation times, as AVFoundation and FFmpeg give them. Files without those
   boxes keep Media Foundation's times.

   One handle belongs to one thread: open, read, seek and close it from the same SCOOP processor.

   Copyright (c) 2026 Larry Rix - MIT License */

#ifndef SIMPLE_VIDEO_WIN_H
#define SIMPLE_VIDEO_WIN_H

#ifndef COBJMACROS
#define COBJMACROS
#endif

#include <windows.h>
#include <stdio.h>
#pragma push_macro("WINVER")
#pragma push_macro("_WIN32_WINNT")
#pragma push_macro("NTDDI_VERSION")
#undef WINVER
#undef _WIN32_WINNT
#undef NTDDI_VERSION
#define WINVER 0x0A00
#define _WIN32_WINNT 0x0A00
#define NTDDI_VERSION 0x0A000000
#include <mfapi.h>
#include <mfidl.h>
#include <mfreadwrite.h>
#include <mferror.h>
#pragma pop_macro("NTDDI_VERSION")
#pragma pop_macro("_WIN32_WINNT")
#pragma pop_macro("WINVER")

#pragma comment(lib, "mfplat.lib")
#pragma comment(lib, "mfreadwrite.lib")
#pragma comment(lib, "mfuuid.lib")
#pragma comment(lib, "ole32.lib")

typedef struct {
    IMFSourceReader* reader;
    int width;            /* the picture (the aperture) */
    int height;
    int frame_width;      /* the decoded frame, aperture included */
    int frame_height;
    int offset_x;         /* the aperture's top left inside the frame */
    int offset_y;
    int stride;           /* the default stride: negative when rows run bottom to top */
    double edit;          /* seconds to subtract from Media Foundation's times (the edit list) */
} svid_reader;

__declspec(selectany) volatile LONG svid_mf_started = 0;

static int svid_mf_start(void) {
    HRESULT l_hr = CoInitializeEx(NULL, COINIT_MULTITHREADED);
    (void)l_hr;   /* S_FALSE or RPC_E_CHANGED_MODE: COM is already up on this thread */
    if (InterlockedCompareExchange(&svid_mf_started, 1, 0) == 0) {
        if (FAILED(MFStartup(MF_VERSION, MFSTARTUP_LITE))) {
            InterlockedExchange(&svid_mf_started, 0);
            return 0;
        }
    }
    return 1;
}

/* ---- The edit list of an ISO base media file (MP4, M4V, MOV) ---- */

static unsigned long long svid_be(const unsigned char* l_p, int l_n) {
    unsigned long long l_v = 0;
    int l_i;
    for (l_i = 0; l_i < l_n; l_i++) l_v = (l_v << 8) | l_p[l_i];
    return l_v;
}

/* The next child box of type `l_type' in `l_data' (`l_size' bytes) from offset `*l_from': its body
   and body size, with `*l_from' moved past it; NULL when there is none. */
static const unsigned char* svid_box(const unsigned char* l_data, unsigned long long l_size, const char* l_type, unsigned long long* l_body_size, unsigned long long* l_from) {
    unsigned long long l_at = *l_from;
    while (l_at + 8 <= l_size) {
        unsigned long long l_box = svid_be(l_data + l_at, 4);
        unsigned long long l_head = 8;
        if (l_box == 1) {
            if (l_at + 16 > l_size) return NULL;
            l_box = svid_be(l_data + l_at + 8, 8);
            l_head = 16;
        } else if (l_box == 0) {
            l_box = l_size - l_at;
        }
        if (l_box < l_head || l_at + l_box > l_size) return NULL;
        if (memcmp(l_data + l_at + 4, l_type, 4) == 0) {
            *l_body_size = l_box - l_head;
            *l_from = l_at + l_box;
            return l_data + l_at + l_head;
        }
        l_at += l_box;
    }
    return NULL;
}

/* A full box's timescale (mvhd, mdhd): after version and flags, two times (4 or 8 bytes each). */
static unsigned long long svid_timescale(const unsigned char* l_body, unsigned long long l_size) {
    if (l_size < 4) return 0;
    if (l_body[0] == 1) return l_size >= 24 ? svid_be(l_body + 20, 4) : 0;
    return l_size >= 16 ? svid_be(l_body + 12, 4) : 0;
}

/* The earliest composition time, in media units, among the first `l_most' samples of a stbl box:
   decode times from stts plus offsets from ctts (version 1 offsets are signed). 0 without stts. */
static long long svid_first_composition(const unsigned char* l_stbl, unsigned long long l_stbl_size, int l_most) {
    unsigned long long l_size, l_from = 0, l_n, l_i, l_j;
    const unsigned char* l_stts = svid_box(l_stbl, l_stbl_size, "stts", &l_size, &l_from);
    const unsigned char* l_ctts;
    long long l_dts[64];
    long long l_best = 0;
    int l_count = 0, l_k, l_signed;
    if (l_most > 64) l_most = 64;
    if (!l_stts || l_size < 8) return 0;
    l_n = svid_be(l_stts + 4, 4);
    {
        long long l_t = 0;
        for (l_i = 0; l_i < l_n && 8 + (l_i + 1) * 8 <= l_size && l_count < l_most; l_i++) {
            unsigned long long l_run = svid_be(l_stts + 8 + l_i * 8, 4);
            long long l_delta = (long long)svid_be(l_stts + 12 + l_i * 8, 4);
            for (l_j = 0; l_j < l_run && l_count < l_most; l_j++) {
                l_dts[l_count++] = l_t;
                l_t += l_delta;
            }
        }
    }
    if (l_count == 0) return 0;
    l_from = 0;
    l_ctts = svid_box(l_stbl, l_stbl_size, "ctts", &l_size, &l_from);
    if (l_ctts && l_size >= 8) {
        int l_k2 = 0;
        l_signed = l_ctts[0] == 1;
        l_n = svid_be(l_ctts + 4, 4);
        for (l_i = 0; l_i < l_n && 8 + (l_i + 1) * 8 <= l_size && l_k2 < l_count; l_i++) {
            unsigned long long l_run = svid_be(l_ctts + 8 + l_i * 8, 4);
            unsigned int l_raw = (unsigned int)svid_be(l_ctts + 12 + l_i * 8, 4);
            long long l_offset = l_signed ? (long long)(int)l_raw : (long long)l_raw;
            for (l_j = 0; l_j < l_run && l_k2 < l_count; l_j++) l_dts[l_k2++] += l_offset;
        }
    }
    l_best = l_dts[0];
    for (l_k = 1; l_k < l_count; l_k++) if (l_dts[l_k] < l_best) l_best = l_dts[l_k];
    return l_best;
}

/* When the first video picture of the ISO base media file at `l_path' is presented, in seconds:
   1 with `*l_seconds', or 0 when the file has no moov box or no video track. */
static int svid_win_first_presentation(const wchar_t* l_path, double* l_seconds) {
    FILE* l_file = NULL;
    unsigned char l_head[16];
    unsigned char* l_moov = NULL;
    unsigned long long l_moov_size = 0, l_at = 0, l_box, l_head_size;
    unsigned long long l_size, l_from, l_movie_scale = 0;
    const unsigned char* l_body;
    int l_found = 0;
    *l_seconds = 0.0;
    if (_wfopen_s(&l_file, l_path, L"rb") != 0 || !l_file) return 0;
    for (;;) {   /* find the top-level moov box */
        if (_fseeki64(l_file, (long long)l_at, SEEK_SET) != 0 || fread(l_head, 1, 8, l_file) != 8) break;
        l_box = svid_be(l_head, 4);
        l_head_size = 8;
        if (l_box == 1) {
            if (fread(l_head + 8, 1, 8, l_file) != 8) break;
            l_box = svid_be(l_head + 8, 8);
            l_head_size = 16;
        }
        if (l_box < l_head_size && l_box != 0) break;
        if (memcmp(l_head + 4, "moov", 4) == 0) {
            if (l_box == 0 || l_box - l_head_size > 64ull * 1024 * 1024) break;
            l_moov_size = l_box - l_head_size;
            l_moov = (unsigned char*)malloc((size_t)l_moov_size);
            if (l_moov && fread(l_moov, 1, (size_t)l_moov_size, l_file) != (size_t)l_moov_size) {
                free(l_moov);
                l_moov = NULL;
            }
            break;
        }
        if (l_box == 0) break;
        l_at += l_box;
    }
    fclose(l_file);
    if (!l_moov) return 0;
    l_from = 0;
    l_body = svid_box(l_moov, l_moov_size, "mvhd", &l_size, &l_from);
    if (l_body) l_movie_scale = svid_timescale(l_body, l_size);
    l_from = 0;
    for (;;) {
        unsigned long long l_trak_size, l_mdia_size, l_minf_size, l_stbl_size, l_part_size, l_inner;
        const unsigned char* l_trak = svid_box(l_moov, l_moov_size, "trak", &l_trak_size, &l_from);
        const unsigned char* l_mdia;
        const unsigned char* l_minf;
        const unsigned char* l_stbl = NULL;
        const unsigned char* l_part;
        unsigned long long l_media_scale;
        long long l_media_start = 0;
        double l_empty = 0.0;
        long long l_first;
        if (!l_trak) break;
        l_inner = 0;
        l_mdia = svid_box(l_trak, l_trak_size, "mdia", &l_mdia_size, &l_inner);
        if (!l_mdia) continue;
        l_inner = 0;
        l_part = svid_box(l_mdia, l_mdia_size, "hdlr", &l_part_size, &l_inner);
        if (!l_part || l_part_size < 12 || memcmp(l_part + 8, "vide", 4) != 0) continue;
        l_inner = 0;
        l_part = svid_box(l_mdia, l_mdia_size, "mdhd", &l_part_size, &l_inner);
        l_media_scale = l_part ? svid_timescale(l_part, l_part_size) : 0;
        if (l_media_scale == 0) break;
        l_inner = 0;
        l_minf = svid_box(l_mdia, l_mdia_size, "minf", &l_minf_size, &l_inner);
        if (l_minf) {
            l_inner = 0;
            l_stbl = svid_box(l_minf, l_minf_size, "stbl", &l_stbl_size, &l_inner);
        }
        l_first = l_stbl ? svid_first_composition(l_stbl, l_stbl_size, 64) : 0;
        l_inner = 0;
        l_part = svid_box(l_trak, l_trak_size, "edts", &l_part_size, &l_inner);
        l_media_start = l_first;   /* no edit list: the media is presented from its first picture at 0 */
        if (l_part && l_movie_scale > 0) {
            unsigned long long l_elst_size, l_e = 0, l_count, l_i, l_entry;
            const unsigned char* l_elst = svid_box(l_part, l_part_size, "elst", &l_elst_size, &l_e);
            if (l_elst && l_elst_size >= 8) {
                int l_v1 = l_elst[0] == 1;
                l_count = svid_be(l_elst + 4, 4);
                l_entry = l_v1 ? 20 : 12;
                for (l_i = 0; l_i < l_count && 8 + (l_i + 1) * l_entry <= l_elst_size; l_i++) {
                    const unsigned char* l_p = l_elst + 8 + l_i * l_entry;
                    unsigned long long l_duration = l_v1 ? svid_be(l_p, 8) : svid_be(l_p, 4);
                    long long l_media = l_v1 ? (long long)svid_be(l_p + 8, 8) : (long long)(int)(unsigned int)svid_be(l_p + 4, 4);
                    if (l_media == -1) {
                        l_empty += (double)l_duration / (double)l_movie_scale;
                    } else {
                        l_media_start = l_media;
                        break;
                    }
                }
            }
        }
        *l_seconds = l_empty + (double)(l_first - l_media_start) / (double)l_media_scale;
        if (*l_seconds < 0.0) *l_seconds = l_empty;   /* pictures before the edit are not shown; the first shown starts it */
        l_found = 1;
        break;   /* the first video track decides */
    }
    free(l_moov);
    return l_found;
}

/* Read the frame size, aperture and stride of the reader's current type into `l_r'. 1 when usable. */
static int svid_win_take_type(svid_reader* l_r) {
    IMFMediaType* l_got = NULL;
    UINT64 l_packed = 0;
    UINT32 l_stride_u = 0;
    MFVideoArea l_area;
    UINT32 l_size = 0;
    if (FAILED(IMFSourceReader_GetCurrentMediaType(l_r->reader, (DWORD)MF_SOURCE_READER_FIRST_VIDEO_STREAM, &l_got))) return 0;
    if (FAILED(IMFMediaType_GetUINT64(l_got, &MF_MT_FRAME_SIZE, &l_packed))) { IMFMediaType_Release(l_got); return 0; }
    l_r->frame_width = (int)(l_packed >> 32);
    l_r->frame_height = (int)(l_packed & 0xFFFFFFFFu);
    l_r->width = l_r->frame_width;
    l_r->height = l_r->frame_height;
    l_r->offset_x = 0;
    l_r->offset_y = 0;
    if (SUCCEEDED(IMFMediaType_GetBlob(l_got, &MF_MT_MINIMUM_DISPLAY_APERTURE, (UINT8*)&l_area, sizeof(l_area), &l_size))
        && l_size == sizeof(l_area) && l_area.Area.cx > 0 && l_area.Area.cy > 0
        && l_area.OffsetX.value >= 0 && l_area.OffsetY.value >= 0
        && l_area.OffsetX.value + l_area.Area.cx <= l_r->frame_width
        && l_area.OffsetY.value + l_area.Area.cy <= l_r->frame_height) {
        l_r->offset_x = l_area.OffsetX.value;
        l_r->offset_y = l_area.OffsetY.value;
        l_r->width = (int)l_area.Area.cx;
        l_r->height = (int)l_area.Area.cy;
    }
    if (SUCCEEDED(IMFMediaType_GetUINT32(l_got, &MF_MT_DEFAULT_STRIDE, &l_stride_u))) {
        l_r->stride = (int)l_stride_u;
    } else {
        l_r->stride = -(l_r->frame_width * 4);   /* RGB32 without a stated stride: bottom-up */
    }
    IMFMediaType_Release(l_got);
    return l_r->width > 0 && l_r->height > 0;
}

static void* svid_open(const void* l_path, int* l_w, int* l_h, double* l_duration, double* l_fps) {
    svid_reader* l_r;
    IMFSourceReader* l_reader = NULL;
    IMFAttributes* l_attr = NULL;
    IMFMediaType* l_want = NULL;
    IMFMediaType* l_native = NULL;
    PROPVARIANT l_var;
    UINT64 l_rate = 0;
    if (!l_path || !svid_mf_start()) return NULL;
    *l_w = 0; *l_h = 0; *l_duration = 0.0; *l_fps = 0.0;
    if (FAILED(MFCreateAttributes(&l_attr, 2))) return NULL;
    IMFAttributes_SetUINT32(l_attr, &MF_SOURCE_READER_ENABLE_VIDEO_PROCESSING, TRUE);
    if (FAILED(MFCreateSourceReaderFromURL((const wchar_t*)l_path, l_attr, &l_reader))) {
        IMFAttributes_Release(l_attr);
        return NULL;
    }
    IMFAttributes_Release(l_attr);
    IMFSourceReader_SetStreamSelection(l_reader, (DWORD)MF_SOURCE_READER_ALL_STREAMS, FALSE);
    if (FAILED(IMFSourceReader_SetStreamSelection(l_reader, (DWORD)MF_SOURCE_READER_FIRST_VIDEO_STREAM, TRUE))) {
        IMFSourceReader_Release(l_reader);
        return NULL;
    }
    if (SUCCEEDED(IMFSourceReader_GetNativeMediaType(l_reader, (DWORD)MF_SOURCE_READER_FIRST_VIDEO_STREAM, 0, &l_native))) {
        if (SUCCEEDED(IMFMediaType_GetUINT64(l_native, &MF_MT_FRAME_RATE, &l_rate))) {
            UINT32 l_num = (UINT32)(l_rate >> 32), l_den = (UINT32)(l_rate & 0xFFFFFFFFu);
            if (l_num > 0 && l_den > 0) *l_fps = (double)l_num / (double)l_den;
        }
        IMFMediaType_Release(l_native);
    }
    if (FAILED(MFCreateMediaType(&l_want))) { IMFSourceReader_Release(l_reader); return NULL; }
    IMFMediaType_SetGUID(l_want, &MF_MT_MAJOR_TYPE, &MFMediaType_Video);
    IMFMediaType_SetGUID(l_want, &MF_MT_SUBTYPE, &MFVideoFormat_RGB32);
    if (FAILED(IMFSourceReader_SetCurrentMediaType(l_reader, (DWORD)MF_SOURCE_READER_FIRST_VIDEO_STREAM, NULL, l_want))) {
        IMFMediaType_Release(l_want);
        IMFSourceReader_Release(l_reader);
        return NULL;
    }
    IMFMediaType_Release(l_want);
    l_r = (svid_reader*)calloc(1, sizeof(svid_reader));
    if (!l_r) { IMFSourceReader_Release(l_reader); return NULL; }
    l_r->reader = l_reader;
    if (!svid_win_take_type(l_r)) {
        IMFSourceReader_Release(l_reader);
        free(l_r);
        return NULL;
    }
    PropVariantInit(&l_var);
    if (SUCCEEDED(IMFSourceReader_GetPresentationAttribute(l_reader, (DWORD)MF_SOURCE_READER_MEDIASOURCE, &MF_PD_DURATION, &l_var))) {
        if (l_var.vt == VT_UI8) *l_duration = (double)l_var.uhVal.QuadPart / 1.0e7;
        PropVariantClear(&l_var);
    }
    {   /* Media Foundation's time for the first picture, then back to the start */
        double l_present = 0.0;
        if (svid_win_first_presentation((const wchar_t*)l_path, &l_present)) {
            IMFSample* l_first = NULL;
            DWORD l_fi = 0, l_ff = 0;
            LONGLONG l_ft = 0;
            int l_tries;
            for (l_tries = 0; l_tries < 16; l_tries++) {
                if (FAILED(IMFSourceReader_ReadSample(l_reader, (DWORD)MF_SOURCE_READER_FIRST_VIDEO_STREAM, 0, &l_fi, &l_ff, &l_ft, &l_first))) break;
                if (l_ff & MF_SOURCE_READERF_CURRENTMEDIATYPECHANGED) svid_win_take_type(l_r);   /* the first sample can carry the real stride and aperture */
                if (l_ff & (MF_SOURCE_READERF_ENDOFSTREAM | MF_SOURCE_READERF_ERROR)) break;
                if (l_first) {
                    IMFSample_Release(l_first);
                    l_r->edit = (double)l_ft / 1.0e7 - l_present;
                    break;
                }
            }
            PropVariantInit(&l_var);
            l_var.vt = VT_I8;
            l_var.hVal.QuadPart = 0;
            IMFSourceReader_SetCurrentPosition(l_reader, &GUID_NULL, &l_var);
            PropVariantClear(&l_var);
        }
    }
    *l_w = l_r->width;
    *l_h = l_r->height;
    return l_r;
}

/* Copy the picture out of rows that start at `l_row0' and step by `l_pitch' bytes (negative: upward). */
static void svid_win_copy(const svid_reader* l_r, const BYTE* l_row0, LONG l_pitch, unsigned char* l_out) {
    int l_y, l_x;
    for (l_y = 0; l_y < l_r->height; l_y++) {
        const unsigned int* l_src = (const unsigned int*)(l_row0 + (LONG_PTR)(l_y + l_r->offset_y) * l_pitch) + l_r->offset_x;
        unsigned int* l_dst = (unsigned int*)(l_out + (size_t)l_y * l_r->width * 4);
        for (l_x = 0; l_x < l_r->width; l_x++) l_dst[l_x] = l_src[l_x] | 0xFF000000u;
    }
}

static int svid_read(void* l_handle, unsigned char* l_out, double* l_seconds) {
    svid_reader* l_r = (svid_reader*)l_handle;
    IMFSample* l_sample = NULL;
    IMFMediaBuffer* l_buffer = NULL;
    IMF2DBuffer* l_2d = NULL;
    BYTE* l_bytes = NULL;
    LONG l_pitch = 0;
    DWORD l_flags = 0, l_length = 0, l_index = 0;
    LONGLONG l_time = 0;
    int l_old_w, l_old_h, l_done = 0;
    if (!l_r || !l_out) return -1;
    for (;;) {
        l_sample = NULL;
        l_flags = 0;
        if (FAILED(IMFSourceReader_ReadSample(l_r->reader, (DWORD)MF_SOURCE_READER_FIRST_VIDEO_STREAM, 0,
                                              &l_index, &l_flags, &l_time, &l_sample))) return -1;
        if (l_flags & MF_SOURCE_READERF_CURRENTMEDIATYPECHANGED) {
            l_old_w = l_r->width; l_old_h = l_r->height;
            if (!svid_win_take_type(l_r) || l_r->width != l_old_w || l_r->height != l_old_h) {
                if (l_sample) IMFSample_Release(l_sample);
                return -1;   /* the picture changed size mid-stream */
            }
        }
        if (l_flags & MF_SOURCE_READERF_ENDOFSTREAM) {
            if (l_sample) IMFSample_Release(l_sample);
            return 0;
        }
        if (l_flags & MF_SOURCE_READERF_ERROR) {
            if (l_sample) IMFSample_Release(l_sample);
            return -1;
        }
        if (l_sample) break;
    }
    if (FAILED(IMFSample_GetBufferByIndex(l_sample, 0, &l_buffer))) { IMFSample_Release(l_sample); return -1; }
    if (SUCCEEDED(IMFMediaBuffer_QueryInterface(l_buffer, &IID_IMF2DBuffer, (void**)&l_2d))) {
        if (SUCCEEDED(IMF2DBuffer_Lock2D(l_2d, &l_bytes, &l_pitch))) {
            svid_win_copy(l_r, l_bytes, l_pitch, l_out);
            IMF2DBuffer_Unlock2D(l_2d);
            l_done = 1;
        }
        IMF2DBuffer_Release(l_2d);
    }
    if (!l_done) {
        IMFMediaBuffer_Release(l_buffer);
        l_buffer = NULL;
        if (SUCCEEDED(IMFSample_ConvertToContiguousBuffer(l_sample, &l_buffer))
            && SUCCEEDED(IMFMediaBuffer_Lock(l_buffer, &l_bytes, NULL, &l_length))) {
            int l_row_bytes = l_r->stride < 0 ? -l_r->stride : l_r->stride;
            if (l_length >= (DWORD)(l_row_bytes * l_r->frame_height)) {
                if (l_r->stride < 0) svid_win_copy(l_r, l_bytes + (size_t)(l_r->frame_height - 1) * l_row_bytes, -l_row_bytes, l_out);
                else svid_win_copy(l_r, l_bytes, l_row_bytes, l_out);
                l_done = 1;
            }
            IMFMediaBuffer_Unlock(l_buffer);
        }
    }
    if (l_buffer) IMFMediaBuffer_Release(l_buffer);
    IMFSample_Release(l_sample);
    if (!l_done) return -1;
    *l_seconds = (double)l_time / 1.0e7 - l_r->edit;
    return 1;
}

static int svid_seek(void* l_handle, double l_seconds) {
    svid_reader* l_r = (svid_reader*)l_handle;
    PROPVARIANT l_var;
    HRESULT l_hr;
    if (!l_r) return 0;
    if (l_seconds < 0.0) l_seconds = 0.0;
    PropVariantInit(&l_var);
    l_var.vt = VT_I8;
    l_seconds += l_r->edit;
    if (l_seconds < 0.0) l_seconds = 0.0;
    l_var.hVal.QuadPart = (LONGLONG)(l_seconds * 1.0e7);
    l_hr = IMFSourceReader_SetCurrentPosition(l_r->reader, &GUID_NULL, &l_var);
    PropVariantClear(&l_var);
    return SUCCEEDED(l_hr) ? 1 : 0;
}

static void svid_close(void* l_handle) {
    svid_reader* l_r = (svid_reader*)l_handle;
    if (!l_r) return;
    if (l_r->reader) IMFSourceReader_Release(l_r->reader);
    free(l_r);
}

#endif
