/* video_mac.m - simple_video on macOS: AVFoundation. An AVAssetReader with a track output asked
   for kCVPixelFormatType_32BGRA reads the first video track; each sample's pixel buffer is copied
   row by row (its bytes per row may be padded) into the caller's tightly packed frame. A reader
   cannot seek, so a seek makes a new one whose time range starts at the target, less a second,
   so decoding starts at or before the target as on the other platforms. Times are the asset's
   presentation times (AVFoundation applies an MP4 edit list), so a video track that starts after
   its sound keeps that gap, as on Windows and Linux. The reader fills such a gap with a picture
   of its own, which svid_read skips.

   Build: make -C Clib (ARC). Copyright (c) 2026 Larry Rix - MIT License */

#import <AVFoundation/AVFoundation.h>
#import <CoreMedia/CoreMedia.h>
#import <CoreVideo/CoreVideo.h>
#include <string.h>
#include "video_mac.h"

@interface SVIDReader : NSObject
@property (strong) AVURLAsset* asset;
@property (strong) AVAssetTrack* track;
@property (strong) AVAssetReader* reader;
@property (strong) AVAssetReaderTrackOutput* output;
@property int width;
@property int height;
@property CMTime first;
@property CMTime lead;
@end

@implementation SVIDReader
@end

/* A new reader on `l_r''s track from `l_from' to the end. YES when it started. */
static BOOL svid_mac_start(SVIDReader* l_r, CMTime l_from) {
    NSError* l_error = nil;
    AVAssetReader* l_reader;
    AVAssetReaderTrackOutput* l_output;
    NSDictionary* l_settings = @{ (id)kCVPixelBufferPixelFormatTypeKey: @(kCVPixelFormatType_32BGRA) };
    if (l_r.reader) [l_r.reader cancelReading];
    l_r.reader = nil;
    l_r.output = nil;
    l_reader = [[AVAssetReader alloc] initWithAsset:l_r.asset error:&l_error];
    if (!l_reader) return NO;
    l_output = [[AVAssetReaderTrackOutput alloc] initWithTrack:l_r.track outputSettings:l_settings];
    l_output.alwaysCopiesSampleData = NO;
    if (![l_reader canAddOutput:l_output]) return NO;
    [l_reader addOutput:l_output];
    if (CMTIME_COMPARE_INLINE(l_from, >, kCMTimeZero)) {
        l_reader.timeRange = CMTimeRangeMake(l_from, kCMTimePositiveInfinity);
    }
    if (![l_reader startReading]) return NO;
    l_r.reader = l_reader;
    l_r.output = l_output;
    return YES;
}

void* svid_open(const void* l_path, int* l_w, int* l_h, double* l_duration, double* l_fps) {
    @autoreleasepool {
        NSString* l_text;
        NSURL* l_url;
        SVIDReader* l_r;
        NSArray* l_tracks;
        CGSize l_size;
        if (!l_path) return NULL;
        *l_w = 0; *l_h = 0; *l_duration = 0.0; *l_fps = 0.0;
        l_text = [NSString stringWithUTF8String:(const char*)l_path];
        if (!l_text) return NULL;
        l_url = [NSURL fileURLWithPath:l_text];
        if (![[NSFileManager defaultManager] fileExistsAtPath:l_text]) return NULL;
        l_r = [[SVIDReader alloc] init];
        l_r.asset = [AVURLAsset URLAssetWithURL:l_url options:@{ AVURLAssetPreferPreciseDurationAndTimingKey: @YES }];
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
        l_tracks = [l_r.asset tracksWithMediaType:AVMediaTypeVideo];
        if (l_tracks.count == 0) return NULL;
        l_r.track = l_tracks[0];
        l_size = l_r.track.naturalSize;
        *l_fps = l_r.track.nominalFrameRate;
        *l_duration = CMTimeGetSeconds(l_r.asset.duration);
        l_r.first = kCMTimeZero;
        /* The length of the edit list's leading empty edits (a video track that starts 0.1 s
           after its sound). The reader's times are on the asset's clock already, but it fills
           that gap with a picture of its own at the gap's start; svid_read drops it. */
        l_r.lead = kCMTimeZero;
        for (AVAssetTrackSegment* l_segment in l_r.track.segments) {
            if (!l_segment.empty) break;
            l_r.lead = CMTimeAdd(l_r.lead, l_segment.timeMapping.target.duration);
        }
#pragma clang diagnostic pop
        l_r.width = (int)l_size.width;
        l_r.height = (int)l_size.height;
        if (l_r.width <= 0 || l_r.height <= 0) return NULL;
        if (!svid_mac_start(l_r, kCMTimeZero)) return NULL;
        *l_w = l_r.width;
        *l_h = l_r.height;
        return (__bridge_retained void*)l_r;
    }
}

