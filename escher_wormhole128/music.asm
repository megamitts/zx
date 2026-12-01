; ============================================================================
; THE ESCHER WORMHOLE - AY-3-8912 Music Engine & Original Composition
; Target    : ZX Spectrum 128K (AY-3-8912 PSG at 1.7734 MHz, ports $FFFD/$BFFD)
; Assembler : Pasmo (included by escher_wormhole.asm)
;
; Arrangement:
;   Channel A : Hypnotic mathematical D-minor / Phrygian arpeggio sequence
;               with software decay envelope
;   Channel B : Deep atmospheric bass using AY hardware decay envelope (R11-R13)
;   Channel C : Crystalline high-register clockwork ticks + filtered noise pulses
;
; Timing:
;   Called at 50 Hz from IM 2 ISR. Uses only AF, BC, DE, HL, IX.
;   Does NOT touch AF', BC', DE', HL', or IY.
; ============================================================================

AY_REG_PORT     EQU $FFFD
AY_DATA_PORT    EQU $BFFD

MUS_SPEED       EQU 6               ; 50 Hz / 6 = 8.33 steps/sec (125 BPM 16ths)
SONG_LEN        EQU 8               ; 8 patterns * 64 steps = ~61.4s full loop

; Special pattern event tokens
N_NOISE         EQU $FD             ; Channel C percussive noise pulse
N_REST          EQU $FE             ; Silence channel
N_HOLD          EQU $FF             ; Sustain previous note & envelope

; Note indices into NOTE_TABLE (C1 = 0 .. B5 = 59)
N_C1            EQU 0
N_CS1           EQU 1
N_D1            EQU 2
N_DS1           EQU 3
N_E1            EQU 4
N_F1            EQU 5
N_FS1           EQU 6
N_G1            EQU 7
N_GS1           EQU 8
N_A1            EQU 9
N_AS1           EQU 10
N_B1            EQU 11

N_C2            EQU 12
N_CS2           EQU 13
N_D2            EQU 14
N_DS2           EQU 15
N_E2            EQU 16
N_F2            EQU 17
N_FS2           EQU 18
N_G2            EQU 19
N_GS2           EQU 20
N_A2            EQU 21
N_AS2           EQU 22
N_B2            EQU 23

N_C3            EQU 24
N_CS3           EQU 25
N_D3            EQU 26
N_DS3           EQU 27
N_E3            EQU 28
N_F3            EQU 29
N_FS3           EQU 30
N_G3            EQU 31
N_GS3           EQU 32
N_A3            EQU 33
N_AS3           EQU 34
N_B3            EQU 35

N_C4            EQU 36
N_CS4           EQU 37
N_D4            EQU 38
N_DS4           EQU 39
N_E4            EQU 40
N_F4            EQU 41
N_FS4           EQU 42
N_G4            EQU 43
N_GS4           EQU 44
N_A4            EQU 45
N_AS4           EQU 46
N_B4            EQU 47

N_C5            EQU 48
N_CS5           EQU 49
N_D5            EQU 50
N_DS5           EQU 51
N_E5            EQU 52
N_F5            EQU 53
N_FS5           EQU 54
N_G5            EQU 55
N_GS5           EQU 56
N_A5            EQU 57
N_AS5           EQU 58
N_B5            EQU 59

; ----------------------------------------------------------------------------
; MUSIC_INIT: Silence AY chip and reset sequencer state
; ----------------------------------------------------------------------------
MUSIC_INIT:
    ld hl, ay_regs
    ld b, 14
    xor a
mus_clr_regs:
    ld (hl), a
    inc hl
    djnz mus_clr_regs

    ; Default AY state:
    ; R6 = noise period 5 (crisp high pulse)
    ; R7 = %00111000 ($38): Tone A,B,C enabled; Noise A,B,C disabled
    ; R11/R12 = $0C30 (~0.45s hardware decay at 1.7734 MHz / 256)
    ; R13 = $00 (single decay \___)
    ld a, 5
    ld (ay_regs + 6), a
    ld a, $38
    ld (ay_regs + 7), a
    ld a, $30
    ld (ay_regs + 11), a
    ld a, $0C
    ld (ay_regs + 12), a
    xor a
    ld (ay_regs + 13), a

    ld a, 1
    ld (mus_tick), a                ; trigger step 0 immediately on first tick
    xor a
    ld (mus_step), a
    ld (mus_order_idx), a
    ld (cha_active), a
    ld (chb_active), a
    ld (chc_active), a
    ld (ay_env_trig), a
    ld (music_bar_pulse), a
    ld a, 12
    ld (cha_env_idx), a
    ld a, 6
    ld (chc_env_idx), a

    ; Load initial pattern pointer from SONG_ORDER[0]
    ld a, (SONG_ORDER)
    call MUS_SET_PATTERN_PTR
    jp AY_FLUSH_REGS

