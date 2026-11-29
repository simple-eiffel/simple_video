# macOS build of the AVFoundation object simple_video.ecf expects. Usage: make -C Clib
# Elsewhere there is nothing to build: Windows (Media Foundation) and Linux (FFmpeg) are header-only.
ifeq ($(shell uname -s),Darwin)

CC ?= cc
CFLAGS ?= -O2 -g
CFLAGS += -fobjc-arc -Wall

video_mac.o: video_mac.m video_mac.h
	$(CC) $(CFLAGS) -c video_mac.m -o video_mac.o

clean:
	rm -f video_mac.o

else

all:
	@echo "simple_video Clib: nothing to build here (Windows and Linux are header-only)."

clean:
	@true

endif

.PHONY: all clean
