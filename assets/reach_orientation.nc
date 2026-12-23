; Reach orientation — the auto camera faces the lookahead side on
; Footprint: 20..260 x 15..150 x -1..5 mm from the work origin, which sits
; at the stock's front-left corner with Z0 on its top
; Purpose: one section per case of the reach's axis, at F2400 so the
; lookahead spans well past the minimum framing extent. Watch the camera
; with the user off it:
;   1. raster along X: already side on, so no turn, steady at reversals
;   2. raster along Y: turns about a quarter turn toward a side view
;   3. diagonal back and forth: turns partway and holds at reversals
;   4. circles: a round reach, so the ordinary orbit
;   5. plunges in place: a vertical reach, so the ordinary orbit
G17 G21 G90 G94
G0 Z5

; ===== 1: raster along X =====
G0 X20 Y20
G1 Z-1 F600
G1 X220 Y20 F2400
G1 Y30
G1 X20 Y30 F2400
G1 Y40
G1 X220 Y40 F2400
G1 Y50
G1 X20 Y50 F2400
G1 Y60
G1 X220 Y60 F2400
G1 Y70
G1 X20 Y70 F2400
G1 Y80
G0 Z5

; ===== 2: raster along Y =====
G0 X230 Y15
G1 Z-1 F600
G1 X230 Y150 F2400
G1 X235
G1 X235 Y15 F2400
G1 X240
G1 X240 Y150 F2400
G1 X245
G1 X245 Y15 F2400
G1 X250
G1 X250 Y150 F2400
G1 X255
G1 X255 Y15 F2400
G0 Z5

; ===== 3: diagonal back and forth =====
G0 X20 Y90
G1 Z-1 F600
G1 X150 Y150 F2400
G1 X20 Y90
G1 X150 Y150 F2400
G1 X20 Y90
G1 X150 Y150 F2400
G1 X20 Y90
G0 Z5

; ===== 4: circles =====
G0 X130 Y40
G1 Z-1 F600
G2 X130 Y40 I30 J0 F2400
G2 X130 Y40 I30 J0 F2400
G2 X130 Y40 I30 J0 F2400
G2 X130 Y40 I30 J0 F2400
G0 Z5

; ===== 5: plunges in place =====
G0 X200 Y100
G1 Z-1 F300
G0 Z5
G1 Z-1 F300
G0 Z5
G1 Z-1 F300
G0 Z5
G0 X0 Y0
M30
