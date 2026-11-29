note
	description: "[
		A video file's pictures, in order, as 32-bit BGRA pixels: top row first, 4 bytes a pixel
		(blue, green, red, alpha 255), rows tightly packed. That is Cairo's ARGB32 layout on a
		little-endian machine, so `frame' can be copied straight into a CAIRO_SURFACE's data.

		Open a file and `frame' holds its first picture. `read_next' moves to the next picture;
		`seek' makes `frame' the picture showing at a time, exactly, by decoding forward from the
		key frame before it. `set_output_size' scales every picture (shrinking averages the source
		pixels under each target pixel; the same scaler on every platform).

		Times are presentation times in seconds on the file's clock, the clock its sound plays on: a
		video track that starts 0.1 seconds after its sound has its first picture at 0.1. Every
		platform applies an MP4 edit list (Windows' Media Foundation ignores it, so the Windows
		decoder reads it from the file itself; spike S5 saw B-frames start two frames late without it).

		Decoders: Media Foundation (Windows), AVFoundation (macOS), FFmpeg's libraries (Linux).
		One reader belongs to one processor: open, read, seek and close it from the same one.
	]"
	author: "Larry Rix"

class
	VIDEO_READER

inherit
	DISPOSABLE

create
	make

feature {NONE} -- Initialization

	make
			-- A closed reader.
		do
			create frame.make (4)
			create native.make (4)
			create native_next.make (4)
			create native_held.make (4)
			create last_error.make_empty
			frame_duration := Default_frame_duration
		ensure
			closed: not is_open
			no_frame: not has_frame
		end

feature -- Status

	is_open: BOOLEAN
			-- Is a file open?
		do
			Result := handle /= default_pointer
		end

	has_frame: BOOLEAN
			-- Does `frame' hold a picture?

	is_at_end: BOOLEAN
			-- Did `read_next' find no picture after `frame'?

	has_error: BOOLEAN
			-- Did the last `open', `read_next' or `seek' fail?

	last_error: STRING_32
			-- What failed, when `has_error'.

feature -- Access

	width: INTEGER
			-- Picture width in pixels, as decoded.

	height: INTEGER
			-- Picture height in pixels, as decoded.

	duration: REAL_64
			-- Length the file states, in seconds (0 when it states none).

	frame_rate: REAL_64
			-- Pictures a second the file states (0 when it states none).

	frame_duration: REAL_64
			-- Seconds a picture lasts: 1 / `frame_rate', or 1/30 when the file states no rate.

	output_width: INTEGER
			-- Width of `frame' in pixels.

	output_height: INTEGER
			-- Height of `frame' in pixels.

	frame: MANAGED_POINTER
			-- The current picture, `output_width' by `output_height', BGRA, top row first.

	frame_time: REAL_64
			-- Presentation time of the current picture, in seconds.

	start_time: REAL_64
			-- Presentation time of the first picture.

	frame_bytes: INTEGER
			-- Bytes in `frame'.
		do
			Result := output_width * output_height * 4
		end

	decoded_count: INTEGER
			-- Pictures decoded since `open' (seeking decodes some that are never shown).

