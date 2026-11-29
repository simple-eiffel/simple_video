note
	description: "[
		Tests for simple_video. They read testing/media/barcode_6s.mp4 (run from the library
		folder): 6 seconds, 30 pictures a second, 328 by 184 (a width no codec block divides, so
		padded rows are exercised), H.264 High with B-frames and a key frame every 2 seconds, plus
		AAC sound. The top row of every picture holds its number as 14 blocks of 16 by 16 pixels,
		most significant bit first, white = 1, so a test reads which picture it got from the pixels
		themselves, never from the decoder's word.
	]"
	author: "Larry Rix"

class
	LIB_TESTS

inherit
	TEST_SET_BASE

feature -- Fixture

	fixture_path: STRING_32
			-- The barcode video.
		once
			Result := (create {EXECUTION_ENVIRONMENT}).current_working_path.extended ("testing").extended ("media").extended ("barcode_6s.mp4").name
		end

	Fixture_frames: INTEGER = 180
	Fixture_width: INTEGER = 328
	Fixture_height: INTEGER = 184

	opened_reader: VIDEO_READER
			-- A reader on the fixture.
		do
			create Result.make
			Result.open (fixture_path)
			assert ("opens: " + Result.last_error.to_string_8, Result.is_open)
		end

	barcode (a_reader: VIDEO_READER): INTEGER
			-- The picture number in `a_reader''s frame; -1 when a block is neither dark nor light.
		do
			Result := barcode_in (a_reader.frame, a_reader.output_width, a_reader.output_height)
		end

	barcode_in (a_frame: MANAGED_POINTER; a_width, a_height: INTEGER): INTEGER
			-- The picture number in `a_frame', `a_width' by `a_height'; -1 when a block is neither dark nor light.
		local
			k, l_x, l_y, l_lum, l_offset: INTEGER
			l_frame: MANAGED_POINTER
		do
			l_frame := a_frame
			from k := 0 until k >= 14 or Result < 0 loop
				l_x := ((k * 16 + 8) * a_width) // Fixture_width
				l_y := (8 * a_height) // Fixture_height
				l_offset := (l_y * a_width + l_x) * 4
				l_lum := (l_frame.read_natural_8 (l_offset).to_integer_32 + l_frame.read_natural_8 (l_offset + 1).to_integer_32 + l_frame.read_natural_8 (l_offset + 2).to_integer_32) // 3
				if l_lum > 200 then
					Result := Result * 2 + 1
				elseif l_lum < 56 then
					Result := Result * 2
				else
					Result := -1
				end
				k := k + 1
			end
		end

	alpha_all_opaque (a_reader: VIDEO_READER): BOOLEAN
			-- Is every pixel's alpha 255?
		local
			i, n: INTEGER
		do
			Result := True
			n := a_reader.output_width * a_reader.output_height
			from i := 0 until i >= n or not Result loop
				Result := a_reader.frame.read_natural_8 (i * 4 + 3) = 255
				i := i + 1
			end
		end

feature -- Tests

	test_open_facts
			-- Size, rate, length and the first picture.
		local
			r: VIDEO_READER
		do
			r := opened_reader
			assert ("width " + r.width.out, r.width = Fixture_width)
			assert ("height " + r.height.out, r.height = Fixture_height)
			assert ("30 a second: " + r.frame_rate.out, (r.frame_rate - 30.0).abs < 0.01)
			assert ("6 seconds: " + r.duration.out, (r.duration - 6.0).abs < 0.1)
			assert ("first picture at 0: " + r.frame_time.out, r.has_frame and r.frame_time.abs < 0.0005)
			assert ("it is picture 0: " + barcode (r).out, barcode (r) = 0)
			assert ("opaque", alpha_all_opaque (r))
			r.close
			assert ("closed", not r.is_open and not r.has_frame)
		end

	test_every_picture_in_order
			-- 180 pictures, each the next number, each at its number / 30 seconds.
		local
			r: VIDEO_READER
			l_count, l_bad_code, l_bad_time: INTEGER
			l_last: REAL_64
		do
			r := opened_reader
			from
				l_count := 1
				l_last := r.frame_time
			until
				r.is_at_end or r.has_error
			loop
				r.read_next
				if r.has_frame and not r.is_at_end then
					if barcode (r) /= l_count then
						l_bad_code := l_bad_code + 1
						if l_bad_code <= 3 then
							print ("  picture " + l_count.out + " reads " + barcode (r).out + "%N")
						end
					end
					if (r.frame_time * 30.0).rounded /= l_count or r.frame_time <= l_last then
						l_bad_time := l_bad_time + 1
						if l_bad_time <= 3 then
							print ("  picture " + l_count.out + " at " + r.frame_time.out + "%N")
						end
					end
					l_last := r.frame_time
					l_count := l_count + 1
				end
			end
			assert ("no error: " + r.last_error.to_string_8, not r.has_error)
			assert ("180 pictures: " + l_count.out, l_count = Fixture_frames)
			assert ("every barcode right; wrong " + l_bad_code.out, l_bad_code = 0)
			assert ("every time right; wrong " + l_bad_time.out, l_bad_time = 0)
			assert ("decoded each once: " + r.decoded_count.out, r.decoded_count = Fixture_frames)
			r.close
		end

	test_seek_exact
			-- A seek lands on the picture showing at the time, forward and back, across key frames.
		local
			r: VIDEO_READER
			l_times: ARRAY [REAL_64]
			l_t: REAL_64
			l_want, i: INTEGER
		do
			r := opened_reader
			l_times := <<2.5, 0.0, 5.99, 1.0, 1.995, 2.0, 4.0 + 1.0 / 60.0, 3.3, 0.5, 5.0>>
			from i := l_times.lower until i > l_times.upper loop
				l_t := l_times [i]
				r.seek (l_t)
				l_want := (l_t * 30.0 + 0.001).floor
				assert ("seek " + l_t.out + " no error: " + r.last_error.to_string_8, not r.has_error)
				assert ("seek " + l_t.out + " reads " + barcode (r).out + ", want " + l_want.out, barcode (r) = l_want)
				assert ("seek " + l_t.out + " time " + r.frame_time.out, (r.frame_time * 30.0).rounded = l_want)
				r.read_next
				assert ("after seek " + l_t.out + " the next is " + (l_want + 1).out + ", reads " + barcode (r).out, l_want + 1 >= Fixture_frames or barcode (r) = l_want + 1)
				i := i + 1
			end
			r.close
		end

	test_seek_random
			-- 40 seeks to times spread over the file, out of order.
		local
			r: VIDEO_READER
			i, l_want, l_wrong: INTEGER
			l_t: REAL_64
		do
			r := opened_reader
			from i := 0 until i >= 40 loop
				l_t := ((i * 7919) \\ 5970) / 1000.0
				r.seek (l_t)
				l_want := (l_t * 30.0 + 0.001).floor
				if barcode (r) /= l_want then
					l_wrong := l_wrong + 1
					print ("  seek " + l_t.out + " reads " + barcode (r).out + ", want " + l_want.out + "%N")
				end
				i := i + 1
			end
			assert ("every seek right; wrong " + l_wrong.out, l_wrong = 0)
			r.close
		end

	test_scaled
			-- Half size and an odd size still read right; the current picture is scaled too.
		local
			r: VIDEO_READER
		do
			r := opened_reader
			r.seek (3.0)
			r.set_output_size (164, 92)
			assert ("half size keeps picture 90: " + barcode (r).out, barcode (r) = 90)
			assert ("bytes " + r.frame_bytes.out, r.frame.count = 164 * 92 * 4)
			r.read_next
			assert ("half size next is 91: " + barcode (r).out, barcode (r) = 91)
			r.set_output_size (500, 281)
			assert ("larger keeps 91: " + barcode (r).out, barcode (r) = 91)
			assert ("opaque when scaled", alpha_all_opaque (r))
			r.close
		end

	test_end
			-- After the last picture, at end, the last picture kept; a seek recovers.
		local
			r: VIDEO_READER
		do
			r := opened_reader
			r.seek (5.98)
			assert ("last picture: " + barcode (r).out, barcode (r) = 179)
			r.read_next
			assert ("at end", r.is_at_end)
			assert ("keeps the last picture", r.has_frame and barcode (r) = 179)
			r.seek (1.0)
			assert ("seek after end: " + barcode (r).out, not r.is_at_end and barcode (r) = 30)
			r.seek (100.0)
			assert ("past the end shows the last picture: " + barcode (r).out, barcode (r) = 179)
			r.close
		end

	test_bad_files
			-- No file, and a file that is not a video.
		local
			r: VIDEO_READER
		do
			create r.make
			r.open ((create {EXECUTION_ENVIRONMENT}).current_working_path.extended ("testing").extended ("media").extended ("missing.mp4").name)
			assert ("missing does not open", not r.is_open and r.has_error)
			create r.make
			r.open ((create {EXECUTION_ENVIRONMENT}).current_working_path.extended ("simple_video.ecf").name)
			assert ("a text file does not open", not r.is_open and r.has_error)
		end

	test_decode_speed
			-- Report the decode time per picture (no mark: the machine decides it).
		local
			r: VIDEO_READER
			l_clock: VIDEO_CLOCK
			l_start: REAL_64
		do
			create l_clock
			r := opened_reader
			l_start := l_clock.seconds
			from until r.is_at_end loop
				r.read_next
			end
			print ("  decode: " + r.decoded_count.out + " pictures in " + ((l_clock.seconds - l_start) * 1000.0).rounded.out + " milliseconds%N")
			r.close
		end

	test_late_video
			-- A video track that starts 0.1 seconds after its sound (testing/media/barcode_late_video.mp4,
			-- the same pictures moved by an MP4 edit list): times are on the sound's clock.
		local
			r: VIDEO_READER
			l_count, l_bad: INTEGER
		do
			create r.make
			r.open ((create {EXECUTION_ENVIRONMENT}).current_working_path.extended ("testing").extended ("media").extended ("barcode_late_video.mp4").name)
			assert ("opens: " + r.last_error.to_string_8, r.is_open)
			assert ("first picture at 0.1: " + r.start_time.out, (r.start_time - 0.1).abs < 0.002)
			assert ("it is picture 0: " + barcode (r).out, barcode (r) = 0)
			r.seek (0.05)
			assert ("before the first picture shows the first: " + barcode (r).out, barcode (r) = 0)
			r.seek (1.1 + 0.005)
			assert ("1.105 shows picture 30: " + barcode (r).out, barcode (r) = 30)
			r.seek (1.095)
			assert ("1.095 shows picture 29: " + barcode (r).out, barcode (r) = 29)
			r.seek (0.0)
			from
				l_count := 1
			until
				r.is_at_end or r.has_error
			loop
				r.read_next
				if not r.is_at_end then
					if ((r.frame_time - 0.1) * 30.0).rounded /= l_count or barcode (r) /= l_count then
						l_bad := l_bad + 1
					end
					l_count := l_count + 1
				end
			end
			assert ("180 pictures: " + l_count.out, l_count = Fixture_frames)
			assert ("each at 0.1 + n / 30; wrong " + l_bad.out, l_bad = 0)
			r.close
		end

feature -- Feed tests

	execution: EXECUTION_ENVIRONMENT
			-- For `sleep'.
		once
			create Result
		end

	wait_open (a_video: VIDEO_FEED_CLIENT)
			-- Wait up to 5 seconds for the open to finish.
		local
			l_tries: INTEGER
		do
			from
				a_video.show (0.0)
			until
				not a_video.is_opening or l_tries > 500
			loop
				execution.sleep (10_000_000)
				a_video.show (0.0)
				l_tries := l_tries + 1
			end
		end

	show_right (a_video: VIDEO_FEED_CLIENT; a_seconds: REAL_64): INTEGER
			-- Show `a_seconds' until the picture is the one showing then (up to 2 seconds); the number
			-- of `show' calls it took, or 0 when it never came.
		local
			l_want, l_calls: INTEGER
			l_done: BOOLEAN
		do
			l_want := (a_seconds * 30.0 + 0.001).floor.min (Fixture_frames - 1)
			from
			until
				l_done or l_calls > 400
			loop
				a_video.show (a_seconds)
				l_calls := l_calls + 1
				if a_video.has_picture and then barcode_in (a_video.picture, a_video.picture_width, a_video.picture_height) = l_want then
					l_done := True
				else
					execution.sleep (5_000_000)
				end
			end
			if l_done then
				Result := l_calls
			end
		end

	stop_and_wait (a_video: VIDEO_FEED_CLIENT)
			-- Stop the worker and wait up to 2 seconds for it.
		local
			l_tries: INTEGER
		do
			a_video.stop
			from until a_video.has_worker_stopped or l_tries > 200 loop
				execution.sleep (10_000_000)
				l_tries := l_tries + 1
			end
			assert ("worker stopped", a_video.has_worker_stopped)
		end

	test_feed_follows_time
			-- A viewer showing 60 times a second through the file: every picture right, nearly all ready at once.
		local
			v: VIDEO_FEED_CLIENT
			i, l_calls, l_first_try, l_never, l_steps: INTEGER
			l_t: REAL_64
		do
			create v.make
			v.open (fixture_path)
			v.set_output_size (164, 92)
			wait_open (v)
			assert ("open: " + v.last_error.to_string_8, v.is_open)
			assert ("size", v.width = Fixture_width and v.height = Fixture_height)
			from i := 0 until i > 350 loop
				l_t := i / 60.0
				l_calls := show_right (v, l_t)
				l_steps := l_steps + 1
				if l_calls = 0 then
					l_never := l_never + 1
				elseif l_calls = 1 then
					l_first_try := l_first_try + 1
				end
				execution.sleep (4_000_000)
				i := i + 1
			end
			print ("  feed: " + l_steps.out + " steps, ready at once " + l_first_try.out + ", never right " + l_never.out + ", decoded " + v.decoded_count.out + ", seeks " + v.seek_count.out + "%N")
			assert ("every step right; never " + l_never.out, l_never = 0)
			assert ("ready at once at 95 percent of steps: " + l_first_try.out, l_first_try * 100 >= l_steps * 95)
			assert ("picture size", v.picture_width = 164 and v.picture_height = 92)
			stop_and_wait (v)
		end

	test_feed_loop_return
			-- A loop from 1 to 2 seconds, three passes: each jump back shows its first picture at once.
		local
			v: VIDEO_FEED_CLIENT
			l_pass, i, l_tries, l_instant: INTEGER
		do
			create v.make
			v.open (fixture_path)
			v.set_output_size (164, 92)
			wait_open (v)
			v.set_return_point (1.0)
			from until v.stash_ready or l_tries > 300 loop
				execution.sleep (10_000_000)
				v.show (1.0)
				l_tries := l_tries + 1
			end
			assert ("stash ready", v.stash_ready)
			from l_pass := 1 until l_pass > 3 loop
				from i := 0 until i > 60 loop
					assert ("pass " + l_pass.out + " step " + i.out, show_right (v, 1.0 + i / 60.0) > 0)
					execution.sleep (4_000_000)
					i := i + 1
				end
				if show_right (v, 1.0) = 1 then
					l_instant := l_instant + 1
				end
				l_pass := l_pass + 1
			end
			print ("  loop: instant returns " + l_instant.out + " of 3, seeks " + v.seek_count.out + "%N")
			assert ("each return at once: " + l_instant.out, l_instant = 3)
			stop_and_wait (v)
		end

	test_feed_bad_file
			-- A missing file reports an error and no picture.
		local
			v: VIDEO_FEED_CLIENT
		do
			create v.make
			v.open ((create {EXECUTION_ENVIRONMENT}).current_working_path.extended ("testing").extended ("media").extended ("missing.mp4").name)
			wait_open (v)
			assert ("not open", not v.is_open and not v.has_picture)
			assert ("error: " + v.last_error.to_string_8, v.has_error)
			stop_and_wait (v)
		end

end