int svid_read(void* l_handle, unsigned char* l_out, double* l_seconds) {
    @autoreleasepool {
        SVIDReader* l_r = (__bridge SVIDReader*)l_handle;
        CMSampleBufferRef l_sample;
        CVImageBufferRef l_image;
        CMTime l_time;
        int l_result = -1;
        if (!l_r || !l_out || !l_r.output) return -1;
        for (;;) {
            l_sample = [l_r.output copyNextSampleBuffer];
            if (!l_sample) {
                return (l_r.reader.status == AVAssetReaderStatusCompleted) ? 0 : -1;
            }
            l_image = CMSampleBufferGetImageBuffer(l_sample);
            if (l_image && CMTIME_COMPARE_INLINE(CMSampleBufferGetPresentationTimeStamp(l_sample), >=, l_r.lead)) break;
            CFRelease(l_sample);   /* a sample with no picture (a marker), or the reader's filler for a leading empty edit: skip it */
        }
        l_time = CMSampleBufferGetPresentationTimeStamp(l_sample);
        if (CVPixelBufferLockBaseAddress(l_image, kCVPixelBufferLock_ReadOnly) == kCVReturnSuccess) {
            size_t l_row_bytes = CVPixelBufferGetBytesPerRow(l_image);
            int l_bw = (int)CVPixelBufferGetWidth(l_image);
            int l_bh = (int)CVPixelBufferGetHeight(l_image);
            const unsigned char* l_base = (const unsigned char*)CVPixelBufferGetBaseAddress(l_image);
            if (l_base && l_bw >= l_r.width && l_bh >= l_r.height) {
                int l_y, l_x;
                for (l_y = 0; l_y < l_r.height; l_y++) {
                    const unsigned int* l_src = (const unsigned int*)(l_base + (size_t)l_y * l_row_bytes);
                    unsigned int* l_dst = (unsigned int*)(l_out + (size_t)l_y * l_r.width * 4);
                    for (l_x = 0; l_x < l_r.width; l_x++) l_dst[l_x] = l_src[l_x] | 0xFF000000u;
                }
                l_result = 1;
            }
            CVPixelBufferUnlockBaseAddress(l_image, kCVPixelBufferLock_ReadOnly);
        }
        CFRelease(l_sample);
        if (l_result == 1) {
            *l_seconds = CMTimeGetSeconds(CMTimeSubtract(l_time, l_r.first));
        }
        return l_result;
    }
}

int svid_seek(void* l_handle, double l_seconds) {
    @autoreleasepool {
        SVIDReader* l_r = (__bridge SVIDReader*)l_handle;
        double l_from;
        if (!l_r) return 0;
        l_from = l_seconds - 1.0;
        if (l_from <= 0.0) return svid_mac_start(l_r, kCMTimeZero) ? 1 : 0;
        return svid_mac_start(l_r, CMTimeAdd(l_r.first, CMTimeMakeWithSeconds(l_from, 90000))) ? 1 : 0;
    }
}

void svid_close(void* l_handle) {
    @autoreleasepool {
        SVIDReader* l_r = (__bridge_transfer SVIDReader*)l_handle;
        if (l_r && l_r.reader) [l_r.reader cancelReading];
        l_r = nil;
    }
}
