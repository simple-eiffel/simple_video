note
	description: "[
		The object a viewer (a window) and a VIDEO_FEED_WORKER share, each on its own processor.
		The viewer says what it wants (a file, a picture size, the time it is about to show, a
		return point); the worker reads those, decodes ahead and puts pictures in. The viewer asks
		for the picture showing at a time and copies it out. Each side holds the feed for one short
		call, so a slow decode never stalls the window and a busy window never stalls the decoder.

		Wishes are states, not a queue: the latest one wins, and each carries a serial number so
		the worker sees that it changed.

		Pictures live in two stores. The ring holds the pictures from the one showing at the wanted
		time onward, at most `Ring_capacity'. The stash holds the pictures from the return point on,
		about `Stash_seconds' of them, so a loop that jumps back to its start shows its first
		pictures at once while the worker seeks and decodes on.

		Payloads are copied in and copied out (the rule of simple_gui's GUI_MAILBOX). Each picture
		has a serial number; a viewer copies a picture only when the serial differs from the one it
		shows. Commands that copy from or to a POINTER return at once to a caller on another
		processor: follow each with a query on the feed before reusing that memory.
	]"
	author: "Larry Rix"

class
	VIDEO_FEED

inherit
	VIDEO_SEPARATE_TEXT

create
	make

feature {NONE} -- Initialization

	make
			-- A feed with no file.
		do
			create wanted_path.make_empty
			create last_error.make_empty
			create ring.make (Ring_capacity)
			create stash.make (16)
			create spare.make (Ring_capacity)
		ensure
			nothing_open: not is_open and not is_opening
			empty: ring_count = 0 and stash_count = 0
		end

feature -- Wishes from the viewer

	open (a_path: separate READABLE_STRING_GENERAL)
			-- Ask for the video at `a_path' (the current one is closed first).
		require
			path_given: not a_path.is_empty
		do
			wanted_path := copied_text (a_path)
			path_serial := path_serial + 1
			is_opening := True
			is_open := False
			has_error := False
			last_error.wipe_out
			drop_all
		ensure
			opening: is_opening and not is_open
			asked: path_serial = old path_serial + 1
		end

	close
			-- Ask for no video.
		do
			wanted_path.wipe_out
			path_serial := path_serial + 1
			is_opening := False
			is_open := False
			drop_all
		ensure
			closed: not is_open and not is_opening
		end

	set_output_size (a_width, a_height: INTEGER)
			-- Ask for pictures of `a_width' by `a_height' pixels (pictures of the old size are dropped).
		require
			width_valid: a_width >= 1 and a_width <= Max_side
			height_valid: a_height >= 1 and a_height <= Max_side
		do
			if a_width /= wanted_width or a_height /= wanted_height then
				wanted_width := a_width
				wanted_height := a_height
				size_serial := size_serial + 1
				drop_all
				spare.wipe_out
			end
		ensure
			width_set: wanted_width = a_width
			height_set: wanted_height = a_height
		end

	want (a_seconds: REAL_64)
			-- The viewer is about to show the picture at `a_seconds'.
		require
			not_negative: a_seconds >= 0.0
		do
			wanted_time := a_seconds
		ensure
			set: wanted_time = a_seconds
		end

	set_return_point (a_seconds: REAL_64)
			-- Keep the pictures from `a_seconds' on ready, for a jump back to it.
		require
			not_negative: a_seconds >= 0.0
		do
			if not has_return_point or a_seconds /= return_point then
				return_point := a_seconds
				has_return_point := True
				return_serial := return_serial + 1
				drop_stash
			end
		ensure
			set: has_return_point and return_point = a_seconds
		end

	clear_return_point
			-- Keep no return point.
		do
			if has_return_point then
				has_return_point := False
				return_serial := return_serial + 1
				drop_stash
			end
		ensure
			cleared: not has_return_point
		end

	quit
			-- Ask the worker to close the file and stop.
		do
			quit_requested := True
		ensure
			asked: quit_requested
		end

