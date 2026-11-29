note
	description: "One picture in a VIDEO_FEED store: its pixels, its time and its serial number."
	author: "Larry Rix"

class
	VIDEO_FEED_SLOT

create
	make

feature {NONE} -- Initialization

	make (a_bytes: INTEGER)
			-- A slot for a picture of `a_bytes' bytes.
		require
			bytes_positive: a_bytes > 0
		do
			create data.make (a_bytes)
		ensure
			sized: data.count = a_bytes
		end

feature -- Access

	data: MANAGED_POINTER
			-- The pixels, BGRA, top row first.

	time: REAL_64
			-- Seconds from the first picture.

	serial: INTEGER_64
			-- Unique within its feed.

feature -- Element change

	set_time (a_seconds: REAL_64)
			-- Set `time'.
		do
			time := a_seconds
		ensure
			set: time = a_seconds
		end

	set_serial (a_serial: INTEGER_64)
			-- Set `serial'.
		do
			serial := a_serial
		ensure
			set: serial = a_serial
		end

end