; ----------------------------------------------------------------------------
; MUS_SET_PATTERN_PTR: A = pattern index (0..3) -> updates (mus_pat_ptr)
; ----------------------------------------------------------------------------
MUS_SET_PATTERN_PTR:
    add a, a
    ld e, a
    ld d, 0
    ld hl, PAT_PTR_TAB
    add hl, de
    ld a, (hl)
    inc hl
    ld h, (hl)
    ld l, a
    ld (mus_pat_ptr), hl
    ret

; ----------------------------------------------------------------------------
; MUSIC_PLAYER: 50 Hz interrupt-driven AY sequencer & envelope updater
; ----------------------------------------------------------------------------
MUSIC_PLAYER:
    ld hl, mus_tick
    dec (hl)
    jp nz, mus_update_envelopes

    ; Reset tick counter for next step
    ld (hl), MUS_SPEED

    ; Pulse visual sync flag at the start of every 16-step bar
    ld a, (mus_step)
    and $0F
    jr nz, mus_no_bar_pulse
    ld a, 1
    ld (music_bar_pulse), a
mus_no_bar_pulse:

    ; Compute step offset = mus_step * 3 (max 63 * 3 = 189)
    ld a, (mus_step)
    ld e, a
    add a, a
    add a, e
    ld e, a
    ld d, 0
    ld hl, (mus_pat_ptr)
    add hl, de                      ; HL -> (noteA, noteB, noteC)

    ; --- Channel A (Arpeggio / Melody) ---
    ld a, (hl)
    inc hl
    cp N_HOLD
    jr z, mus_ch_b
    cp N_REST
    jr nz, mus_trig_a
    xor a
    ld (cha_active), a
    jr mus_ch_b
mus_trig_a:
    push hl
    call MUS_LOOKUP_PERIOD          ; DE = 12-bit period
    ld a, e
    ld (ay_regs + 0), a
    ld a, d
    ld (ay_regs + 1), a
    xor a
    ld (cha_env_idx), a
    inc a
    ld (cha_active), a
    pop hl

    ; --- Channel B (Hardware-Envelope Bass) ---
mus_ch_b:
    ld a, (hl)
    inc hl
    cp N_HOLD
    jr z, mus_ch_c
    cp N_REST
    jr nz, mus_trig_b
    xor a
    ld (chb_active), a
    ld (ay_regs + 9), a
    jr mus_ch_c
mus_trig_b:
    push hl
    call MUS_LOOKUP_PERIOD
    ld a, e
    ld (ay_regs + 2), a
    ld a, d
    ld (ay_regs + 3), a
    ld a, $10                       ; Bit 4 = hardware envelope enable
    ld (ay_regs + 9), a
    ld a, 1
    ld (chb_active), a
    ld (ay_env_trig), a             ; Retrigger R13 decay cleanly
    pop hl

    ; --- Channel C (Crystalline Ticks & Filtered Noise Texture) ---
mus_ch_c:
    ld a, (hl)
    cp N_HOLD
    jr z, mus_advance_step
    cp N_REST
    jr nz, mus_check_noise_c
    xor a
    ld (chc_active), a
    jr mus_advance_step
mus_check_noise_c:
    cp N_NOISE
    jr nz, mus_trig_c_tone
    ; Enable Noise on C (bit 5 = 0), disable Tone on C (bit 2 = 1)
    ld a, (ay_regs + 7)
    and %11011011
    or  %00000100                   ; Tone C off, Noise C on
    ld (ay_regs + 7), a
    ld a, 1
    ld (chc_env_idx), a             ; Snappy shorter noise tick
    ld (chc_active), a
    jr mus_advance_step
