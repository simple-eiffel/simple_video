note
	description: "[
		The viewer's side of a video feed: one object a window keeps, with ordinary commands and
		queries. Creating it starts a VIDEO_FEED and a VIDEO_FEED_WORKER, each on its own
		processor. Call `show' with the time about to be shown (each paint); it tells the worker
		and copies the picture showing at that time into `picture' when it is a new one.

		Typical use, with a sound clock giving the song position:

		  create video.make
		  video.open ("song.mp4")
		  video.set_output_size (480, 270)
		  video.set_return_point (loop_start)     -- when a loop is set
		  ... each paint:
		  video.show (position)
		  if video.has_picture then copy video.picture into the canvas's surface end
		  ... when the window closes:
		  video.stop
	]"
	author: "Larry Rix"

class
	VIDEO_FEED_CLIENT

inherit
	VIDEO_SEPARATE_TEXT

create
	make

feature {NONE} -- Initialization

	make
			-- Start a feed and its worker; nothing open.
		local
			l_feed: separate VIDEO_FEED
			l_worker: separate VIDEO_FEED_WORKER
		do
			create picture.make (4)
			create last_error.make_empty
			create l_feed.make
			create l_worker.make
			feed := l_feed
			launch (l_worker, l_feed)
		ensure
			no_picture: not has_picture
		end

feature -- Commands

	open (a_path: READABLE_STRING_GENERAL)
			-- Open the video at `a_path' (closing the one before).
		require
			path_given: not a_path.is_empty
			running: not is_stopped
		do
			put_open (feed, a_path)
			has_picture := False
			picture_serial := 0
			is_opening := True
			is_open := False
		ensure
			opening: is_opening and not has_picture
		end

	close
			-- Show no video.
		require
			running: not is_stopped
		do
			put_close (feed)
			has_picture := False
			picture_serial := 0
			is_open := False
			is_opening := False
		ensure
			closed: not is_open and not has_picture
		end

	set_output_size (a_width, a_height: INTEGER)
			-- Have pictures of `a_width' by `a_height' pixels.
		require
			width_valid: a_width >= 1 and a_width <= {VIDEO_FEED}.Max_side
			height_valid: a_height >= 1 and a_height <= {VIDEO_FEED}.Max_side
			running: not is_stopped
		do
			put_size (feed, a_width, a_height)
		end

	set_return_point (a_seconds: REAL_64)
			-- Keep the pictures from `a_seconds' ready for a jump back (a loop's start).
		require
			not_negative: a_seconds >= 0.0
			running: not is_stopped
		do
			put_return_point (feed, a_seconds)
		end

	clear_return_point
			-- Keep no return point.
		require
			running: not is_stopped
		do
			put_clear_return_point (feed)
		end

	show (a_seconds: REAL_64)
			-- About to show `a_seconds': tell the worker, and take the picture showing then when it is new.
		require
			not_negative: a_seconds >= 0.0
			running: not is_stopped
		do
			picture_changed := False
			take (feed, a_seconds)
		end

	stop
			-- Stop the worker (the feed can no longer be used).
		do
			if not is_stopped then
				put_quit (feed)
				is_stopped := True
			end
		ensure
			stopped: is_stopped
		end

feature -- Picture

	has_picture: BOOLEAN
			-- Does `picture' hold a picture of the open video?

	picture: MANAGED_POINTER
			-- The last picture taken: `picture_width' by `picture_height', BGRA, top row first.

	picture_width, picture_height: INTEGER
			-- Its size.

	picture_time: REAL_64
			-- Its time.

	picture_serial: INTEGER_64
			-- Its serial in the feed.

	picture_changed: BOOLEAN
			-- Did the last `show' take a new picture?

	misses: INTEGER
			-- `show' calls that found no picture for their time (the worker was behind or seeking).

feature -- Status (as of the last `show')

	is_opening: BOOLEAN
			-- Is a file asked for and not yet open?

	is_open: BOOLEAN
			-- Is the file open?

	has_error: BOOLEAN
			-- Did opening or decoding fail?

	last_error: STRING_32
			-- What failed.

	width, height: INTEGER
			-- The file's picture size.

	duration: REAL_64
			-- Its length in seconds.

	frame_rate: REAL_64
			-- Its pictures a second (0 when it states none).

	decoded_count: INTEGER
			-- Pictures the worker decoded since the file opened.

	seek_count: INTEGER
			-- Seeks it made.

	stash_ready: BOOLEAN
			-- Are the return point's pictures ready?

	is_stopped: BOOLEAN
			-- Was `stop' called?

	has_worker_stopped: BOOLEAN
			-- Has the worker finished (a query that reads the feed)?
		do
			Result := worker_stopped (feed)
		end

feature {NONE} -- Implementation

	feed: separate VIDEO_FEED
			-- The shared object.

	launch (a_worker: separate VIDEO_FEED_WORKER; a_feed: separate VIDEO_FEED)
			-- Give `a_worker' the feed and start it.
		do
			a_worker.attach_feed (a_feed)
			a_worker.run
		end

	take (a_feed: separate VIDEO_FEED; a_seconds: REAL_64)
			-- Ask for `a_seconds', copy its picture when new, and copy the status.
		local
			l_serial: INTEGER_64
			l_bytes: INTEGER
		do
			a_feed.want (a_seconds)
			is_opening := a_feed.is_opening
			is_open := a_feed.is_open
			has_error := a_feed.has_error
			if has_error then
				last_error := copied_text (a_feed.last_error)
			else
				last_error.wipe_out
			end
			width := a_feed.width
			height := a_feed.height
			duration := a_feed.duration
			frame_rate := a_feed.frame_rate
			decoded_count := a_feed.decoded_count
			seek_count := a_feed.seek_count
			stash_ready := a_feed.has_return_point and a_feed.stash_count > 0 and a_feed.stash_return_serial = a_feed.return_serial
			if is_open then
				l_serial := a_feed.serial_for (a_seconds)
				if l_serial = 0 then
					misses := misses + 1
				elseif l_serial /= picture_serial then
					picture_width := a_feed.output_width
					picture_height := a_feed.output_height
					l_bytes := picture_width * picture_height * 4
					if picture.count /= l_bytes then
						create picture.make (l_bytes)
					end
					a_feed.copy_picture_to (l_serial, picture.item)
						-- a query: the command above copies into our memory, so wait until it has
					picture_time := a_feed.time_of (l_serial)
					picture_serial := l_serial
					has_picture := True
					picture_changed := True
				end
			else
				has_picture := False
			end
		end

	put_open (a_feed: separate VIDEO_FEED; a_path: READABLE_STRING_GENERAL)
		do
			a_feed.open (a_path)
		end

	put_close (a_feed: separate VIDEO_FEED)
		do
			a_feed.close
		end

	put_size (a_feed: separate VIDEO_FEED; a_width, a_height: INTEGER)
		do
			a_feed.set_output_size (a_width, a_height)
		end

	put_return_point (a_feed: separate VIDEO_FEED; a_seconds: REAL_64)
		do
			a_feed.set_return_point (a_seconds)
		end

	put_clear_return_point (a_feed: separate VIDEO_FEED)
		do
			a_feed.clear_return_point
		end

	put_quit (a_feed: separate VIDEO_FEED)
		do
			a_feed.quit
		end

	worker_stopped (a_feed: separate VIDEO_FEED): BOOLEAN
		do
			Result := a_feed.has_stopped
		end

invariant
	picture_sized: has_picture implies picture.count = picture_width * picture_height * 4

end
