; ==============================================================================
; THE WIREFRAME DIMENSION - AY-3-8912 Soundtrack & Sequencer
;
; Dark electronic sci-fi soundtrack using all 3 AY channels:
;   Channel A: Hypnotic evolving minor/Phrygian 16th-note arpeggios
;   Channel B: Deep pulsing sub-bass with rhythmic octave accents
;   Channel C: Melancholic atmospheric pads, dissonant accents, subtle noise
;              pulses, and futuristic breakaway vessel shimmer sweeps.
;
; Included by wireframe_dimension.asm (PASMO-compatible).
; ==============================================================================

SONG_TEMPO      EQU 6           ; 50 Hz ticks per 16th-note step (~125 BPM)
SONG_ORDER_LEN  EQU 16          ; 16 bars before seamless loop

; ------------------------------------------------------------------------------
; INITIALIZE AY-3-8912 & SEQUENCER STATE
; ------------------------------------------------------------------------------
Music_Init:
        XOR A
        LD (MUSIC_TICK), A
        LD (MUSIC_STEP), A
        LD (MUSIC_ORDER_IDX), A
        LD (MUSIC_VOL_A), A
        LD (MUSIC_VOL_B), A
        LD (MUSIC_VOL_C), A
        LD (MUSIC_ACCENT_REQ), A
        LD (MUSIC_ACCENT_TMR), A

        LD A, 0x38              ; Tone A/B/C enabled, Noise disabled
        LD (MUSIC_MIXER), A

        LD B, 14
        XOR A
mi_clr_loop:
        PUSH AF
        LD E, 0
        CALL AY_Write_Reg       ; AY_Write_Reg preserves BC
        POP AF
        INC A
        DJNZ mi_clr_loop

        LD A, 7
        LD E, 0x38
        CALL AY_Write_Reg
        LD A, 6
        LD E, 12
        CALL AY_Write_Reg
        RET

; ------------------------------------------------------------------------------
; 50 Hz INTERRUPT-DRIVEN MUSIC UPDATE
; ------------------------------------------------------------------------------
Music_Update:
        ; Check breakaway vessel sonic accent request
        LD A, (MUSIC_ACCENT_REQ)
        OR A
        JR Z, mu_no_new_acc
        XOR A
        LD (MUSIC_ACCENT_REQ), A
        LD A, 20
        LD (MUSIC_ACCENT_TMR), A
        LD HL, 126              ; Start sweep at A5
        LD (MUSIC_ACCENT_PER), HL
mu_no_new_acc:

        LD A, (MUSIC_TICK)
        OR A
        JR NZ, mu_tick_env
        CALL Music_Trigger_Step

mu_tick_env:
        ; Channel A pluck decay
        LD A, (MUSIC_VOL_A)
        OR A
        JR Z, mu_env_a_done
        DEC A
        LD (MUSIC_VOL_A), A
mu_env_a_done:
        ; Channel B pulsing bass decay
        LD A, (MUSIC_VOL_B)
        CP 2
        JR C, mu_env_b_zero
        SUB 2
        JR mu_env_b_set
mu_env_b_zero:
        XOR A
mu_env_b_set:
        LD (MUSIC_VOL_B), A

        ; Channel C atmosphere or breakaway accent sweep
        LD A, (MUSIC_ACCENT_TMR)
        OR A
        JR Z, mu_normal_c

        DEC A
        LD (MUSIC_ACCENT_TMR), A
        LD HL, (MUSIC_ACCENT_PER)
        LD DE, 14
        ADD HL, DE
        LD (MUSIC_ACCENT_PER), HL

        LD A, 4
        LD E, L
        CALL AY_Write_Reg
        LD A, 5
        LD E, H
        CALL AY_Write_Reg

        LD A, 6
        LD E, 7
        CALL AY_Write_Reg

        LD A, 7
        LD E, 0x18              ; Tone A/B/C on, Noise C on
        CALL AY_Write_Reg

        LD A, (MUSIC_ACCENT_TMR)
        SRL A
        ADD A, 4
        CP 15
        JR C, mu_acc_vol_ok
        LD A, 14
mu_acc_vol_ok:
        LD (MUSIC_VOL_C), A
        JR mu_write_vols

mu_normal_c:
        LD A, (MUSIC_TICK)
        CP 2
        JR C, mu_keep_mixer
        LD A, 0x38
        LD (MUSIC_MIXER), A
mu_keep_mixer:
        LD A, (MUSIC_MIXER)
        LD E, A
        LD A, 7
        CALL AY_Write_Reg

        LD A, (MUSIC_TICK)
        AND 0x01
        JR NZ, mu_write_vols
        LD A, (MUSIC_VOL_C)
        OR A
        JR Z, mu_write_vols
        DEC A
        LD (MUSIC_VOL_C), A