mus_trig_c_tone:
    call MUS_LOOKUP_PERIOD
    ld a, e
    ld (ay_regs + 4), a
    ld a, d
    ld (ay_regs + 5), a
    ; Enable Tone on C (bit 2 = 0), disable Noise on C (bit 5 = 1)
    ld a, (ay_regs + 7)
    and %11011011
    or  %00100000                   ; Tone C on, Noise C off
    ld (ay_regs + 7), a
    xor a
    ld (chc_env_idx), a
    inc a
    ld (chc_active), a

    ; --- Advance Pattern Step & Song Order ---
mus_advance_step:
    ld a, (mus_step)
    inc a
    cp 64
    jr c, mus_store_step
    xor a
    ld (mus_step), a
    ld a, (mus_order_idx)
    inc a
    cp SONG_LEN
    jr c, mus_store_order
    xor a
mus_store_order:
    ld (mus_order_idx), a
    ld e, a
    ld d, 0
    ld hl, SONG_ORDER
    add hl, de
    ld a, (hl)
    call MUS_SET_PATTERN_PTR
    jr mus_update_envelopes
mus_store_step:
    ld (mus_step), a

    ; --- Software Volume Envelopes (50 Hz) ---
mus_update_envelopes:
    ; Channel A envelope
    ld a, (cha_active)
    or a
    jr z, mus_mute_a
    ld a, (cha_env_idx)
    ld e, a
    ld d, 0
    ld hl, ENV_ARP_TAB
    add hl, de
    ld a, (hl)
    ld (ay_regs + 8), a
    ld a, e
    cp 12
    jr nc, mus_env_c
    inc a
    ld (cha_env_idx), a
    jr mus_env_c
mus_mute_a:
    xor a
    ld (ay_regs + 8), a

    ; Channel C envelope
mus_env_c:
    ld a, (chc_active)
    or a
    jr z, mus_mute_c
    ld a, (chc_env_idx)
    ld e, a
    ld d, 0
    ld hl, ENV_TICK_TAB
    add hl, de
    ld a, (hl)
    ld (ay_regs + 10), a
    ld a, e
    cp 6
    jr nc, AY_FLUSH_REGS
    inc a
    ld (chc_env_idx), a
    jr AY_FLUSH_REGS
mus_mute_c:
    xor a
    ld (ay_regs + 10), a

; ----------------------------------------------------------------------------
; AY_FLUSH_REGS: Write R0..R12 (and R13 only when triggered) to AY-3-8912
; ----------------------------------------------------------------------------
AY_FLUSH_REGS:
    ld hl, ay_regs
    ld bc, AY_REG_PORT
    xor a
ay_flush_loop:
    ld b, $FF
    out (c), a
    ld d, (hl)
    ld b, $BF
    out (c), d
    inc hl
    inc a
    cp 13
    jr c, ay_flush_loop

    ld a, (ay_env_trig)
    or a
    ret z
    xor a
    ld (ay_env_trig), a
    ld b, $FF
    ld a, 13
    out (c), a
    ld d, (hl)
    ld b, $BF
    out (c), d
    ret

; ----------------------------------------------------------------------------
; MUS_LOOKUP_PERIOD: Input A = note (0..59) -> Output DE = 12-bit AY period
; ----------------------------------------------------------------------------
MUS_LOOKUP_PERIOD:
    add a, a
    ld e, a
    ld d, 0
    ld hl, NOTE_TABLE
    add hl, de
    ld e, (hl)
    inc hl
    ld d, (hl)
    ret

; ----------------------------------------------------------------------------
; Software Envelope Curves & AY 12-TET Tone Period Table (1.7734 MHz clock)
; ----------------------------------------------------------------------------
ENV_ARP_TAB:
    DB 15, 14, 13, 11, 9, 7, 5, 4, 3, 2, 1, 1, 0

ENV_TICK_TAB:
    DB 11, 8, 5, 3, 2, 1, 0

