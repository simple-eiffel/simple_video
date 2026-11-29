note
	description: "Seconds on a steady clock that is never set back, for timing pictures against sound."
	author: "Larry Rix"

class
	VIDEO_CLOCK

feature -- Access

	seconds: REAL_64
			-- Seconds from an arbitrary start, steady and never going back.
		do
			Result := c_now
		end

feature {NONE} -- C

	c_now: REAL_64
		external
			"C inline use %"simple_video.h%""
		alias
			"return svid_now();"
		end

end