feature -- Wishes, as the worker reads them

	wanted_path: STRING_32
			-- The file asked for; empty for none.

	path_serial: INTEGER
			-- Counts `open' and `close' calls.

	wanted_width, wanted_height: INTEGER
			-- Picture size asked for; 0 for the decoded size.

	size_serial: INTEGER
			-- Counts size changes.

	wanted_time: REAL_64
			-- The time the viewer is about to show.

	return_point: REAL_64
			-- Where a jump back lands, when `has_return_point'.

	has_return_point: BOOLEAN
			-- Is a return point set?

	return_serial: INTEGER
			-- Counts return point changes.

	quit_requested: BOOLEAN
			-- Should the worker stop?

	has_stopped: BOOLEAN
			-- Has the worker stopped?

feature -- Status, as the worker publishes it

	is_opening: BOOLEAN
			-- Is a file asked for and not yet open (or failed)?

	is_open: BOOLEAN
			-- Is the file open?

	has_error: BOOLEAN
			-- Did opening or decoding fail?

	last_error: STRING_32
			-- What failed.

	width, height: INTEGER
			-- The open file's picture size.

	duration: REAL_64
			-- Its length in seconds.

	frame_rate: REAL_64
			-- Its pictures a second (0 when it states none).

	frame_duration: REAL_64
			-- Seconds a picture lasts.

	open_serial: INTEGER
			-- The `path_serial' the published status answers.

	output_width, output_height: INTEGER
			-- Size of the pictures in the stores.

	ring_count: INTEGER
			-- Pictures in the ring.
		do
			Result := ring.count
		end

	stash_count: INTEGER
			-- Pictures in the stash.
		do
			Result := stash.count
		end

	ring_first_time: REAL_64
			-- Time of the ring's first picture.
		require
			not_empty: ring_count > 0
		do
			Result := ring.first.time
		end

	ring_last_time: REAL_64
			-- Time of the ring's last picture.
		require
			not_empty: ring_count > 0
		do
			Result := ring.last.time
		end

	stash_first_time: REAL_64
			-- Time of the stash's first picture.
		require
			not_empty: stash_count > 0
		do
			Result := stash.first.time
		end

	stash_last_time: REAL_64
			-- Time of the stash's last picture.
		require
			not_empty: stash_count > 0
		do
			Result := stash.last.time
		end

	is_at_end: BOOLEAN
			-- Has the worker decoded the last picture into the ring?

	stash_return_serial: INTEGER
			-- The `return_serial' the stash was filled for (it is complete when this equals `return_serial').

	decoded_count: INTEGER
			-- Pictures the worker has decoded since the file opened.

	seek_count: INTEGER
			-- Seeks the worker has made since the file opened.

feature -- Pictures, for the viewer

	serial_for (a_seconds: REAL_64): INTEGER_64
			-- Serial of the picture showing at `a_seconds' (the last one that starts no later), from
			-- the ring or the stash; 0 when neither holds it.
		do
			Result := serial_in (ring, a_seconds)
			if Result = 0 then
				Result := serial_in (stash, a_seconds)
			end
		end

	time_of (a_serial: INTEGER_64): REAL_64
			-- Time of the picture with `a_serial'.
		require
			held: holds (a_serial)
		do
			if attached slot_with (a_serial) as al_slot then
				Result := al_slot.time
			end
		end

	holds (a_serial: INTEGER_64): BOOLEAN
			-- Does a store hold the picture with `a_serial'?
		do
			Result := slot_with (a_serial) /= Void
		end

	copy_picture_to (a_serial: INTEGER_64; a_target: POINTER)
			-- Copy the picture with `a_serial' (`output_width' * `output_height' * 4 bytes) to `a_target'.
		require
			held: holds (a_serial)
			target_given: a_target /= default_pointer
		do
			if attached slot_with (a_serial) as al_slot then
				a_target.memory_copy (al_slot.data.item, al_slot.data.count)
			end
		end

