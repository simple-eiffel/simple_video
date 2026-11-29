/* video_linux.h - simple_video on Linux: FFmpeg's libavformat opens the file, libavcodec decodes
   the best video stream (its own threads), libswscale turns each picture into BGRA at its own
   size. Times are presentation times on the file's clock: the frame's best-effort timestamp (the
   demuxer applies an MP4 edit list) less the file's start time, which is the earliest stream's,
   so a video track that starts after its sound keeps that gap, as on Windows and macOS.

   Link: -lavformat -lavcodec -lswscale -lavutil (simple_video.ecf). Ubuntu packages:
   libavformat-dev libavcodec-dev libswscale-dev libavutil-dev.

   Copyright (c) 2026 Larry Rix - MIT License */

#ifndef SIMPLE_VIDEO_LINUX_H
#define SIMPLE_VIDEO_LINUX_H

#include <libavformat/avformat.h>
#include <libavcodec/avcodec.h>
#include <libswscale/swscale.h>
#include <libavutil/imgutils.h>

typedef struct {
    AVFormatContext* format;
    AVCodecContext* codec;
    struct SwsContext* sws;
    AVPacket* packet;
    AVFrame* frame;
    int stream;
    int width;
    int height;
    double time_base;
    double start;        /* the file's start time in seconds (0 when unknown) */
    int draining;        /* the file has ended; the decoder is giving up what it holds */
    uint8_t* bgra[4];    /* swscale's target: its own aligned, padded rows (it may write past a */
    int bgra_stride[4];  /* row's end when the rows are not), copied out tightly packed */
} svid_reader;

static void svid_close(void* l_handle) {
    svid_reader* l_r = (svid_reader*)l_handle;
    if (!l_r) return;
    if (l_r->sws) sws_freeContext(l_r->sws);
    if (l_r->bgra[0]) av_freep(&l_r->bgra[0]);
    if (l_r->frame) av_frame_free(&l_r->frame);
    if (l_r->packet) av_packet_free(&l_r->packet);
    if (l_r->codec) avcodec_free_context(&l_r->codec);
    if (l_r->format) avformat_close_input(&l_r->format);
    free(l_r);
}

static void* svid_open(const void* l_path, int* l_w, int* l_h, double* l_duration, double* l_fps) {
    svid_reader* l_r;
    const AVCodec* l_decoder = NULL;
    AVStream* l_st;
    int l_index;
    if (!l_path) return NULL;
    *l_w = 0; *l_h = 0; *l_duration = 0.0; *l_fps = 0.0;
    av_log_set_level(AV_LOG_QUIET);
    l_r = (svid_reader*)calloc(1, sizeof(svid_reader));
    if (!l_r) return NULL;
    if (avformat_open_input(&l_r->format, (const char*)l_path, NULL, NULL) < 0) { free(l_r); return NULL; }
    if (avformat_find_stream_info(l_r->format, NULL) < 0) { svid_close(l_r); return NULL; }
    l_index = av_find_best_stream(l_r->format, AVMEDIA_TYPE_VIDEO, -1, -1, &l_decoder, 0);
    if (l_index < 0 || !l_decoder) { svid_close(l_r); return NULL; }
    l_st = l_r->format->streams[l_index];
    if (l_st->disposition & AV_DISPOSITION_ATTACHED_PIC) { svid_close(l_r); return NULL; }   /* cover art, not video */
    l_r->stream = l_index;
    l_r->codec = avcodec_alloc_context3(l_decoder);
    if (!l_r->codec || avcodec_parameters_to_context(l_r->codec, l_st->codecpar) < 0) { svid_close(l_r); return NULL; }
    l_r->codec->thread_count = 0;   /* as many as the machine suggests */
    if (avcodec_open2(l_r->codec, l_decoder, NULL) < 0) { svid_close(l_r); return NULL; }
    l_r->width = l_r->codec->width;
    l_r->height = l_r->codec->height;
    if (l_r->width <= 0 || l_r->height <= 0) { svid_close(l_r); return NULL; }
    if (av_image_alloc(l_r->bgra, l_r->bgra_stride, l_r->width, l_r->height + 1, AV_PIX_FMT_BGRA, 64) < 0) { svid_close(l_r); return NULL; }
    l_r->packet = av_packet_alloc();
    l_r->frame = av_frame_alloc();
    if (!l_r->packet || !l_r->frame) { svid_close(l_r); return NULL; }
    l_r->time_base = av_q2d(l_st->time_base);
    l_r->start = (l_r->format->start_time != AV_NOPTS_VALUE) ? (double)l_r->format->start_time / AV_TIME_BASE : 0.0;
    if (l_st->duration != AV_NOPTS_VALUE && l_st->duration > 0) *l_duration = l_st->duration * l_r->time_base;
    else if (l_r->format->duration != AV_NOPTS_VALUE && l_r->format->duration > 0) *l_duration = (double)l_r->format->duration / AV_TIME_BASE;
    if (l_st->avg_frame_rate.num > 0 && l_st->avg_frame_rate.den > 0) *l_fps = av_q2d(l_st->avg_frame_rate);
    else if (l_st->r_frame_rate.num > 0 && l_st->r_frame_rate.den > 0) *l_fps = av_q2d(l_st->r_frame_rate);
    *l_w = l_r->width;
    *l_h = l_r->height;
    return l_r;
}