mu_write_vols:
        LD A, (MUSIC_VOL_A)
        LD E, A
        LD A, 8
        CALL AY_Write_Reg

        LD A, (MUSIC_VOL_B)
        LD E, A
        LD A, 9
        CALL AY_Write_Reg

        LD A, (MUSIC_VOL_C)
        LD E, A
        LD A, 10
        CALL AY_Write_Reg

        LD A, (MUSIC_TICK)
        INC A
        CP SONG_TEMPO
        JR C, mu_save_tick
        XOR A
        LD (MUSIC_TICK), A

        LD A, (MUSIC_STEP)
        INC A
        AND 0x0F
        LD (MUSIC_STEP), A
        RET NZ

        LD A, (MUSIC_ORDER_IDX)
        INC A
        CP SONG_ORDER_LEN
        JR C, mu_save_ord
        XOR A
mu_save_ord:
        LD (MUSIC_ORDER_IDX), A
        RET

mu_save_tick:
        LD (MUSIC_TICK), A
        RET

; ------------------------------------------------------------------------------
; TRIGGER NOTES FOR CURRENT (ORDER_IDX, STEP)
; ------------------------------------------------------------------------------
Music_Trigger_Step:
        LD A, (MUSIC_ORDER_IDX)
        LD L, A
        LD H, 0
        LD D, H
        LD E, L
        ADD HL, HL
        ADD HL, DE
        LD DE, SONG_ORDER_TAB
        ADD HL, DE

        LD B, (HL)              ; Pattern A
        INC HL
        LD C, (HL)              ; Pattern B
        INC HL
        LD D, (HL)              ; Pattern C
        PUSH DE
        PUSH BC

        ; Channel A (Lead Arpeggio)
        LD A, B
        CALL Get_Pattern_Note
        OR A
        JR Z, mts_skip_a
        CALL Load_AY_Period_HL
        LD A, 0
        LD E, L
        CALL AY_Write_Reg
        LD A, 1
        LD E, H
        CALL AY_Write_Reg
        LD A, 12
        LD (MUSIC_VOL_A), A
mts_skip_a:

        ; Channel B (Pulsing Bass)
        POP BC
        LD A, C
        CALL Get_Pattern_Note
        OR A
        JR Z, mts_skip_b
        CALL Load_AY_Period_HL
        LD A, 2
        LD E, L
        CALL AY_Write_Reg
        LD A, 3
        LD E, H
        CALL AY_Write_Reg
        LD A, 14
        LD (MUSIC_VOL_B), A
mts_skip_b:

        ; Channel C (Atmosphere + Subtle Percussion)
        POP DE
        LD A, (MUSIC_ACCENT_TMR)
        OR A
        RET NZ

        LD A, D
        CALL Get_Pattern_Note
        OR A
        JR Z, mts_chk_hat
        CP 0xFE
        JR Z, mts_hat_only
        CALL Load_AY_Period_HL
        LD A, 4
        LD E, L
        CALL AY_Write_Reg
        LD A, 5
        LD E, H
        CALL AY_Write_Reg
        LD A, 0x38
        LD (MUSIC_MIXER), A
        LD A, 10
        LD (MUSIC_VOL_C), A
        RET

mts_hat_only:
        LD A, 6
        LD E, 3
        CALL AY_Write_Reg
        LD A, 0x1C              ; Tone A/B on, Tone C off, Noise C on
        LD (MUSIC_MIXER), A
        LD A, 7
        LD (MUSIC_VOL_C), A
        RET

mts_chk_hat:
        LD A, 0x38
        LD (MUSIC_MIXER), A
        RET

Get_Pattern_Note:
        LD L, A
        LD H, 0
        ADD HL, HL
        ADD HL, HL
        ADD HL, HL
        ADD HL, HL
        LD DE, PATTERNS_DATA
        ADD HL, DE
        LD A, (MUSIC_STEP)
        LD E, A
        LD D, 0
        ADD HL, DE
        LD A, (HL)
        RET

Load_AY_Period_HL:
        DEC A
        AND 0x1F
        ADD A, A
        LD L, A
        LD H, 0
        LD DE, AY_NOTE_PERIODS
        ADD HL, DE
        LD E, (HL)
        INC HL
        LD D, (HL)
        EX DE, HL
        RET

; Write E to AY register A (preserves BC)
AY_Write_Reg:
        PUSH BC
        LD BC, PORT_AY_REG
        OUT (C), A
        LD BC, PORT_AY_DATA
        OUT (C), E
        POP BC
        RET

; ------------------------------------------------------------------------------
; 12-BIT AY-3-8912 TONE PERIOD TABLE (ZX Spectrum 128K @ 1.7734 MHz)
; ------------------------------------------------------------------------------
AY_NOTE_PERIODS:
        DW 2015, 1902, 1695, 1510, 1345, 1270, 1131, 1067 ; 1..8:   A1..G#2
        DW 1008,  951,  847,  755,  673,  635,  565,  534 ; 9..16:  A2..G#3
        DW  504,  476,  424,  377,  336,  317,  283,  267 ; 17..24: A3..G#4
        DW  252,  238,  212,  189,  168,  159,  141,  126 ; 25..32: A4..A5