feature -- Commands

	open (a_path: READABLE_STRING_GENERAL)
			-- Open the video file at `a_path' and decode its first picture into `frame'.
		require
			closed: not is_open
			path_given: not a_path.is_empty
		local
			l_path: NATIVE_STRING
			l_w, l_h: INTEGER
			l_duration, l_fps, l_time: REAL_64
			l_result: INTEGER
		do
			reset_status
			create l_path.make (a_path)
			handle := c_open (l_path.item, $l_w, $l_h, $l_duration, $l_fps)
			if handle = default_pointer then
				fail ({STRING_32} "cannot open a video in " + a_path.to_string_32)
			elseif l_w <= 0 or l_h <= 0 or l_w > Max_side or l_h > Max_side then
				c_close (handle)
				handle := default_pointer
				fail ({STRING_32} "unusable picture size in " + a_path.to_string_32)
			else
				width := l_w
				height := l_h
				duration := l_duration.max (0.0)
				frame_rate := l_fps.max (0.0)
				if frame_rate > 0.0 then
					frame_duration := 1.0 / frame_rate
				else
					frame_duration := Default_frame_duration
				end
				output_width := l_w
				output_height := l_h
				create native.make (l_w * l_h * 4)
				create native_next.make (l_w * l_h * 4)
				create native_held.make (l_w * l_h * 4)
				create frame.make (l_w * l_h * 4)
				l_result := c_read (handle, native.item, $l_time)
				if l_result = 1 then
					decoded_count := 1
					frame_time := l_time
					start_time := l_time
					show_native
				elseif l_result = 0 then
					end_reached := True
					is_at_end := True
				else
					fail ("cannot decode the first picture")
				end
			end
		ensure
			open_or_error: is_open xor has_error
			full_size: is_open implies (output_width = width and output_height = height)
			first_picture: has_frame implies frame_time = start_time
		end

	close
			-- Close the file (nothing when closed).
		do
			if handle /= default_pointer then
				c_close (handle)
				handle := default_pointer
			end
			has_frame := False
			has_held := False
			is_at_end := False
			end_reached := False
		ensure
			closed: not is_open
			no_frame: not has_frame
		end

	set_output_size (a_width, a_height: INTEGER)
			-- Scale every picture to `a_width' by `a_height' pixels, the current one too.
		require
			open: is_open
			width_valid: a_width >= 1 and a_width <= Max_side
			height_valid: a_height >= 1 and a_height <= Max_side
		do
			if a_width /= output_width or a_height /= output_height then
				output_width := a_width
				output_height := a_height
				create frame.make (a_width * a_height * 4)
				if has_frame then
					show_native
				end
			end
		ensure
			width_set: output_width = a_width
			height_set: output_height = a_height
			frame_sized: frame.count = a_width * a_height * 4
			frame_kept: has_frame = old has_frame
		end

	read_next
			-- Make the next picture current; set `is_at_end' when there is none (`frame' keeps the last).
		require
			open: is_open
			not_at_end: not is_at_end
			no_error: not has_error
		local
			l_time: REAL_64
			l_result: INTEGER
		do
			if has_held then
				swap_held
				has_held := False
				frame_time := held_time
				show_native
			elseif end_reached then
				is_at_end := True
			else
				l_result := c_read (handle, native_next.item, $l_time)
				if l_result = 1 then
					decoded_count := decoded_count + 1
					swap_next
					frame_time := l_time
					show_native
				elseif l_result = 0 then
					end_reached := True
					is_at_end := True
				else
					fail ("cannot decode a picture")
				end
			end
		ensure
			moved_or_stopped: has_frame or is_at_end or has_error
		end

	seek (a_seconds: REAL_64)
			-- Make `frame' the picture showing at `a_seconds': the last one that starts no later
			-- (within `Time_tolerance'), or the first picture when `a_seconds' comes before it.
			-- The next `read_next' gives the picture after it.
			--
			-- A decoder's seek finds a key frame by its own reckoning: Media Foundation goes by
			-- decode time, so with B-frames it can land on a key frame that is shown just after the
			-- target. When the first picture is already past the target, seek again a second
			-- earlier (then two, four), up to the start of the file.
		require
			open: is_open
			not_negative: a_seconds >= 0.0
		local
			l_time, l_target, l_back: REAL_64
			l_result, l_tries: INTEGER
			l_have, l_done, l_retry: BOOLEAN
		do
			from
				l_retry := True
				l_back := 0.0
			until
				not l_retry
			loop
				l_retry := False
				l_tries := l_tries + 1
				has_error := False
				last_error.wipe_out
				is_at_end := False
				end_reached := False
				has_held := False
				l_have := False
				l_done := False
				l_target := a_seconds
				if duration > 0.0 then
						-- a decoder may refuse a time past its end (Media Foundation does); decoding forward
						-- from a second before the end still finds the picture
					l_target := l_target.min ((duration - 1.0).max (0.0))
				end
				l_target := (l_target - l_back).max (0.0)
				if c_seek (handle, l_target) /= 1 and then c_seek (handle, 0.0) /= 1 then
					fail ("cannot seek")
				else
					from
					until
						l_done
					loop
						l_result := c_read (handle, native_next.item, $l_time)
						if l_result = 1 then
							decoded_count := decoded_count + 1
							if l_time <= a_seconds + Time_tolerance then
								swap_next
								frame_time := l_time
								l_have := True
							elseif l_have then
								swap_next_to_held
								held_time := l_time
								has_held := True
								l_done := True
							elseif l_target > 0.0 and l_tries < Seek_tries then
									-- landed past the target: start earlier
								l_retry := True
								l_done := True
								if l_back = 0.0 then
									l_back := 1.0
								else
									l_back := l_back * 2.0
								end
							else
								swap_next
								frame_time := l_time
								l_have := True
								l_done := True
							end
						elseif l_result = 0 then
							end_reached := True
							l_done := True
						else
							fail ("cannot decode a picture after seeking")
							l_done := True
						end
					end
					if not l_retry then
						if l_have and not has_error then
							show_native
						elseif not has_error then
							has_frame := False
							is_at_end := True
						end
					end
				end
			end
		ensure
			found_or_stopped: has_frame or is_at_end or has_error
		end

feature -- Constants

	Max_side: INTEGER = 16384
			-- Largest picture side accepted, in pixels.

	Time_tolerance: REAL_64 = 0.001
			-- Seconds a picture may start after a seek target and still count as showing at it.

	Default_frame_duration: REAL_64 = 0.0333333333333333
			-- 1/30 second.

	Seek_tries: INTEGER = 6
			-- Seeks `seek' makes before it settles for the first picture it finds.

feature {NONE} -- Implementation

	handle: POINTER
			-- The platform decoder.

	native, native_next, native_held: MANAGED_POINTER
			-- Pictures at their decoded size: the current one, the one being decoded, one read ahead by `seek'.

	has_held: BOOLEAN
			-- Does `native_held' hold the picture after the current one?

	held_time: REAL_64
			-- Its time.

	end_reached: BOOLEAN
			-- Has the decoder said there is nothing more?

	reset_status
			-- Forget the last file's state.
		do
			has_error := False
			last_error.wipe_out
			has_frame := False
			has_held := False
			is_at_end := False
			end_reached := False
			decoded_count := 0
			frame_time := 0.0
			start_time := 0.0
		end

	fail (a_text: READABLE_STRING_GENERAL)
			-- Note an error.
		do
			has_error := True
			last_error := a_text.to_string_32
		ensure
			failed: has_error
		end

	show_native
			-- Scale `native' into `frame'.
		do
			c_scale (native.item, width, height, frame.item, output_width, output_height)
			has_frame := True
		ensure
			shown: has_frame
		end

	swap_next
			-- `native_next' becomes current.
		local
			l_buffer: MANAGED_POINTER
		do
			l_buffer := native
			native := native_next
			native_next := l_buffer
		end

	swap_held
			-- `native_held' becomes current.
		local
			l_buffer: MANAGED_POINTER
		do
			l_buffer := native
			native := native_held
			native_held := l_buffer
		end

	swap_next_to_held
			-- `native_next' is kept as the picture after the current one.
		local
			l_buffer: MANAGED_POINTER
		do
			l_buffer := native_held
			native_held := native_next
			native_next := l_buffer
		end

	dispose
			-- Close the decoder when the reader is collected.
		do
			if handle /= default_pointer then
				c_close (handle)
				handle := default_pointer
			end
		end

feature {NONE} -- C

	c_open (a_path, a_width, a_height, a_duration, a_fps: POINTER): POINTER
		external
			"C blocking inline use %"simple_video.h%""
		alias
			"return svid_open((const void*)$a_path, (int*)$a_width, (int*)$a_height, (double*)$a_duration, (double*)$a_fps);"
		end

	c_read (a_handle, a_frame, a_seconds: POINTER): INTEGER
		external
			"C blocking inline use %"simple_video.h%""
		alias
			"return svid_read($a_handle, (unsigned char*)$a_frame, (double*)$a_seconds);"
		end

	c_seek (a_handle: POINTER; a_seconds: REAL_64): INTEGER
		external
			"C blocking inline use %"simple_video.h%""
		alias
			"return svid_seek($a_handle, $a_seconds);"
		end

	c_close (a_handle: POINTER)
		external
			"C blocking inline use %"simple_video.h%""
		alias
			"svid_close($a_handle);"
		end

	c_scale (a_src: POINTER; a_sw, a_sh: INTEGER; a_dst: POINTER; a_dw, a_dh: INTEGER)
		external
			"C inline use %"simple_video.h%""
		alias
			"svid_scale((const unsigned char*)$a_src, $a_sw, $a_sh, (unsigned char*)$a_dst, $a_dw, $a_dh);"
		end

invariant
	sizes_positive_when_open: is_open implies (width > 0 and height > 0 and output_width > 0 and output_height > 0)
	frame_sized: is_open implies frame.count = output_width * output_height * 4
	duration_not_negative: duration >= 0.0
	frame_duration_positive: frame_duration > 0.0

end