/* Convert the decoded `frame' into `l_out'. 1, or -1 when the picture changed size or cannot convert. */
static int svid_linux_convert(svid_reader* l_r, unsigned char* l_out, double* l_seconds) {
    AVFrame* l_f = l_r->frame;
    long long l_ts;
    int l_y, l_x;
    if (l_f->width != l_r->width || l_f->height != l_r->height) return -1;
    l_r->sws = sws_getCachedContext(l_r->sws, l_f->width, l_f->height, (enum AVPixelFormat)l_f->format,
                                    l_r->width, l_r->height, AV_PIX_FMT_BGRA, SWS_BILINEAR, NULL, NULL, NULL);
    if (!l_r->sws) return -1;
    sws_scale(l_r->sws, (const uint8_t* const*)l_f->data, l_f->linesize, 0, l_f->height, l_r->bgra, l_r->bgra_stride);
    for (l_y = 0; l_y < l_r->height; l_y++) {
        const unsigned int* l_src = (const unsigned int*)(l_r->bgra[0] + (size_t)l_y * l_r->bgra_stride[0]);
        unsigned int* l_dst = (unsigned int*)(l_out + (size_t)l_y * l_r->width * 4);
        for (l_x = 0; l_x < l_r->width; l_x++) l_dst[l_x] = l_src[l_x] | 0xFF000000u;   /* alpha 255 */
    }
    l_ts = l_f->best_effort_timestamp;
    if (l_ts == AV_NOPTS_VALUE) l_ts = l_f->pts;
    *l_seconds = (l_ts == AV_NOPTS_VALUE) ? 0.0 : (double)l_ts * l_r->time_base - l_r->start;
    return 1;
}

static int svid_read(void* l_handle, unsigned char* l_out, double* l_seconds) {
    svid_reader* l_r = (svid_reader*)l_handle;
    int l_err;
    if (!l_r || !l_out) return -1;
    for (;;) {
        l_err = avcodec_receive_frame(l_r->codec, l_r->frame);
        if (l_err == 0) {
            int l_result = svid_linux_convert(l_r, l_out, l_seconds);
            av_frame_unref(l_r->frame);
            return l_result;
        }
        if (l_err == AVERROR_EOF) return 0;
        if (l_err != AVERROR(EAGAIN)) return -1;
        if (l_r->draining) return 0;
        /* the decoder wants input: the next packet of our stream, or the end */
        for (;;) {
            l_err = av_read_frame(l_r->format, l_r->packet);
            if (l_err < 0) {
                l_r->draining = 1;
                avcodec_send_packet(l_r->codec, NULL);
                break;
            }
            if (l_r->packet->stream_index == l_r->stream) {
                l_err = avcodec_send_packet(l_r->codec, l_r->packet);
                av_packet_unref(l_r->packet);
                if (l_err < 0 && l_err != AVERROR(EAGAIN) && l_err != AVERROR_INVALIDDATA) return -1;
                break;
            }
            av_packet_unref(l_r->packet);
        }
    }
}

static int svid_seek(void* l_handle, double l_seconds) {
    svid_reader* l_r = (svid_reader*)l_handle;
    long long l_target;
    if (!l_r) return 0;
    if (l_seconds < 0.0) l_seconds = 0.0;
    l_target = (long long)((l_seconds + l_r->start) / l_r->time_base);
    if (av_seek_frame(l_r->format, l_r->stream, l_target, AVSEEK_FLAG_BACKWARD) < 0) {
        if (av_seek_frame(l_r->format, l_r->stream, (long long)(l_r->start / l_r->time_base), AVSEEK_FLAG_BACKWARD) < 0) return 0;
    }
    avcodec_flush_buffers(l_r->codec);
    l_r->draining = 0;
    return 1;
}

#endif