N_REST  EQU 0
N_HAT   EQU 0xFE

N_A1    EQU 1
N_Bb1   EQU 2
N_C2    EQU 3
N_D2    EQU 4
N_E2    EQU 5
N_F2    EQU 6
N_G2    EQU 7
N_Gs2   EQU 8

N_A2    EQU 9
N_Bb2   EQU 10
N_C3    EQU 11
N_D3    EQU 12
N_E3    EQU 13
N_F3    EQU 14
N_G3    EQU 15
N_Gs3   EQU 16

N_A3    EQU 17
N_Bb3   EQU 18
N_C4    EQU 19
N_D4    EQU 20
N_E4    EQU 21
N_F4    EQU 22
N_G4    EQU 23
N_Gs4   EQU 24

N_A4    EQU 25
N_Bb4   EQU 26
N_C5    EQU 27
N_D5    EQU 28
N_E5    EQU 29
N_F5    EQU 30
N_G5    EQU 31
N_A5    EQU 32

; ------------------------------------------------------------------------------
; 16-BAR SONG ARRANGEMENT (PatA, PatB, PatC)
; ------------------------------------------------------------------------------
SONG_ORDER_TAB:
        DB 0, 4, 7              ; Bar  1
        DB 0, 4, 6              ; Bar  2
        DB 1, 5, 7              ; Bar  3
        DB 2, 5, 6              ; Bar  4
        DB 0, 4, 6              ; Bar  5
        DB 3, 4, 7              ; Bar  6
        DB 1, 5, 6              ; Bar  7
        DB 2, 5, 7              ; Bar  8
        DB 0, 4, 6              ; Bar  9
        DB 3, 4, 7              ; Bar 10
        DB 1, 5, 6              ; Bar 11
        DB 2, 5, 7              ; Bar 12
        DB 3, 4, 6              ; Bar 13
        DB 2, 5, 6              ; Bar 14
        DB 1, 5, 7              ; Bar 15
        DB 0, 4, 7              ; Bar 16

; ------------------------------------------------------------------------------
; 8 PATTERNS (16 steps each)
; ------------------------------------------------------------------------------
PATTERNS_DATA:
        ; Pattern 0: Channel A - Hypnotic A Minor Arpeggio
        DB N_A3, N_E4, N_A4, N_C5, N_A4, N_E4, N_C4, N_E4
        DB N_A3, N_E4, N_A4, N_E5, N_C5, N_A4, N_E4, N_C4

        ; Pattern 1: Channel A - Melancholic F / D Minor Shift
        DB N_F3, N_C4, N_F4, N_A4, N_F4, N_C4, N_A3, N_C4
        DB N_D3, N_A3, N_D4, N_F4, N_D4, N_A3, N_F3, N_A3

        ; Pattern 2: Channel A - Phrygian Bb / G# Dissonant Tension
        DB N_Bb3, N_F4, N_Bb4, N_D5, N_Bb4, N_F4, N_D4, N_F4
        DB N_E3, N_Gs3, N_E4, N_Gs4, N_E4, N_D4, N_C4, N_Gs3

        ; Pattern 3: Channel A - Ascending Sci-Fi Lead Sequence
        DB N_A3, N_C4, N_E4, N_A4, N_E4, N_C5, N_A4, N_E5
        DB N_F5, N_E5, N_C5, N_A4, N_E4, N_Gs4, N_A4, N_E4

        ; Pattern 4: Channel B - Deep Pulsing A1/A2 Bassline
        DB N_A1, N_REST, N_A1, N_A2, N_A1, N_REST, N_A1, N_REST
        DB N_A1, N_REST, N_A1, N_A2, N_C2, N_REST, N_E2, N_REST

        ; Pattern 5: Channel B - Moving F2 / D2 / Bb1 / E2 Bassline
        DB N_F2, N_REST, N_F2, N_F3, N_D2, N_REST, N_D2, N_REST
        DB N_Bb1, N_REST, N_Bb1, N_Bb2, N_E2, N_REST, N_Gs2, N_REST

        ; Pattern 6: Channel C - Sustained Atmospheric Chimes & Dissonant Fifths
        DB N_E5, N_REST, N_REST, N_REST, N_REST, N_REST, N_HAT, N_REST
        DB N_F5, N_REST, N_REST, N_REST, N_Bb4, N_REST, N_HAT, N_REST

        ; Pattern 7: Channel C - Minimalist Dark Pulse & Noise Percussion
        DB N_A4, N_REST, N_HAT, N_REST, N_E5, N_REST, N_HAT, N_REST
        DB N_C5, N_REST, N_HAT, N_REST, N_Gs4, N_REST, N_HAT, N_REST
