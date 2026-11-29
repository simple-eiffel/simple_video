# Changelog

## 0.1.0 - 2026-11-29

First version, for simple_drums step 1d (video in sync).

- `VIDEO_READER`: open a video file, read its pictures in order or `seek` to the picture showing at any time, as 32-bit BGRA (Cairo ARGB32 layout), scaled to any size with one scaler on every platform.
- Decoders: Media Foundation (Windows), AVFoundation (macOS, `make -C Clib`), FFmpeg's libraries (Linux).
- Times are presentation times on the file's clock. Windows reads the MP4 edit list itself, because Media Foundation's start times are unreliable (see `Clib/video_win.h`).
- `VIDEO_FEED_CLIENT`, `VIDEO_FEED`, `VIDEO_FEED_WORKER`: a SCOOP decoder on its own processor that keeps the pictures ahead of a playing clock, plus a return-point stash, so a loop's jump back shows at once.
- `VIDEO_CLOCK`: a steady clock.
- Tests: 12, on a barcode fixture (each picture carries its own number) and a fixture whose video starts 0.1 seconds after its sound. 12/0 on Windows and on Linux (WSL, FFmpeg 6.1).
