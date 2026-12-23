; Streaming error test fixture
; Contains commands that parse locally but the controller rejects mid-stream.
; All coordinates well within work envelope, Z positive.
G90 G21 G17

; Valid preamble
S8000 M3
G0 X10.000 Y10.000
G0 Z5.000

; --- Error triggers ---

; Feed move with no feed rate set (error:22 — undefined feed rate)
; G1 requires F word to have been set; if this is the first G1 in the
; session and no F was issued, grblHAL returns error:22.
G1 X20.000 Y10.000

; Now set a feed rate so subsequent lines work
G1 X30.000 Y10.000 F500

; Arc with small radius mismatch (error:33 — invalid target)
; Center at (32.5, 10), radius from start = 2.5, but endpoint is 6mm away
; from center — enough mismatch to fail, small enough to stay in envelope.
G2 X35.000 Y15.000 I2.500 J0.000

; Valid move to keep the stream going
G1 X40.000 Y20.000

; Another bad arc — endpoint unreachable from center
G3 X45.000 Y15.000 I2.500 J0.000

; Valid finish
G0 Z10.000
G0 X0.000 Y0.000
M5
M30