NOTE_TABLE:
    ; Octave 1: C1 .. B1
    DW 3389, 3199, 3019, 2850, 2690, 2539, 2397, 2262, 2135, 2015, 1902, 1795
    ; Octave 2: C2 .. B2
    DW 1695, 1600, 1510, 1425, 1345, 1270, 1198, 1131, 1068, 1008,  951,  898
    ; Octave 3: C3 .. B3
    DW  847,  800,  755,  712,  673,  635,  599,  566,  534,  504,  476,  449
    ; Octave 4: C4 .. B4
    DW  424,  400,  377,  356,  336,  317,  300,  283,  267,  252,  238,  224
    ; Octave 5: C5 .. B5
    DW  212,  200,  189,  178,  168,  159,  150,  141,  133,  126,  119,  112

; ----------------------------------------------------------------------------
; Original Composition Data: "Event Horizon / Infinite Recursion"
; ----------------------------------------------------------------------------
SONG_ORDER:
    DB 0, 0, 1, 2, 1, 3, 2, 3

PAT_PTR_TAB:
    DW PAT_0, PAT_1, PAT_2, PAT_3

; --- Pattern 0: Event Horizon (Dm9 -> Bbmaj7 -> Gm7 -> Asus4/A) ---
PAT_0:
    ; Bar 1: Dm9
    DB N_D4,  N_D2,   N_A5
    DB N_F4,  N_HOLD, N_HOLD
    DB N_A4,  N_HOLD, N_REST
    DB N_E5,  N_HOLD, N_HOLD
    DB N_D5,  N_HOLD, N_NOISE
    DB N_A4,  N_HOLD, N_HOLD
    DB N_F4,  N_HOLD, N_E5
    DB N_E4,  N_HOLD, N_HOLD
    DB N_D4,  N_D2,   N_REST
    DB N_F4,  N_HOLD, N_HOLD
    DB N_A4,  N_HOLD, N_A5
    DB N_D5,  N_HOLD, N_HOLD
    DB N_E5,  N_HOLD, N_NOISE
    DB N_F5,  N_HOLD, N_HOLD
    DB N_E5,  N_HOLD, N_REST
    DB N_A4,  N_HOLD, N_E5
    ; Bar 2: Bbmaj7
    DB N_AS3, N_AS1,  N_F5
    DB N_D4,  N_HOLD, N_HOLD
    DB N_F4,  N_HOLD, N_REST
    DB N_A4,  N_HOLD, N_HOLD
    DB N_D5,  N_HOLD, N_NOISE
    DB N_A4,  N_HOLD, N_HOLD
    DB N_F4,  N_HOLD, N_D5
    DB N_D4,  N_HOLD, N_HOLD
    DB N_AS3, N_AS1,  N_REST
    DB N_D4,  N_HOLD, N_HOLD
    DB N_F4,  N_HOLD, N_A5
    DB N_C5,  N_HOLD, N_HOLD
    DB N_D5,  N_HOLD, N_NOISE
    DB N_F5,  N_HOLD, N_HOLD
    DB N_D5,  N_HOLD, N_REST
    DB N_A4,  N_HOLD, N_F5
    ; Bar 3: Gm7
    DB N_G3,  N_G1,   N_D5
    DB N_AS3, N_HOLD, N_HOLD
    DB N_D4,  N_HOLD, N_REST
    DB N_F4,  N_HOLD, N_HOLD
    DB N_A4,  N_HOLD, N_NOISE
    DB N_F4,  N_HOLD, N_HOLD
    DB N_D4,  N_HOLD, N_AS5
    DB N_AS3, N_HOLD, N_HOLD
    DB N_G3,  N_G1,   N_REST
    DB N_AS3, N_HOLD, N_HOLD
    DB N_D4,  N_HOLD, N_G5
    DB N_G4,  N_HOLD, N_HOLD
    DB N_A4,  N_HOLD, N_NOISE
    DB N_D5,  N_HOLD, N_HOLD
    DB N_A4,  N_HOLD, N_REST
    DB N_F4,  N_HOLD, N_D5
    ; Bar 4: Asus4 -> A7
    DB N_A3,  N_A1,   N_E5
    DB N_D4,  N_HOLD, N_HOLD
    DB N_E4,  N_HOLD, N_REST
    DB N_A4,  N_HOLD, N_HOLD
    DB N_CS5, N_HOLD, N_NOISE
    DB N_A4,  N_HOLD, N_HOLD
    DB N_E4,  N_HOLD, N_A5
    DB N_D4,  N_HOLD, N_HOLD
    DB N_A3,  N_A1,   N_REST
    DB N_CS4, N_HOLD, N_HOLD
    DB N_E4,  N_HOLD, N_E5
    DB N_A4,  N_HOLD, N_HOLD
    DB N_E5,  N_HOLD, N_NOISE
    DB N_CS5, N_HOLD, N_NOISE
    DB N_A4,  N_HOLD, N_A5
    DB N_E4,  N_HOLD, N_HOLD

