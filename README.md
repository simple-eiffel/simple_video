# simple_video

Video pictures for Eiffel. Open a video file and read or seek its pictures as 32-bit BGRA pixels, ready to copy into a Cairo surface. A SCOOP feed decodes ahead on its own processor and hands a window the picture for any moment of a playing clock.

| Platform | Decoder |
|---|---|
| Windows | Media Foundation (source reader, RGB32) |
| macOS | AVFoundation (AVAssetReader, 32BGRA); build `make -C Clib` first |
| Linux | FFmpeg: libavformat, libavcodec, libswscale (`libavformat-dev libavcodec-dev libswscale-dev`) |

## Reading pictures

```eiffel
create reader.make
reader.open ("song.mp4")              -- `frame' holds the first picture
reader.set_output_size (480, 270)
reader.seek (12.5)                    -- `frame' is the picture showing at 12.5 seconds
reader.read_next                      -- the one after it
-- reader.frame: MANAGED_POINTER, output_width * output_height * 4 bytes, top row first
```

Times are presentation times in seconds on the file's own clock, the clock its sound plays on. A video track that starts after its sound keeps that gap.

## Following a clock

```eiffel
create video.make                     -- starts the feed and its decoder, each on its own processor
video.open ("song.mp4")
video.set_output_size (480, 270)
video.set_return_point (loop_start)   -- the pictures from here stay ready for a loop's jump back
-- each paint:
video.show (audible_position)
if video.picture_changed then copy video.picture into the surface end
-- when the window closes:
video.stop
```

## Tests

Run from the library folder (the fixtures are in `testing/media`):

```
ec.sh test -config simple_video.ecf -target simple_video_tests
./EIFGENs/simple_video_tests/F_code/simple_video.exe
```

## License

MIT
