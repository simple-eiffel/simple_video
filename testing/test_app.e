note
	description: "Test application for SIMPLE_VIDEO (run from the library folder: the fixture is testing/media/barcode_6s.mp4)"
	author: "Larry Rix"

class
	TEST_APP

create
	make

feature {NONE} -- Initialization

	make
			-- Run every test and report.
		do
			create lib_tests
			print ("Running SIMPLE_VIDEO tests...%N%N")
			run_test (agent lib_tests.test_open_facts, "test_open_facts")
			run_test (agent lib_tests.test_every_picture_in_order, "test_every_picture_in_order")
			run_test (agent lib_tests.test_seek_exact, "test_seek_exact")
			run_test (agent lib_tests.test_seek_random, "test_seek_random")
			run_test (agent lib_tests.test_scaled, "test_scaled")
			run_test (agent lib_tests.test_end, "test_end")
			run_test (agent lib_tests.test_bad_files, "test_bad_files")
			run_test (agent lib_tests.test_late_video, "test_late_video")
			run_test (agent lib_tests.test_decode_speed, "test_decode_speed")
			run_test (agent lib_tests.test_feed_follows_time, "test_feed_follows_time")
			run_test (agent lib_tests.test_feed_loop_return, "test_feed_loop_return")
			run_test (agent lib_tests.test_feed_bad_file, "test_feed_bad_file")
			print ("%N========================%N")
			print ("Results: " + passed.out + " passed, " + failed.out + " failed%N")
			if failed > 0 then
				print ("TESTS FAILED%N")
			else
				print ("ALL TESTS PASSED%N")
			end
		end

feature {NONE} -- Test Infrastructure

	lib_tests: LIB_TESTS
			-- The tests.

	run_test (a_test: PROCEDURE; a_name: STRING)
			-- Run a single test.
		local
			l_failed: BOOLEAN
		do
			if not l_failed then
				print ("[RUN ] " + a_name + "%N")
				a_test.call (Void)
				passed := passed + 1
				print ("[PASS] " + a_name + "%N")
			end
		rescue
			l_failed := True
			failed := failed + 1
			print ("[FAIL] " + a_name + "%N")
			if attached (create {EXCEPTION_MANAGER}).last_exception as al_e and then attached al_e.description as al_why then
				print ("       why: " + al_why.to_string_8 + "%N")
			end
			retry
		end

	passed: INTEGER
	failed: INTEGER

end