; --- Pattern 1: Ascending & Descending (3-against-4 Perpetual Polyrhythm) ---
PAT_1:
    ; Bar 1: Dm
    DB N_D4,  N_D2,   N_A5
    DB N_A4,  N_HOLD, N_HOLD
    DB N_F4,  N_HOLD, N_E5
    DB N_E5,  N_HOLD, N_HOLD
    DB N_A4,  N_D3,   N_NOISE
    DB N_F4,  N_HOLD, N_HOLD
    DB N_D5,  N_HOLD, N_F5
    DB N_A4,  N_HOLD, N_HOLD
    DB N_F4,  N_D2,   N_REST
    DB N_E5,  N_HOLD, N_HOLD
    DB N_A4,  N_HOLD, N_D5
    DB N_F4,  N_HOLD, N_HOLD
    DB N_D5,  N_D3,   N_NOISE
    DB N_A4,  N_HOLD, N_HOLD
    DB N_F4,  N_HOLD, N_A5
    DB N_E4,  N_HOLD, N_HOLD
    ; Bar 2: C/E
    DB N_C4,  N_C2,   N_G5
    DB N_G4,  N_HOLD, N_HOLD
    DB N_E4,  N_HOLD, N_E5
    DB N_D5,  N_HOLD, N_HOLD
    DB N_G4,  N_C3,   N_NOISE
    DB N_E4,  N_HOLD, N_HOLD
    DB N_C5,  N_HOLD, N_G5
    DB N_G4,  N_HOLD, N_HOLD
    DB N_E4,  N_C2,   N_REST
    DB N_D5,  N_HOLD, N_HOLD
    DB N_G4,  N_HOLD, N_C5
    DB N_E4,  N_HOLD, N_HOLD
    DB N_C5,  N_C3,   N_NOISE
    DB N_G4,  N_HOLD, N_HOLD
    DB N_E4,  N_HOLD, N_E5
    DB N_D4,  N_HOLD, N_HOLD
    ; Bar 3: Bbmaj7
    DB N_AS3, N_AS1,  N_F5
    DB N_F4,  N_HOLD, N_HOLD
    DB N_D4,  N_HOLD, N_D5
    DB N_C5,  N_HOLD, N_HOLD
    DB N_F4,  N_AS2,  N_NOISE
    DB N_D4,  N_HOLD, N_HOLD
    DB N_AS4, N_HOLD, N_A5
    DB N_F4,  N_HOLD, N_HOLD
    DB N_D4,  N_AS1,  N_REST
    DB N_C5,  N_HOLD, N_HOLD
    DB N_F4,  N_HOLD, N_F5
    DB N_D4,  N_HOLD, N_HOLD
    DB N_AS4, N_AS2,  N_NOISE
    DB N_F4,  N_HOLD, N_HOLD
    DB N_D4,  N_HOLD, N_D5
    DB N_C4,  N_HOLD, N_HOLD
    ; Bar 4: C -> A7/C#
    DB N_C4,  N_C2,   N_G5
    DB N_E4,  N_HOLD, N_HOLD
    DB N_G4,  N_HOLD, N_E5
    DB N_C5,  N_HOLD, N_HOLD
    DB N_CS4, N_CS2,  N_NOISE
    DB N_E4,  N_HOLD, N_HOLD
    DB N_A4,  N_HOLD, N_A5
    DB N_CS5, N_HOLD, N_HOLD
    DB N_E5,  N_A1,   N_REST
    DB N_CS5, N_HOLD, N_HOLD
    DB N_A4,  N_HOLD, N_E5
    DB N_E4,  N_HOLD, N_HOLD
    DB N_G4,  N_A2,   N_NOISE
    DB N_E4,  N_HOLD, N_NOISE
    DB N_CS4, N_HOLD, N_A5
    DB N_A3,  N_HOLD, N_HOLD