feature -- From the worker

	publish_open (a_serial: INTEGER; a_open: BOOLEAN; a_width, a_height: INTEGER; a_duration, a_rate, a_frame_duration: REAL_64; a_error: separate READABLE_STRING_GENERAL)
			-- The worker answered open request `a_serial'.
		do
			if a_serial = path_serial then
				open_serial := a_serial
				is_opening := False
				is_open := a_open
				has_error := not a_open and not a_error.is_empty
				last_error := copied_text (a_error)
				width := a_width
				height := a_height
				duration := a_duration
				frame_rate := a_rate
				frame_duration := a_frame_duration
				decoded_count := 0
				seek_count := 0
				is_at_end := False
				drop_all
			end
		end

	publish_error (a_error: separate READABLE_STRING_GENERAL)
			-- Decoding failed.
		do
			has_error := True
			last_error := copied_text (a_error)
		end

	publish_counts (a_decoded, a_seeks: INTEGER; a_at_end: BOOLEAN)
			-- The worker's tallies.
		do
			decoded_count := a_decoded
			seek_count := a_seeks
			is_at_end := a_at_end
		end

	put_picture (a_to_stash: BOOLEAN; a_size_serial: INTEGER; a_width, a_height: INTEGER; a_time: REAL_64; a_data: POINTER)
			-- Copy a picture of `a_width' by `a_height' at `a_time' from `a_data' into the ring (or the
			-- stash); dropped when it was made for an old size. A full ring drops its first picture.
		require
			data_given: a_data /= default_pointer
			size_valid: a_width >= 1 and a_height >= 1
		local
			l_slot: VIDEO_FEED_SLOT
		do
			if a_size_serial = size_serial then
				output_width := a_width
				output_height := a_height
				if not a_to_stash and ring.count >= Ring_capacity then
					spare.extend (ring.first)
					ring.start
					ring.remove
				end
				if not spare.is_empty and then spare.last.data.count = a_width * a_height * 4 then
					l_slot := spare.last
					spare.finish
					spare.remove
				else
					create l_slot.make (a_width * a_height * 4)
				end
				l_slot.data.item.memory_copy (a_data, a_width * a_height * 4)
				l_slot.set_time (a_time)
				picture_serial := picture_serial + 1
				l_slot.set_serial (picture_serial)
				if a_to_stash then
					stash.extend (l_slot)
				else
					ring.extend (l_slot)
				end
			end
		end

	finish_stash (a_return_serial: INTEGER)
			-- The stash holds what return point `a_return_serial' asked for.
		do
			stash_return_serial := a_return_serial
		end

	drop_before (a_seconds: REAL_64)
			-- Drop the ring's pictures that are over by `a_seconds' (each one whose next starts no later).
		do
			from
			until
				ring.count < 2 or else ring.i_th (2).time > a_seconds + Time_tolerance
			loop
				spare.extend (ring.first)
				ring.start
				ring.remove
			end
		end

	drop_ring
			-- Empty the ring.
		do
			from until ring.is_empty loop
				spare.extend (ring.last)
				ring.finish
				ring.remove
			end
			is_at_end := False
		ensure
			empty: ring_count = 0
		end

	drop_stash
			-- Empty the stash.
		do
			from until stash.is_empty loop
				spare.extend (stash.last)
				stash.finish
				stash.remove
			end
			stash_return_serial := 0
		ensure
			empty: stash_count = 0
		end

	tell_stopped
			-- The worker has stopped.
		do
			has_stopped := True
		end

feature -- Constants

	Ring_capacity: INTEGER = 8
			-- Most pictures the ring holds.

	Stash_seconds: REAL_64 = 1.5
			-- Seconds of pictures the stash keeps from the return point.

	Stash_bytes_limit: INTEGER = 100_000_000
			-- Most bytes the stash may use (large pictures get a shorter stash).

	Max_side: INTEGER = 16384
			-- Largest picture side, in pixels.

	Time_tolerance: REAL_64 = 0.001
			-- Seconds a picture may start after a time and still count as showing at it.

feature {NONE} -- Implementation

	ring, stash: ARRAYED_LIST [VIDEO_FEED_SLOT]
			-- The stores, each in time order.

	spare: ARRAYED_LIST [VIDEO_FEED_SLOT]
			-- Slots to reuse.

	picture_serial: INTEGER_64
			-- The last serial handed out.

	drop_all
			-- Empty both stores.
		do
			drop_ring
			drop_stash
		end

	serial_in (a_store: ARRAYED_LIST [VIDEO_FEED_SLOT]; a_seconds: REAL_64): INTEGER_64
			-- Serial of the picture in `a_store' showing at `a_seconds'; 0 when the store does not cover it.
		local
			i: INTEGER
		do
			if not a_store.is_empty and then a_store.first.time <= a_seconds + Time_tolerance then
				from
					i := 1
				until
					i = a_store.count or else a_store.i_th (i + 1).time > a_seconds + Time_tolerance
				loop
					i := i + 1
				end
				if i < a_store.count or else (a_store = ring and is_at_end) or else a_seconds < a_store.i_th (i).time + frame_duration.max (Time_tolerance) * 1.5 then
						-- the last picture counts only for its own length (past that, a later one is missing),
						-- except the file's last picture, which shows from then on
					Result := a_store.i_th (i).serial
				end
			end
		end

	slot_with (a_serial: INTEGER_64): detachable VIDEO_FEED_SLOT
			-- The slot holding the picture with `a_serial'.
		do
			across ring as ic until Result /= Void loop
				if ic.serial = a_serial then
					Result := ic
				end
			end
			across stash as ic until Result /= Void loop
				if ic.serial = a_serial then
					Result := ic
				end
			end
		end

invariant
	ring_bounded: ring_count <= Ring_capacity

end
