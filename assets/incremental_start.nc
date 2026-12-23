; Incremental program — every move is relative to where the run starts
; Footprint: 60x20mm at the start Z, no Z moves; ends where it started
; Purpose: check that validation places the program at the live position
; at rest, and that the run starts where the verdict was checked
G17 G21 G91 G94

; 20mm square
G1 X20 F600
G1 Y20
G1 X-20
G1 Y-20

; Semicircle through +10 Y, for progress along an arc
G2 X20 Y0 I10 J0

; One long move, then back to the start
G1 X40
G1 X-60

M2