; --- Pattern 2: Mobius Vault (Phrygian Symmetry & Melancholic Tension) ---
PAT_2:
    ; Bar 1: Dm
    DB N_D4,  N_D2,   N_A5
    DB N_F4,  N_HOLD, N_HOLD
    DB N_A4,  N_HOLD, N_REST
    DB N_D5,  N_HOLD, N_HOLD
    DB N_F5,  N_HOLD, N_NOISE
    DB N_D5,  N_HOLD, N_HOLD
    DB N_A4,  N_HOLD, N_E5
    DB N_F4,  N_HOLD, N_HOLD
    DB N_D4,  N_D2,   N_REST
    DB N_E4,  N_HOLD, N_HOLD
    DB N_A4,  N_HOLD, N_F5
    DB N_C5,  N_HOLD, N_HOLD
    DB N_E5,  N_HOLD, N_NOISE
    DB N_C5,  N_HOLD, N_HOLD
    DB N_A4,  N_HOLD, N_REST
    DB N_E4,  N_HOLD, N_D5
    ; Bar 2: Eb (Neapolitan Phrygian shift)
    DB N_DS4, N_DS2,  N_AS5
    DB N_G4,  N_HOLD, N_HOLD
    DB N_AS4, N_HOLD, N_REST
    DB N_D5,  N_HOLD, N_HOLD
    DB N_DS5, N_HOLD, N_NOISE
    DB N_D5,  N_HOLD, N_HOLD
    DB N_AS4, N_HOLD, N_G5
    DB N_G4,  N_HOLD, N_HOLD
    DB N_DS4, N_DS2,  N_REST
    DB N_G4,  N_HOLD, N_HOLD
    DB N_AS4, N_HOLD, N_DS5
    DB N_G5,  N_HOLD, N_HOLD
    DB N_DS5, N_HOLD, N_NOISE
    DB N_AS4, N_HOLD, N_HOLD
    DB N_G4,  N_HOLD, N_REST
    DB N_DS4, N_HOLD, N_G5
    ; Bar 3: C#dim7
    DB N_CS4, N_CS2,  N_G5
    DB N_E4,  N_HOLD, N_HOLD
    DB N_G4,  N_HOLD, N_REST
    DB N_AS4, N_HOLD, N_HOLD
    DB N_CS5, N_HOLD, N_NOISE
    DB N_AS4, N_HOLD, N_HOLD
    DB N_G4,  N_HOLD, N_E5
    DB N_E4,  N_HOLD, N_HOLD
    DB N_CS4, N_CS2,  N_REST
    DB N_E4,  N_HOLD, N_HOLD
    DB N_G4,  N_HOLD, N_CS5
    DB N_AS4, N_HOLD, N_HOLD
    DB N_E5,  N_HOLD, N_NOISE
    DB N_CS5, N_HOLD, N_HOLD
    DB N_AS4, N_HOLD, N_REST
    DB N_G4,  N_HOLD, N_E5
    ; Bar 4: Dm resolution
    DB N_D4,  N_D2,   N_A5
    DB N_F4,  N_HOLD, N_HOLD
    DB N_A4,  N_HOLD, N_REST
    DB N_C5,  N_HOLD, N_HOLD
    DB N_E5,  N_HOLD, N_NOISE
    DB N_F5,  N_HOLD, N_HOLD
    DB N_E5,  N_HOLD, N_D5
    DB N_A4,  N_HOLD, N_HOLD
    DB N_D4,  N_A1,   N_REST
    DB N_F4,  N_HOLD, N_HOLD
    DB N_A4,  N_HOLD, N_A5
    DB N_D5,  N_HOLD, N_HOLD
    DB N_E5,  N_HOLD, N_NOISE
    DB N_D5,  N_HOLD, N_NOISE
    DB N_A4,  N_HOLD, N_E5
    DB N_F4,  N_HOLD, N_HOLD

