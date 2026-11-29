note
	description: "[
		The decoder of a VIDEO_FEED, on its own SCOOP processor: create it as a separate object,
		call `attach_feed' and then `run' (VIDEO_FEED_CLIENT does). It owns a VIDEO_READER and
		never calls into the viewer: it reads the feed's wishes and puts pictures into it, holding
		the feed for one short call at a time, and decodes with the feed free.

		One turn of `run': read the wishes; open, resize or refill the stash when they changed;
		then serve the wanted time: keep the ring holding the picture showing at that time and the
		ones after it, seeking when the time jumped (back before the ring, or more than
		`Jump_seconds' past it) and decoding on otherwise. A jump back into the stash (a loop's
		return) needs no seek before its first pictures show: the stash shows them while the worker
		seeks to the stash's end and decodes on from there. Sleep about 2 milliseconds when there
		was nothing to do.
	]"
	author: "Larry Rix"

class
	VIDEO_FEED_WORKER

inherit
	VIDEO_SEPARATE_TEXT

create
	make

feature {NONE} -- Initialization

	make
			-- A worker with no feed yet: call `attach_feed', then `run'.
		do
			create reader.make
			create environment
			create path.make_empty
		ensure
			not_finished: not has_finished
		end

feature -- Running

	attach_feed (a_feed: separate VIDEO_FEED)
			-- Serve `a_feed'.
		do
			feed := a_feed
		ensure
			attached_feed: feed /= Void
		end

	run
			-- Work until the feed asks to quit.
		do
			from
			until
				quit
			loop
				turn
				if not quit and not was_busy then
					environment.sleep (Idle_nanoseconds)
				end
			end
			reader.close
			if attached feed as al_feed then
				tell_stopped (al_feed)
			end
			has_finished := True
		ensure
			finished: has_finished
		end

	turn
			-- One turn of `run'.
		do
			was_busy := False
			if attached feed as al_feed then
				take (al_feed)
				if not quit then
					apply (al_feed)
				end
			end
		end

	has_finished: BOOLEAN
			-- Has `run' returned?

feature {NONE} -- Wishes, as last read

	feed: detachable separate VIDEO_FEED
			-- The shared object.

	path: STRING_32
			-- The file asked for.

	path_serial, size_serial, return_serial: INTEGER
			-- The wishes' serial numbers last seen.

	path_changed, size_changed, return_changed: BOOLEAN
			-- Did they change since they were applied?

	size_width, size_height: INTEGER
			-- Picture size asked for (0: decoded size).

	wanted: REAL_64
			-- The time the viewer is about to show.

	has_return_point: BOOLEAN
			-- Is a return point set?

	return_point: REAL_64
			-- Where a jump back lands.

	quit: BOOLEAN
			-- Has the feed asked to stop?

	stash_ready: BOOLEAN
			-- Does the feed's stash hold the return point's pictures?

	ring_count, stash_count: INTEGER
			-- Pictures in the feed's stores.

	ring_first, ring_last, stash_first, stash_last: REAL_64
			-- Their first and last times (when not empty).

	take (a_feed: separate VIDEO_FEED)
			-- Read the wishes and the stores' extent.
		do
			quit := a_feed.quit_requested
			if a_feed.path_serial /= path_serial then
				path_serial := a_feed.path_serial
				path := copied_text (a_feed.wanted_path)
				path_changed := True
			end
			if a_feed.size_serial /= size_serial then
				size_serial := a_feed.size_serial
				size_width := a_feed.wanted_width
				size_height := a_feed.wanted_height
				size_changed := True
			end
			if a_feed.return_serial /= return_serial then
				return_serial := a_feed.return_serial
				has_return_point := a_feed.has_return_point
				return_point := a_feed.return_point
				return_changed := True
			end
			wanted := a_feed.wanted_time
			note_stores (a_feed)
		end

	note_stores (a_feed: separate VIDEO_FEED)
			-- Read the stores' extent.
		do
			ring_count := a_feed.ring_count
			if ring_count > 0 then
				ring_first := a_feed.ring_first_time
				ring_last := a_feed.ring_last_time
			end
			stash_count := a_feed.stash_count
			if stash_count > 0 then
				stash_first := a_feed.stash_first_time
				stash_last := a_feed.stash_last_time
			end
			stash_ready := has_return_point and stash_count > 0 and a_feed.stash_return_serial = a_feed.return_serial
		end

feature {NONE} -- Work

	reader: VIDEO_READER
			-- The decoder.

	reposition_needed: BOOLEAN
			-- Did filling the stash move the reader away from the ring's end?

	seeks: INTEGER
			-- Seeks made since the file opened.

	was_busy: BOOLEAN
			-- Did this turn decode or seek?

	apply (a_feed: separate VIDEO_FEED)
			-- Act on the wishes, then serve the wanted time.
		do
			if path_changed then
				path_changed := False
				open_file (a_feed)
			end
			if reader.is_open and not reader.has_error then
				if size_changed then
					size_changed := False
					resize
						-- the feed dropped both stores when the size changed
					return_changed := has_return_point
					note_stores (a_feed)
				end
				if return_changed then
					return_changed := False
					if has_return_point then
						fill_stash (a_feed)
					end
				end
				serve (a_feed)
				if reader.has_error then
					publish_error (a_feed, reader.last_error)
				end
				publish_counts (a_feed, reader.decoded_count, seeks, reader.is_at_end)
			else
				size_changed := False
				return_changed := False
			end
		end

	open_file (a_feed: separate VIDEO_FEED)
			-- Close the old file and open `path'.
		do
			was_busy := True
			reader.close
			seeks := 0
			reposition_needed := False
			if path.is_empty then
				publish_open (a_feed, path_serial, False, 0, 0, 0.0, 0.0, reader.Default_frame_duration, "")
			else
				reader.open (path)
				if reader.is_open then
					size_changed := False
					resize
					publish_open (a_feed, path_serial, True, reader.width, reader.height, reader.duration, reader.frame_rate, reader.frame_duration, "")
					return_changed := has_return_point
				else
					publish_open (a_feed, path_serial, False, 0, 0, 0.0, 0.0, reader.Default_frame_duration, reader.last_error)
				end
			end
			note_stores (a_feed)
		end

	resize
			-- Scale to the size asked for (the decoded size when none).
		require
			open: reader.is_open
		do
			if size_width > 0 and size_height > 0 then
				reader.set_output_size (size_width, size_height)
			else
				reader.set_output_size (reader.width, reader.height)
			end
		end

	fill_stash (a_feed: separate VIDEO_FEED)
			-- Decode the pictures from the return point on into the stash.
		require
			open: reader.is_open
		local
			l_most, n: INTEGER
			l_done: BOOLEAN
		do
			was_busy := True
			drop_stash (a_feed)
			l_most := ((a_feed.Stash_seconds / reader.frame_duration).ceiling + 1).min (a_feed.Stash_bytes_limit // reader.frame_bytes.max (1)).max (1)
			seek_reader (return_point)
			from
			until
				l_done
			loop
				if reader.has_error or not reader.has_frame or n >= l_most or reader.frame_time > return_point + a_feed.Stash_seconds then
					l_done := True
				else
					put (a_feed, True)
					n := n + 1
					if reader.is_at_end then
						l_done := True
					else
						reader.read_next
						if reader.is_at_end then
							l_done := True
						end
					end
				end
			end
			finish_stash (a_feed, return_serial)
			reposition_needed := True
			note_stores (a_feed)
		end

	serve (a_feed: separate VIDEO_FEED)
			-- Keep the ring holding the picture showing at `wanted' and the ones after it.
		local
			l_in_stash, l_after_stash: BOOLEAN
			l_gap: REAL_64
		do
			l_gap := reader.frame_duration * 1.5
			l_in_stash := stash_ready and then (wanted >= stash_first - Time_tolerance and wanted <= stash_last + l_gap)
			if ring_count = 0 then
				if l_in_stash then
					l_after_stash := True
				else
					start_at (a_feed, wanted)
				end
			elseif wanted < ring_first - Time_tolerance then
					-- jumped back before the ring
				if l_in_stash then
					if ring_first > stash_last + l_gap then
						drop_ring (a_feed)
						l_after_stash := True
					end
				else
					drop_ring (a_feed)
					start_at (a_feed, wanted)
				end
			elseif wanted > ring_last + Jump_seconds then
					-- jumped ahead of the ring
				drop_ring (a_feed)
				if l_in_stash then
					l_after_stash := True
				else
					start_at (a_feed, wanted)
				end
			else
				drop_before (a_feed, wanted)
			end
			if l_after_stash then
					-- the stash shows the first pictures; the ring goes on after its last
				seek_reader (stash_last)
				reposition_needed := False
			elseif reposition_needed and ring_count > 0 then
				seek_reader (ring_last)
				reposition_needed := False
			end
			fill_ahead (a_feed)
		end

	start_at (a_feed: separate VIDEO_FEED; a_seconds: REAL_64)
			-- Seek to `a_seconds' and put the picture showing there into the ring.
		do
			seek_reader (a_seconds)
			reposition_needed := False
			if reader.has_frame and not reader.has_error then
				put (a_feed, False)
			end
		end

	fill_ahead (a_feed: separate VIDEO_FEED)
			-- Decode until the ring is full or the file ends.
		do
			from
			until
				ring_count >= a_feed.Ring_capacity or reader.is_at_end or reader.has_error
			loop
				reader.read_next
				was_busy := True
				if reader.has_frame and not reader.is_at_end and not reader.has_error then
					put (a_feed, False)
				end
			end
		end

	seek_reader (a_seconds: REAL_64)
			-- Seek the reader.
		do
			reader.seek (a_seconds.max (0.0))
			seeks := seeks + 1
			was_busy := True
		end

feature {NONE} -- Calls on the feed

	put (a_feed: separate VIDEO_FEED; a_to_stash: BOOLEAN)
			-- Copy the reader's picture into the ring or the stash, and wait for the copy.
		do
			a_feed.put_picture (a_to_stash, size_serial, reader.output_width, reader.output_height, reader.frame_time, reader.frame.item)
				-- a query: the command above copies from our memory, so wait until it has
			ring_count := a_feed.ring_count
			if ring_count > 0 then
				ring_first := a_feed.ring_first_time
				ring_last := a_feed.ring_last_time
			end
		end

	drop_before (a_feed: separate VIDEO_FEED; a_seconds: REAL_64)
			-- Drop the ring's pictures over by `a_seconds'.
		do
			a_feed.drop_before (a_seconds)
			note_stores (a_feed)
		end

	drop_ring (a_feed: separate VIDEO_FEED)
			-- Empty the ring.
		do
			a_feed.drop_ring
			ring_count := a_feed.ring_count
		end

	drop_stash (a_feed: separate VIDEO_FEED)
			-- Empty the stash.
		do
			a_feed.drop_stash
			stash_count := a_feed.stash_count
		end

	finish_stash (a_feed: separate VIDEO_FEED; a_serial: INTEGER)
			-- Say the stash is full.
		do
			a_feed.finish_stash (a_serial)
		end

	publish_open (a_feed: separate VIDEO_FEED; a_serial: INTEGER; a_open: BOOLEAN; a_width, a_height: INTEGER; a_duration, a_rate, a_frame_duration: REAL_64; a_error: READABLE_STRING_GENERAL)
			-- Answer an open request.
		do
			a_feed.publish_open (a_serial, a_open, a_width, a_height, a_duration, a_rate, a_frame_duration, a_error)
			ring_count := a_feed.ring_count
			stash_count := a_feed.stash_count
		end

	publish_error (a_feed: separate VIDEO_FEED; a_error: READABLE_STRING_GENERAL)
			-- Say decoding failed.
		do
			a_feed.publish_error (a_error)
		end

	publish_counts (a_feed: separate VIDEO_FEED; a_decoded, a_seeks: INTEGER; a_at_end: BOOLEAN)
			-- Publish the tallies.
		do
			a_feed.publish_counts (a_decoded, a_seeks, a_at_end)
		end

	tell_stopped (a_feed: separate VIDEO_FEED)
			-- Say the worker stopped.
		do
			a_feed.tell_stopped
		end

feature {NONE} -- Constants

	environment: EXECUTION_ENVIRONMENT
			-- For `sleep'.

	Idle_nanoseconds: INTEGER_64 = 2_000_000
			-- Sleep between idle turns.

	Jump_seconds: REAL_64 = 0.5
			-- A wanted time this far past the ring's end is reached by seeking, not decoding on.

	Time_tolerance: REAL_64 = 0.001
			-- As VIDEO_READER's.

end