; --- Pattern 3: Infinite Recursion (Shimmering Octave Cascades) ---
PAT_3:
    ; Bar 1: Dm
    DB N_D5,  N_D2,   N_A5
    DB N_A4,  N_HOLD, N_HOLD
    DB N_F4,  N_D3,   N_E5
    DB N_D4,  N_HOLD, N_HOLD
    DB N_E5,  N_D2,   N_NOISE
    DB N_A4,  N_HOLD, N_HOLD
    DB N_F4,  N_D3,   N_F5
    DB N_E4,  N_HOLD, N_HOLD
    DB N_F5,  N_D2,   N_D5
    DB N_D5,  N_HOLD, N_HOLD
    DB N_A4,  N_D3,   N_A5
    DB N_F4,  N_HOLD, N_HOLD
    DB N_E5,  N_D2,   N_NOISE
    DB N_C5,  N_HOLD, N_HOLD
    DB N_A4,  N_D3,   N_E5
    DB N_F4,  N_HOLD, N_HOLD
    ; Bar 2: Bb
    DB N_D5,  N_AS1,  N_F5
    DB N_AS4, N_HOLD, N_HOLD
    DB N_F4,  N_AS2,  N_D5
    DB N_D4,  N_HOLD, N_HOLD
    DB N_C5,  N_AS1,  N_NOISE
    DB N_AS4, N_HOLD, N_HOLD
    DB N_F4,  N_AS2,  N_A5
    DB N_D4,  N_HOLD, N_HOLD
    DB N_F5,  N_AS1,  N_F5
    DB N_D5,  N_HOLD, N_HOLD
    DB N_AS4, N_AS2,  N_D5
    DB N_F4,  N_HOLD, N_HOLD
    DB N_D5,  N_AS1,  N_NOISE
    DB N_C5,  N_HOLD, N_HOLD
    DB N_A4,  N_AS2,  N_F5
    DB N_F4,  N_HOLD, N_HOLD
    ; Bar 3: Gm
    DB N_D5,  N_G1,   N_G5
    DB N_AS4, N_HOLD, N_HOLD
    DB N_G4,  N_G2,   N_D5
    DB N_D4,  N_HOLD, N_HOLD
    DB N_F5,  N_G1,   N_NOISE
    DB N_D5,  N_HOLD, N_HOLD
    DB N_AS4, N_G2,   N_AS5
    DB N_G4,  N_HOLD, N_HOLD
    DB N_G5,  N_G1,   N_G5
    DB N_D5,  N_HOLD, N_HOLD
    DB N_AS4, N_G2,   N_D5
    DB N_G4,  N_HOLD, N_HOLD
    DB N_D5,  N_G1,   N_NOISE
    DB N_AS4, N_HOLD, N_HOLD
    DB N_G4,  N_G2,   N_F5
    DB N_F4,  N_HOLD, N_HOLD
    ; Bar 4: A7sus4 -> A7
    DB N_E5,  N_A1,   N_A5
    DB N_A4,  N_HOLD, N_HOLD
    DB N_E4,  N_A2,   N_E5
    DB N_D4,  N_HOLD, N_HOLD
    DB N_CS5, N_A1,   N_NOISE
    DB N_A4,  N_HOLD, N_HOLD
    DB N_E4,  N_A2,   N_CS5
    DB N_CS4, N_HOLD, N_HOLD
    DB N_A5,  N_A1,   N_E5
    DB N_E5,  N_HOLD, N_HOLD
    DB N_CS5, N_A2,   N_A5
    DB N_A4,  N_HOLD, N_HOLD
    DB N_E5,  N_A1,   N_NOISE
    DB N_CS5, N_HOLD, N_NOISE
    DB N_A4,  N_A2,   N_E5
    DB N_E4,  N_HOLD, N_HOLD

; ----------------------------------------------------------------------------
; Music Player Runtime State
; ----------------------------------------------------------------------------
ay_regs:            DS 14, 0
ay_env_trig:        DB 0
mus_tick:           DB 0
mus_step:           DB 0
mus_order_idx:      DB 0
mus_pat_ptr:        DW PAT_0
cha_active:         DB 0
chb_active:         DB 0
chc_active:         DB 0
cha_env_idx:        DB 0
chc_env_idx:        DB 0
music_bar_pulse:    DB 0