; ============================================================================
; THE ESCHER WORMHOLE - ZX Spectrum 128K Generative Art Demo
; Target Hardware : ZX Spectrum 128K (Z80 @ 3.5469 MHz, 256x192 monochrome)
; Sound           : Internal AY-3-8912 (interrupt-driven 50 Hz playback)
; Assembler       : Pasmo (assemble with: pasmo --tapbas escher_wormhole.asm escher_wormhole.tap)
;
; Architecture Overview:
;   - True 128K hardware double-buffering via Bank 5 ($4000) and Bank 7 ($C000)
;     switched atomically at VBlank via port $7FFD bit 3 (zero copy, zero flicker)
;   - IM 2 interrupt vector table at $8000-$8100 -> ISR at $8181
;   - Quarter-square fast multiplication tables ($8400-$87FF)
;   - 16-bit Cohen-Sutherland line clipping + 4-octant Bresenham line drawer
;   - Deterministic 16-bit Galois LFSR + Markov architectural state machine
;     generating Gothic arches, Escher "Relativity" dual staircases, Penrose
;     interlocking frames, hypercube portals, and twisted star-vaults.
; ============================================================================

; ----------------------------------------------------------------------------
; Constants & Configuration
; ----------------------------------------------------------------------------
PORT_7FFD       EQU $7FFD
PORT_BORDER     EQU $FE
PORT_7FFD_BANK5 EQU $17             ; Bank 7 at $C000, Display Bank 5, ROM 1
PORT_7FFD_BANK7 EQU $1F             ; Bank 7 at $C000, Display Bank 7, ROM 1

ATTR_MONO       EQU $47             ; Bright White ink (7) on Black paper (0)
STACK_TOP       EQU $BFFE           ; Uncontended Bank 2 top stack

N_SLICES        EQU 8               ; Active tunnel depth slices
SLICE_SIZE      EQU 16              ; Bytes per slice descriptor
Z_NEAR          EQU 22              ; Nearest slice retirement depth
Z_SPACING       EQU 28              ; Depth spacing between consecutive slices
Z_WRAP_ADD      EQU N_SLICES * Z_SPACING ; 224: maintains exact spacing on wrap
Z_INNER_CUTOFF  EQU 180             ; Skip inner micro-details beyond Z=180

; Architectural archetypes
ARCH_GOTHIC     EQU 0               ; Pointed cathedral arch + inner pillars
ARCH_STAIRS     EQU 1               ; Escher Relativity dual wall staircases
ARCH_PENROSE    EQU 2               ; Interlocking rotated Penrose frames
ARCH_HYPERCUBE  EQU 3               ; Recursive tesseract portal + struts
ARCH_CROSS      EQU 4               ; Folding cross-vault + corner brackets

; ============================================================================
; MAIN MACHINE CODE BLOCK ($6000+)
; ============================================================================
    ORG $6000

    jp STARTUP

; Changeable PRNG seed (determines architectural sequence & variations)
PRNG_SEED:      DW $A73C

; ----------------------------------------------------------------------------
; STARTUP: Hardware initialisation, display init, title, then infinite demo
; ----------------------------------------------------------------------------
STARTUP:
    di
    ld sp, STACK_TOP

    ; Page RAM Bank 7 at $C000, display Bank 5, select 48K ROM (for $3C00 font)
    ld a, PORT_7FFD_BANK5
    ld (cur_port_7ffd), a
    ld bc, PORT_7FFD
    out (c), a

    ; Black border
    xor a
    out (PORT_BORDER), a

    call MEMORY_INIT
    call GENERATOR_INIT
    call MUSIC_INIT
    call INTERRUPT_INIT
    ei

    call TITLE_SCREEN
    call PRE_RENDER_FIRST_FRAME
    jp MAIN_LOOP

; ----------------------------------------------------------------------------
; MEMORY_INIT: Clear both 128K screen buffers and lock attributes monochrome
; ----------------------------------------------------------------------------
MEMORY_INIT:
    ; Clear Bank 5 pixels ($4000-$57FF) and set attributes ($5800-$5AFF)
    ld hl, $4000
    ld de, $4001
    ld bc, 6144 - 1
    ld (hl), 0
    ldir
    ld hl, $5800
    ld de, $5801
    ld bc, 768 - 1
    ld (hl), ATTR_MONO
    ldir

    ; Clear Bank 7 pixels ($C000-$D7FF) and set attributes ($D800-$DAFF)
    ld hl, $C000
    ld de, $C001
    ld bc, 6144 - 1
    ld (hl), 0
    ldir
    ld hl, $D800
    ld de, $D801
    ld bc, 768 - 1
    ld (hl), ATTR_MONO
    ldir

    ; Initialise state variables
    xor a
    ld (cur_screen), a
    ld (buf_hi_mask), a             ; Title draws directly to Bank 5 ($4000)
    ld (frame_ticks), a
    ld (slice_counter), a
    ld (cur_regime), a
    ld (z_sub_accum), a

    ld hl, 0
    ld (global_angle), hl
    ld hl, $2000
    ld (curve_phase_x), hl
    ld hl, $6000
    ld (curve_phase_y), hl
    ld hl, $1000
    ld (twist_phase), hl
    ret

; ----------------------------------------------------------------------------
; TITLE_SCREEN: Monochrome typographic intro + pixel dither dissolve
; ----------------------------------------------------------------------------
TITLE_SCREEN:
    xor a
    ld (buf_hi_mask), a             ; Draw onto visible Bank 5 ($4000)

    ; Crisp monochrome architectural framing border
    ld bc, 16
    ld de, 16
    call SET_CLIP_P0
    ld bc, 239
    ld de, 16
    call SET_CLIP_P1
    call DRAW_CLIPPED_LINE

    ld bc, 239
    ld de, 16
    call SET_CLIP_P0
    ld bc, 239
    ld de, 175
    call SET_CLIP_P1
    call DRAW_CLIPPED_LINE

    ld bc, 239
    ld de, 175
    call SET_CLIP_P0
    ld bc, 16
    ld de, 175
    call SET_CLIP_P1
    call DRAW_CLIPPED_LINE

    ld bc, 16
    ld de, 175
    call SET_CLIP_P0
    ld bc, 16
    ld de, 16
    call SET_CLIP_P1
    call DRAW_CLIPPED_LINE

    ; Inner corner Escher ticks
    ld bc, 22
    ld de, 22
    call SET_CLIP_P0
    ld bc, 56
    ld de, 22
    call SET_CLIP_P1
    call DRAW_CLIPPED_LINE

    ld bc, 22
    ld de, 22
    call SET_CLIP_P0
    ld bc, 22
    ld de, 46
    call SET_CLIP_P1
    call DRAW_CLIPPED_LINE

    ld bc, 233
    ld de, 22
    call SET_CLIP_P0
    ld bc, 199
    ld de, 22
    call SET_CLIP_P1
    call DRAW_CLIPPED_LINE

    ld bc, 233
    ld de, 22
    call SET_CLIP_P0
    ld bc, 233
    ld de, 46
    call SET_CLIP_P1
    call DRAW_CLIPPED_LINE

    ld bc, 22
    ld de, 169
    call SET_CLIP_P0
    ld bc, 56
    ld de, 169
    call SET_CLIP_P1
    call DRAW_CLIPPED_LINE

    ld bc, 22
    ld de, 169
    call SET_CLIP_P0
    ld bc, 22
    ld de, 145
    call SET_CLIP_P1
    call DRAW_CLIPPED_LINE

    ld bc, 233
    ld de, 169
    call SET_CLIP_P0
    ld bc, 199
    ld de, 169
    call SET_CLIP_P1
    call DRAW_CLIPPED_LINE

    ld bc, 233
    ld de, 169
    call SET_CLIP_P0
    ld bc, 233
    ld de, 145
    call SET_CLIP_P1
    call DRAW_CLIPPED_LINE

    ; Render "THE ESCHER WORMHOLE" double-height at col 6, pixel y = 72
    ld hl, str_title
    ld b, 72
    ld c, 6
    call DRAW_TEXT_2X

    ; Central architectural divider rule
    ld bc, 48
    ld de, 96
    call SET_CLIP_P0
    ld bc, 207
    ld de, 96
    call SET_CLIP_P1
    call DRAW_CLIPPED_LINE

    ld bc, 44
    ld de, 96
    call SET_CLIP_P0
    ld bc, 48
    ld de, 93
    call SET_CLIP_P1
    call DRAW_CLIPPED_LINE

    ld bc, 44
    ld de, 96
    call SET_CLIP_P0
    ld bc, 48
    ld de, 99
    call SET_CLIP_P1
    call DRAW_CLIPPED_LINE

    ld bc, 211
    ld de, 96
    call SET_CLIP_P0
    ld bc, 207
    ld de, 93
    call SET_CLIP_P1
    call DRAW_CLIPPED_LINE

    ld bc, 211
    ld de, 96
    call SET_CLIP_P0
    ld bc, 207
    ld de, 99
    call SET_CLIP_P1
    call DRAW_CLIPPED_LINE

    ; Render "ZX SPECTRUM 128K" at col 8, pixel y = 112
    ld hl, str_subtitle
    ld b, 112
    ld c, 8
    call DRAW_TEXT_1X

    ; Hold title for 150 frames (3.0 seconds) while AY music starts
    ld b, 150
title_hold_loop:
    halt
    djnz title_hold_loop

    ; 4-stage monochrome dither-dissolve into blackness
    ld d, $AA
    ld e, $55
    call DISSOLVE_PASS
    ld d, $88
    ld e, $22
    call DISSOLVE_PASS
    ld d, $80
    ld e, $02
    call DISSOLVE_PASS
    ld d, $00
    ld e, $00
    call DISSOLVE_PASS
    ret

; Helpers to load clip endpoints cleanly from BC=x, DE=y
SET_CLIP_P0:
    ld (clip_x0), bc
    ld (clip_y0), de
    ret

SET_CLIP_P1:
    ld (clip_x1), bc
    ld (clip_y1), de
    ret

; Apply alternating even/odd scanline AND mask (D/E) across Bank 5 ($4000-$57FF)
DISSOLVE_PASS:
    halt
    ld hl, $4000
    ld bc, 6144
dissolve_mask_loop:
    bit 0, h                        ; Bit 0 of H == (y & 1) in Spectrum VRAM!
    jr nz, dissolve_odd_row
    ld a, (hl)
    and d
    jr dissolve_store
dissolve_odd_row:
    ld a, (hl)
    and e
dissolve_store:
    ld (hl), a
    inc hl
    dec bc
    ld a, b
    or c
    jr nz, dissolve_mask_loop

    ld b, 7
dissolve_wait_stage:
    halt
    djnz dissolve_wait_stage
    ret

; DRAW_TEXT_2X: HL = null-terminated string, B = y, C = column (0..31)
DRAW_TEXT_2X:
    ld a, (hl)
    or a
    ret z
    push hl
    push bc
    call DRAW_CHAR_2X
    pop bc
    pop hl
    inc hl
    inc c
    jr DRAW_TEXT_2X

; DRAW_TEXT_1X: HL = null-terminated string, B = y, C = column (0..31)
DRAW_TEXT_1X:
    ld a, (hl)
    or a
    ret z
    push hl
    push bc
    call DRAW_CHAR_1X
    pop bc
    pop hl
    inc hl
    inc c
    jr DRAW_TEXT_1X

; DRAW_CHAR_2X: A = ASCII char, B = pixel y, C = column (0..31)
DRAW_CHAR_2X:
    call GET_FONT_ADDR              ; DE = $3C00 + A*8
    ld a, 8
char2x_row_loop:
    push af
    ld a, (de)
    push af
    call WRITE_VRAM_BYTE            ; write at y
    inc b
    pop af
    call WRITE_VRAM_BYTE            ; write at y+1
    inc b
    inc de
    pop af
    dec a
    jr nz, char2x_row_loop
    ret

; DRAW_CHAR_1X: A = ASCII char, B = pixel y, C = column (0..31)
DRAW_CHAR_1X:
    call GET_FONT_ADDR
    ld a, 8
char1x_row_loop:
    push af
    ld a, (de)
    call WRITE_VRAM_BYTE
    inc b
    inc de
    pop af
    dec a
    jr nz, char1x_row_loop
    ret

; GET_FONT_ADDR: A = ASCII -> DE = 48K ROM charset address ($3C00 + A*8)
GET_FONT_ADDR:
    ld l, a
    ld h, 0
    add hl, hl
    add hl, hl
    add hl, hl
    ld de, $3C00
    add hl, de
    ex de, hl
    ret

; WRITE_VRAM_BYTE: A = byte, B = y (0..191), C = col (0..31)
WRITE_VRAM_BYTE:
    push af
    ld h, HIGH Y_ADDR_LO
    ld l, b
    ld a, (hl)
    or c
    ld e, a
    inc h
    ld d, (hl)                      ; Bank 5 ($4000-$57FF)
    pop af
    ld (de), a
    ret

str_title:
    DB "THE ESCHER WORMHOLE", 0
str_subtitle:
    DB "ZX SPECTRUM 128K", 0

; ----------------------------------------------------------------------------
; PRE_RENDER_FIRST_FRAME: Render initial distant tunnel into Screen 1 (Bank 7)
; before entering MAIN_LOOP so the very first VBlank flip reveals it cleanly
; ----------------------------------------------------------------------------
PRE_RENDER_FIRST_FRAME:
    ld a, $80
    ld (buf_hi_mask), a
    ld hl, $D800
    call CLEAR_BACK_BUFFER
    ld a, 1
    ld (frame_dt), a
    call ANIMATION_UPDATE
    call PROJECT_TUNNEL
    call RENDER_TUNNEL
    xor a
    ld (frame_ticks), a
    ret

; ============================================================================
; GENERATOR: Deterministic 16-bit PRNG & Procedural Architectural Engine
; ============================================================================
GENERATOR_INIT:
    ld hl, (PRNG_SEED)
    ld a, h
    or l
    jr nz, gen_seed_ok
    ld hl, $A73C
gen_seed_ok:
    ld (prng_state), hl
    xor a
    ld (cur_regime), a
    ld (slice_counter), a

    ; Populate all 8 slices from nearest (Z_NEAR) to farthest
    ld ix, SLICE_ARRAY
    ld b, N_SLICES
    ld c, Z_NEAR
gen_init_loop:
    push bc
    ld (ix + 0), c                  ; SL_Z
    call GEN_NEW_SLICE_ATTRS
    pop bc
    ld de, SLICE_SIZE
    add ix, de
    ld a, c
    add a, Z_SPACING
    ld c, a
    djnz gen_init_loop
    ret

; PRNG_NEXT: 16-bit Galois LFSR (x^16 + x^14 + x^13 + x^11 + 1, poly $B400)
; Output: A = mixed pseudo-random byte (0..255). Preserves BC, DE, IX, IY.
PRNG_NEXT:
    ld hl, (prng_state)
    ld a, h
    or l
    jr nz, prng_nz
    ld hl, $A73C
prng_nz:
    srl h
    rr l
    jr nc, prng_no_tap
    ld a, h
    xor $B4
    ld h, a
prng_no_tap:
    ld (prng_state), hl
    ld a, l
    xor h
    ret

; GEN_NEW_SLICE_ATTRS: Procedurally populate slice at IX (except SL_Z at IX+0)
; Uses cur_regime Markov transitions so geometry evolves coherently.
GEN_NEW_SLICE_ATTRS:
    ld a, (slice_counter)
    inc a
    ld (slice_counter), a
    ld (ix + 7), a                  ; SL_ID

    ; Every 8 slices (or when musical bar pulse triggers after 4 slices),
    ; shift architectural regime coherently
    ld b, a
    and $07
    jr z, gen_change_regime
    ld a, (music_bar_pulse)
    or a
    jr z, gen_keep_regime
    ld a, b
    and $03
    jr nz, gen_keep_regime
gen_change_regime:
    xor a
    ld (music_bar_pulse), a
    call PRNG_NEXT
    and $07
    cp 5
    jr c, gen_reg_ok
    sub 5
gen_reg_ok:
    ld (cur_regime), a
gen_keep_regime:

    ; Select archetype SL_TYPE based on cur_regime + PRNG variation
    call PRNG_NEXT
    ld c, a
    ld a, (cur_regime)
    or a
    jr nz, gen_not_reg0
    ; Regime 0: Gothic Cathedral (75% Gothic, 25% Cross-Vault)
    ld a, c
    and $03
    jr nz, gen_type_gothic
    ld a, ARCH_CROSS
    jr gen_store_type
gen_type_gothic:
    ld a, ARCH_GOTHIC
    jr gen_store_type

gen_not_reg0:
    cp 1
    jr nz, gen_not_reg1
    ; Regime 1: Escher Relativity Staircase Shaft (75% Stairs, 25% Penrose)
    ld a, c
    and $03
    jr nz, gen_type_stairs
    ld a, ARCH_PENROSE
    jr gen_store_type
gen_type_stairs:
    ld a, ARCH_STAIRS
    jr gen_store_type

gen_not_reg1:
    cp 2
    jr nz, gen_not_reg2
    ; Regime 2: Penrose Folded Corridor (alternating Penrose & Hypercube)
    ld a, (ix + 7)
    and 1
    jr z, gen_type_pen
    ld a, ARCH_HYPERCUBE
    jr gen_store_type
gen_type_pen:
    ld a, ARCH_PENROSE
    jr gen_store_type

gen_not_reg2:
    cp 3
    jr nz, gen_reg4_chaos
    ; Regime 3: Hyperbolic Recursive Nexus (Hypercube + Cross + Gothic)
    ld a, c
    and $03
    cp 3
    jr nz, gen_store_type
    ld a, ARCH_CROSS
    jr gen_store_type

gen_reg4_chaos:
    ; Regime 4: Smooth architectural metamorphosis across all 5 types
    ld a, c
    and $07
    cp 5
    jr c, gen_store_type
    sub 5

gen_store_type:
    ld (ix + 1), a                  ; SL_TYPE

    ; Procedural local rotational offset (SL_ROT, signed -16..+16)
    call PRNG_NEXT
    and $1F
    sub 16
    ; Add alternating +/-12 step in Penrose/Hypercube regimes for interlocking twist
    ld b, a
    ld a, (cur_regime)
    cp 2
    jr c, gen_rot_done
    ld a, (ix + 7)
    and 1
    ld a, b
    jr z, gen_rot_plus
    sub 12
    jr gen_rot_done
gen_rot_plus:
    add a, 12
gen_rot_done:
    ld (ix + 2), a                  ; SL_ROT

    ; Procedural arch radius modulation (SL_RAD: 56..71, nominal 64)
    call PRNG_NEXT
    and $0F
    add a, 56
    ld (ix + 3), a                  ; SL_RAD

    ; Aspect ratio modifiers (SL_AX, SL_AY: 56..71)
    call PRNG_NEXT
    and $0F
    add a, 56
    ld (ix + 4), a                  ; SL_AX
    call PRNG_NEXT
    and $0F
    add a, 56
    ld (ix + 5), a                  ; SL_AY

    ; Structural flags:
    ; bits 0-1: staircase/bracket quadrant orientation (rotates per slice!)
    ; bit 2   : helical diagonal connecting ribs
    ; bit 3   : extra recursive portal struts
    call PRNG_NEXT
    and $0C
    ld b, a
    ld a, (cur_regime)
    cp 2
    jr c, gen_flags_orient
    set 2, b
gen_flags_orient:
    ld a, (ix + 7)
    and $03
    or b
    ld (ix + 6), a                  ; SL_FLAGS
    ret

; ============================================================================
; ANIMATION: Forward travel, slice recycling, swirling rotation & curve
; ============================================================================
ANIMATION_UPDATE:
    ld a, (frame_dt)
    ld b, a

    ; Advance global_angle (slow swirling vortex modulated by SIN_TAB)
    ld a, (curve_phase_x + 1)
    ld l, a
    ld h, HIGH SIN_TAB
    ld a, (hl)                      ; -127..+127
    sra a
    sra a
    sra a                           ; -16..+15
    ld e, b                         ; E = dt
    call MUL_S8_U8                  ; HL = signed (vel * dt)
    add hl, hl
    add hl, hl
    add hl, hl
    ex de, hl
    ld hl, (global_angle)
    add hl, de
    ld (global_angle), hl

    ; Advance Lissajous wormhole curve & helical twist phases
    ld a, (frame_dt)
    ld hl, 140
    call MUL_U16_SINGLE_DT
    ld hl, (curve_phase_x)
    add hl, de
    ld (curve_phase_x), hl

    ld a, (frame_dt)
    ld hl, 98
    call MUL_U16_SINGLE_DT
    ld hl, (curve_phase_y)
    add hl, de
    ld (curve_phase_y), hl

    ld a, (frame_dt)
    ld hl, 180
    call MUL_U16_SINGLE_DT
    ld hl, (twist_phase)
    add hl, de
    ld (twist_phase), hl

    ; Compute integer Z advance: ~1.25 Z-units per 50Hz tick ($0140 in 8.8)
    ld a, (frame_dt)
    ld b, a
    ld hl, 0
    ld de, $0140
anim_z_acc_loop:
    add hl, de
    djnz anim_z_acc_loop
    ld a, (z_sub_accum)
    add a, l
    ld (z_sub_accum), a
    ld a, h
    adc a, 0
    ld c, a                         ; C = integer Z step this frame

    ; Move all 8 slices closer by C
    ld ix, SLICE_ARRAY
    ld b, N_SLICES
    ld de, SLICE_SIZE
anim_move_z_loop:
    ld a, (ix + 0)
    sub c
    jr nc, anim_z_nonneg
    xor a
anim_z_nonneg:
    ld (ix + 0), a
    add ix, de
    djnz anim_move_z_loop

    ; Retire nearest slice(s) if SLICE_ARRAY[0].Z < Z_NEAR
anim_check_retire:
    ld a, (SLICE_ARRAY + 0)
    cp Z_NEAR
    ret nc

    add a, Z_WRAP_ADD
    ld (retired_new_z), a

    ; Shift slices 1..7 down to 0..6 (7 * 16 = 112 bytes)
    ld hl, SLICE_ARRAY + SLICE_SIZE
    ld de, SLICE_ARRAY
    ld bc, SLICE_SIZE * (N_SLICES - 1)
    ldir

    ; Place recycled slice at index 7 and procedurally regenerate its architecture
    ld ix, SLICE_ARRAY + SLICE_SIZE * (N_SLICES - 1)
    ld a, (retired_new_z)
    ld (ix + 0), a
    call GEN_NEW_SLICE_ATTRS
    jr anim_check_retire

; Helper: HL = base_16, A = dt (1..5) -> DE = HL * A
MUL_U16_SINGLE_DT:
    ld de, 0
    ld b, a
mul_u16_dt_loop:
    ex de, hl
    add hl, de
    ex de, hl
    djnz mul_u16_dt_loop
    ret

; ============================================================================
; GEOMETRY PROFILES: Outer & Inner Architectural Cross-Sections
; Each profile has 8 vertices * 2 bytes: (angle_offset_0_255, radius_64_norm)
; Angles: 0=Right, 64=Down, 128=Left, 192=Up. Radius 64 = 1.0x nominal.
; ============================================================================
OUTER_PROF_TAB:
    ; Type 0: ARCH_GOTHIC (flat floor, straight walls, tall pointed spire apex)
    DB  36,72,  64,64,  92,72, 136,60, 164,68, 192,88, 220,68, 248,60
    ; Type 1: ARCH_STAIRS (crisp square Relativity chamber)
    DB   0,54,  32,76,  64,54,  96,76, 128,54, 160,76, 192,54, 224,76
    ; Type 2: ARCH_PENROSE (skewed folded parallelogram corridor)
    DB   0,58,  32,80,  64,52,  96,64, 128,58, 160,80, 192,52, 224,64
    ; Type 3: ARCH_HYPERCUBE (regular octagonal tesseract portal)
    DB  16,66,  48,66,  80,66, 112,66, 144,66, 176,66, 208,66, 240,66
    ; Type 4: ARCH_CROSS (ribbed star-vault with deep corner alcoves)
    DB   0,46,  32,78,  64,46,  96,78, 128,46, 160,78, 192,46, 224,78

INNER_PROF_TAB:
    ; Type 0: Recessed inner pointed arch + vertical pillar bases (F0..F7)
    DB  42,40,  86,40, 138,34, 166,38, 192,50, 218,38, 246,34,  64,36
    ; Type 1: Dual perpendicular Escher staircases (F0..F3 & F4..F7)
    DB  60,54,  48,40,  36,48,  20,34, 188,54, 176,40, 164,48, 148,34
    ; Type 2: Twin counter-rotated interlocking Penrose squares (F0..F3 & F4..F7)
    DB  16,44,  80,44, 144,44, 208,44,  48,34, 112,34, 176,34, 240,34
    ; Type 3: Nested rotated tesseract squares (F0..F3 mid, F4..F7 core)
    DB  32,40,  96,40, 160,40, 224,40,   0,20,  64,20, 128,20, 192,20
    ; Type 4: Inner folding corner brackets & keystone diamond
    DB  16,38,  48,54, 144,38, 176,54,  80,26, 112,38, 208,26, 240,38

; ============================================================================
; ALIGNED BANK 2 SECTION ($8000+): IM2 Vector, Lookup Tables & Hot Engine
; ============================================================================
    IF $ > $8000
        .ERROR "Code before IM2_TABLE exceeded $8000!"
    ENDIF
    DS $8000 - $, 0

; --- $8000-$8100: IM 2 Interrupt Vector Table (257 bytes of $81 -> $8181) ---
IM2_TABLE:
    DS 257, $81

    DS $8181 - $, 0
IM2_ENTRY:
    jp INTERRUPT_HANDLER

    DS $8200 - $, 0
; --- $8200-$82FF: 256-entry Signed Sine Table (-127..+127) ---
SIN_TAB:
    ; Quadrant 0 (0..63)
    DB   0,   3,   6,   9,  12,  16,  19,  22,  25,  28,  31,  34,  37,  40,  43,  46
    DB  49,  51,  54,  57,  60,  63,  65,  68,  71,  73,  76,  78,  81,  83,  85,  88
    DB  90,  92,  94,  96,  98, 100, 102, 104, 106, 107, 109, 111, 112, 113, 115, 116
    DB 117, 118, 120, 121, 122, 122, 123, 124, 125, 125, 126, 126, 126, 127, 127, 127
    ; Quadrant 1 (64..127)
    DB 127, 127, 127, 127, 126, 126, 126, 125, 125, 124, 123, 122, 122, 121, 120, 118
    DB 117, 116, 115, 113, 112, 111, 109, 107, 106, 104, 102, 100,  98,  96,  94,  92
    DB  90,  88,  85,  83,  81,  78,  76,  73,  71,  68,  65,  63,  60,  57,  54,  51
    DB  49,  46,  43,  40,  37,  34,  31,  28,  25,  22,  19,  16,  12,   9,   6,   3
    ; Quadrant 2 (128..191)
    DB   0,  -3,  -6,  -9, -12, -16, -19, -22, -25, -28, -31, -34, -37, -40, -43, -46
    DB -49, -51, -54, -57, -60, -63, -65, -68, -71, -73, -76, -78, -81, -83, -85, -88
    DB -90, -92, -94, -96, -98,-100,-102,-104,-106,-107,-109,-111,-112,-113,-115,-116
    DB -117,-118,-120,-121,-122,-122,-123,-124,-125,-125,-126,-126,-126,-127,-127,-127
    ; Quadrant 3 (192..255)
    DB -127,-127,-127,-127,-126,-126,-126,-125,-125,-124,-123,-122,-122,-121,-120,-118
    DB -117,-116,-115,-113,-112,-111,-109,-107,-106,-104,-102,-100, -98, -96, -94, -92
    DB -90, -88, -85, -83, -81, -78, -76, -73, -71, -68, -65, -63, -60, -57, -54, -51
    DB -49, -46, -43, -40, -37, -34, -31, -28, -25, -22, -19, -16, -12,  -9,  -6,  -3

; --- $8300-$83FF: Perspective Scale Table SCALE_TAB[z] = min(255, 5632 / z) ---
SCALE_TAB:
z_idx DEFL 0
    REPT 256
        IF z_idx < 23
            DB 255
        ELSE
            DB 5632 / z_idx
        ENDIF
        z_idx DEFL z_idx + 1
    ENDM

; --- $8400-$87FF: Quarter-Square Multiplication Tables (i*i / 4, i=0..511) ---
SQR_LO:
sq_i DEFL 0
    REPT 512
        DB ((sq_i * sq_i) SHR 2) AND $FF
        sq_i DEFL sq_i + 1
    ENDM

SQR_HI:
sq_i DEFL 0
    REPT 512
        DB (((sq_i * sq_i) SHR 2) SHR 8) AND $FF
        sq_i DEFL sq_i + 1
    ENDM

; --- $8800-$89FF: ZX Spectrum Scanline Base Address Tables (y = 0..191) ---
Y_ADDR_LO:
y_i DEFL 0
    REPT 256
        IF y_i < 192
            DB (y_i AND $38) SHL 2
        ELSE
            DB 0
        ENDIF
        y_i DEFL y_i + 1
    ENDM

Y_ADDR_HI:
y_i DEFL 0
    REPT 256
        IF y_i < 192
            DB $40 OR ((y_i AND $C0) SHR 3) OR (y_i AND $07)
        ELSE
            DB $40
        ENDIF
        y_i DEFL y_i + 1
    ENDM

; --- $8A00-$8BFF: Horizontal Byte Offset & Pixel Bitmask Tables (x = 0..255) ---
X_OFF_TAB:
x_i DEFL 0
    REPT 256
        DB x_i SHR 3
        x_i DEFL x_i + 1
    ENDM

X_MASK_TAB:
x_i DEFL 0
    REPT 256
        DB $80 SHR (x_i AND 7)
        x_i DEFL x_i + 1
    ENDM

; ============================================================================
; INTERRUPT MANAGEMENT (IM 2 @ 50 Hz)
; ============================================================================
INTERRUPT_INIT:
    di
    ld a, HIGH IM2_TABLE
    ld i, a
    im 2
    ei
    ret

INTERRUPT_HANDLER:
    push af
    push bc
    push de
    push hl
    push ix

    ld hl, frame_ticks
    inc (hl)

    call MUSIC_PLAYER

    pop ix
    pop hl
    pop de
    pop bc
    pop af
    ei
    reti

; ============================================================================
; MAIN_LOOP: Atomic VBlank Double-Buffering & Frame Pipeline
; ============================================================================
MAIN_LOOP:
    halt                            ; Synchronise buffer flip to VBlank

    ld a, (cur_screen)
    xor 1
    ld (cur_screen), a
    or a
    jr nz, main_display_bank7

    ; Display Bank 5 ($17), draw into Bank 7 ($C000, mask $80, top $D800)
    ld a, PORT_7FFD_BANK5
    ld (cur_port_7ffd), a
    ld bc, PORT_7FFD
    out (c), a
    ld a, $80
    ld (buf_hi_mask), a
    ld hl, $D800
    jr main_buffer_flipped

main_display_bank7:
    ; Display Bank 7 ($1F), draw into Bank 5 ($4000, mask $00, top $5800)
    ld a, PORT_7FFD_BANK7
    ld (cur_port_7ffd), a
    ld bc, PORT_7FFD
    out (c), a
    xor a
    ld (buf_hi_mask), a
    ld hl, $5800

main_buffer_flipped:
    ; Latch & clamp elapsed 50 Hz ticks (1..5) for consistent motion
    ld a, (frame_ticks)
    or a
    jr nz, main_dt_nz
    inc a
main_dt_nz:
    cp 6
    jr c, main_dt_ok
    ld a, 5
main_dt_ok:
    ld (frame_dt), a
    xor a
    ld (frame_ticks), a

    call CLEAR_BACK_BUFFER          ; HL = $5800 or $D800
    call ANIMATION_UPDATE
    call PROJECT_TUNNEL
    call RENDER_TUNNEL

    jp MAIN_LOOP

; ============================================================================
; PROJECTION: Perspective Projection & Fixed-Point Math Library
; ============================================================================
; PROJECT_TUNNEL: Projects all 8 slices (outer V0..V7 and inner F0..F7) into
; PROJ_BUF (64 bytes per slice: 16 vertices * 4 bytes (x_s16, y_s16)).
; ============================================================================
PROJECT_TUNNEL:
    ld ix, SLICE_ARRAY
    ld iy, PROJ_BUF
    ld b, N_SLICES

proj_slice_loop:
    push bc

    ; Load slice Z -> scale_base = SCALE_TAB[z]
    ld c, (ix + 0)                  ; C = Z (22..255)
    ld h, HIGH SCALE_TAB
    ld l, c
    ld d, (hl)                      ; D = scale_base (22..255)

    ; S_slice = min(255, (scale_base * SL_RAD) >> 6)
    ld e, (ix + 3)                  ; SL_RAD (56..71)
    call MUL_U8_U8                  ; HL = scale_base * SL_RAD
    ld a, h
    cp $40
    jr c, proj_s_no_clamp
    ld a, 255
    jr proj_s_ready
proj_s_no_clamp:
    add hl, hl
    add hl, hl
    ld a, h
proj_s_ready:
    ld (proj_scale), a

    ; Compute slice center X: cx = 128 + ((z >> 2) * sin(curve_x + z/2)) >> 7
    ld a, c
    srl a                           ; z / 2
    ld hl, (curve_phase_x)
    add a, h
    ld l, a
    ld h, HIGH SIN_TAB
    ld a, (hl)                      ; signed sin_x
    ld e, c
    srl e
    srl e                           ; z / 4 (5..63)
    call MUL_S8_U8_DIV128           ; HL = dx_c (-62..+62)
    ld de, 128
    add hl, de
    ld (proj_cx), hl

    ; Compute slice center Y: cy = 96 + ((z >> 3) * sin(curve_y + z/2 + 64)) >> 7
    ld a, c
    srl a
    add a, 64
    ld hl, (curve_phase_y)
    add a, h
    ld l, a
    ld h, HIGH SIN_TAB
    ld a, (hl)                      ; signed sin_y
    ld e, c
    srl e
    srl e
    srl e                           ; z / 8 (2..31)
    call MUL_S8_U8_DIV128           ; HL = dy_c (-30..+30)
    ld de, 96
    add hl, de
    ld (proj_cy), hl

    ; Compute slice rotation theta = global_angle + SL_ROT + helical_twist
    ld a, (twist_phase + 1)
    add a, c                        ; phase + z
    ld l, a
    ld h, HIGH SIN_TAB
    ld a, (hl)
    sra a
    sra a
    sra a                           ; twist in -16..+15
    ld hl, (global_angle)
    add a, h
    add a, (ix + 2)                 ; + SL_ROT
    ld (proj_theta), a

    ; --- Project 8 Outer Vertices ---
    ld a, (ix + 1)                  ; SL_TYPE (0..4)
    add a, a
    add a, a
    add a, a
    add a, a                        ; * 16 bytes
    ld e, a
    ld d, 0
    ld hl, OUTER_PROF_TAB
    add hl, de                      ; HL -> outer profile (8 pairs)
    push hl

    push iy
    pop de                          ; DE -> PROJ_BUF[slice].V0
    ld b, 8
    call PROJECT_8_VERTS

    ; --- Project 8 Inner Feature Vertices (skip if distant Z > cutoff) ---
    pop hl                          ; HL = OUTER_PROF_TAB + type*16
    ld a, (ix + 0)
    cp Z_INNER_CUTOFF + 1
    jr nc, proj_skip_inner

    ld bc, INNER_PROF_TAB - OUTER_PROF_TAB
    add hl, bc

    ; Rotate inner details by quadrant flag (SL_FLAGS & 3) * 64 for Stairs/Cross
    ld a, (proj_theta)
    ld c, a
    ld a, (ix + 1)
    cp ARCH_STAIRS
    jr z, proj_add_quad
    cp ARCH_CROSS
    jr nz, proj_inner_theta_ok
proj_add_quad:
    ld a, (ix + 6)
    and $03
    rrca
    rrca                            ; (0..3) * 64
    add a, c
    ld (proj_theta), a
proj_inner_theta_ok:
    ld b, 8
    call PROJECT_8_VERTS

proj_skip_inner:
    ; Advance IX to next slice, IY by 64 bytes to next PROJ_BUF slot
    ld de, SLICE_SIZE
    add ix, de
    ld de, 64
    add iy, de
    pop bc
    dec b
    jp nz, proj_slice_loop
    ret

; ----------------------------------------------------------------------------
; PROJECT_8_VERTS:
;   Input : HL = profile table ptr (8 * (angle_u8, rad_u8))
;           DE = destination in PROJ_BUF (writes 8 * 4 bytes: x_s16, y_s16)
;           B  = 8
;   Uses  : proj_scale, proj_theta, proj_cx, proj_cy
; ----------------------------------------------------------------------------
PROJECT_8_VERTS:
p8v_loop:
    push bc
    ld a, (proj_theta)
    add a, (hl)                     ; angle = theta + prof_ang
    ld (proj_ang), a
    inc hl
    ld c, (hl)                      ; C = prof_rad (20..88)
    inc hl
    push hl
    push de

    ; r = min(255, (proj_scale * prof_rad) >> 6)
    ld a, (proj_scale)
    ld d, a
    ld e, c
    call MUL_U8_U8                  ; HL = proj_scale * prof_rad
    ld a, h
    cp $40
    jr c, p8v_r_noclamp
    ld e, 255
    jr p8v_r_ok
p8v_r_noclamp:
    add hl, hl
    add hl, hl
    ld e, h                         ; E = r (0..255)
p8v_r_ok:
    ; X = proj_cx + (r * cos(ang)) >> 7, where cos(ang) = SIN_TAB[(ang+64)&$FF]
    ld a, (proj_ang)
    add a, 64
    ld l, a
    ld h, HIGH SIN_TAB
    ld a, (hl)
    push de                         ; preserve E = r
    call MUL_S8_U8_DIV128           ; HL = signed dx
    ld de, (proj_cx)
    add hl, de
    pop de                          ; E = r
    pop bc                          ; BC = dest pointer in PROJ_BUF
    ld a, l
    ld (bc), a
    inc bc
    ld a, h
    ld (bc), a
    inc bc
    push bc

    ; Y = proj_cy + (r * sin(ang)) >> 7
    ld a, (proj_ang)
    ld l, a
    ld h, HIGH SIN_TAB
    ld a, (hl)
    call MUL_S8_U8_DIV128           ; HL = signed dy
    ld de, (proj_cy)
    add hl, de
    pop bc                          ; BC = dest + 2
    ld a, l
    ld (bc), a
    inc bc
    ld a, h
    ld (bc), a
    inc bc
    ld d, b
    ld e, c                         ; DE = next vertex dest

    pop hl                          ; HL = next profile entry
    pop bc
    djnz p8v_loop
    ret

; ============================================================================
; Fast Multiplication & Division Routines
; ============================================================================

; MUL_U8_U8: D * E -> HL (unsigned 16-bit) using quarter-square tables
MUL_U8_U8:
    ld a, d
    add a, e                        ; sum low 8 bits
    ld l, a
    ld h, HIGH SQR_LO
    jr nc, mul_u8_sum_nc
    inc h                           ; +256 into second half of SQR_LO
mul_u8_sum_nc:
    ld c, (hl)
    inc h
    inc h                           ; SQR_HI is +512 bytes above SQR_LO
    ld b, (hl)                      ; BC = SQR[D + E]

    ld a, d
    sub e
    jr nc, mul_u8_diff_pos
    neg                             ; |D - E|
mul_u8_diff_pos:
    ld l, a
    ld h, HIGH SQR_LO
    ld a, (hl)
    inc h
    inc h
    ld h, (hl)
    ld l, a                         ; HL = SQR[|D - E|]

    ld a, c
    sub l
    ld l, a
    ld a, b
    sbc a, h
    ld h, a                         ; HL = BC - HL = D * E
    ret

; MUL_S8_U8: A (signed -128..127) * E (unsigned 0..255) -> HL (signed 16-bit)
MUL_S8_U8:
    bit 7, a
    jr z, mul_s8_pos
    neg
    ld d, a
    call MUL_U8_U8
    xor a
    sub l
    ld l, a
    sbc a, a
    sub h
    ld h, a
    ret
mul_s8_pos:
    ld d, a
    jp MUL_U8_U8

; MUL_S8_U8_DIV128: A (signed -128..127) * E (unsigned 0..255) / 128 -> HL
MUL_S8_U8_DIV128:
    bit 7, a
    jr nz, mul_s8d_neg
    ld d, a
    call MUL_U8_U8                  ; HL = prod >= 0 (< 32768)
    add hl, hl                      ; HL << 1 => H = HL >> 7
    ld l, h
    ld h, 0
    ret
mul_s8d_neg:
    neg
    ld d, a
    call MUL_U8_U8
    add hl, hl
    ld a, h
    or a
    jr nz, mul_s8d_neg_nz
    ld hl, 0
    ret
mul_s8d_neg_nz:
    neg
    ld l, a
    ld h, $FF
    ret

; MUL_U16_U16: BC * DE -> HL:BC (unsigned 32-bit, HL = high 16, BC = low 16)
MUL_U16_U16:
    ld hl, 0
    ld a, 16
mul16_loop:
    add hl, hl
    rl c
    rl b
    jr nc, mul16_noadd
    add hl, de
    jr nc, mul16_noadd
    inc bc
mul16_noadd:
    dec a
    jr nz, mul16_loop
    push hl
    ld h, b
    ld l, c
    pop bc
    ret

; DIV_U32_U16: (HL:DE) / BC -> DE = quotient, HL = remainder (assumes HL < BC)
DIV_U32_U16:
    ld a, 16
div32_loop:
    sla e
    rl d
    adc hl, hl
    jr c, div32_force_sub
    or a
    sbc hl, bc
    jr nc, div32_set_bit
    add hl, bc
    jr div32_next
div32_force_sub:
    or a
    sbc hl, bc
div32_set_bit:
    inc de
div32_next:
    dec a
    jr nz, div32_loop
    ret

; SCALE_DIV_S16: Computes DE = (clip_a * clip_b) / clip_c (all signed 16-bit)
SCALE_DIV_S16:
    ld a, (clip_a + 1)
    ld hl, clip_b + 1
    xor (hl)
    ld hl, clip_c + 1
    xor (hl)
    and $80
    push af                         ; save sign flag

    ld hl, (clip_a)
    call ABS_HL
    ld b, h
    ld c, l

    ld hl, (clip_b)
    call ABS_HL
    ex de, hl

    call MUL_U16_U16
    ld d, b
    ld e, c                         ; HL:DE = 32-bit numerator

    push hl
    ld hl, (clip_c)
    call ABS_HL
    ld b, h
    ld c, l
    pop hl

    call DIV_U32_U16                ; DE = |quotient|

    pop af
    ret z
    xor a
    sub e
    ld e, a
    sbc a, a
    sub d
    ld d, a
    ret

ABS_HL:
    bit 7, h
    ret z
    xor a
    sub l
    ld l, a
    sbc a, a
    sub h
    ld h, a
    ret

; ============================================================================
; RENDERER: Clear Buffer, Architectural Edge Dispatch, Clip & Bresenham
; ============================================================================
; CLEAR_BACK_BUFFER: Fast 6144-byte stack-clear of inactive screen bitmap.
; Input: HL = $5800 (for Bank 5) or $D800 (for Bank 7) -> clears downward.
; ----------------------------------------------------------------------------
CLEAR_BACK_BUFFER:
    ld (clr_saved_sp), sp
    ld de, 0
    ld b, 24                        ; 24 * 256 bytes = 6144 bytes
clr_chunk_loop:
    di
    ld sp, hl
    REPT 128
        push de
    ENDM
    ld hl, 0
    add hl, sp
    ld sp, (clr_saved_sp)
    ei                              ; allow pending IM2 interrupt between chunks!
    dec b
    jp nz, clr_chunk_loop
    ret

; ----------------------------------------------------------------------------
; RENDER_TUNNEL: Draw slices from farthest (7) to nearest (0)
; ----------------------------------------------------------------------------
RENDER_TUNNEL:
    ld b, N_SLICES - 1              ; start at farthest slice index 7
rend_slice_loop:
    push bc

    ld a, b
    add a, a
    add a, a
    add a, a
    add a, a
    ld e, a
    ld d, 0
    ld ix, SLICE_ARRAY
    add ix, de

    ld a, b
    add a, a
    add a, a
    add a, a
    add a, a
    add a, a
    add a, a                        ; * 64
    ld e, a
    ld d, 0
    ld iy, PROJ_BUF
    add iy, de

    ; 1. Draw outer 8-gon ring: V0-V1-V2-V3-V4-V5-V6-V7-V0
    call DRAW_OUTER_RING

    ; 2. Draw longitudinal connecting ribs to slice (idx - 1)
    pop bc
    push bc
    ld a, b
    or a
    jr z, rend_skip_ribs
    call DRAW_LONGITUDINAL_RIBS
rend_skip_ribs:

    ; 3. Draw inner Escher architectural structures if Z <= Z_INNER_CUTOFF
    ld a, (ix + 0)
    cp Z_INNER_CUTOFF + 1
    jr nc, rend_next_slice
    call DRAW_INNER_ARCHITECTURE

rend_next_slice:
    pop bc
    dec b
    jp p, rend_slice_loop
    ret

; ----------------------------------------------------------------------------
; DRAW_OUTER_RING: Draws V0..V7 closed loop from IY
; ----------------------------------------------------------------------------
DRAW_OUTER_RING:
    ld b, 7
    push iy
    pop hl                          ; HL = V0
ring_loop:
    push bc
    ld d, h
    ld e, l
    inc de
    inc de
    inc de
    inc de                          ; DE = V[k+1]
    push de
    call DRAW_PROJ_EDGE
    pop hl
    pop bc
    djnz ring_loop

    ; Close V7 -> V0
    push iy
    pop de
    jp DRAW_PROJ_EDGE

; ----------------------------------------------------------------------------
; DRAW_LONGITUDINAL_RIBS: Connect outer vertices of slice IY to closer slice
; (IY - 64). Alternates straight perspective ribs and diagonal helical ribs!
; ----------------------------------------------------------------------------
DRAW_LONGITUDINAL_RIBS:
    push iy
    pop hl                          ; HL = cur slice V0
    ld de, -64
    add iy, de
    push iy
    pop de                          ; DE = closer slice V0

    bit 2, (ix + 6)
    jr nz, ribs_twisted

    ; Straight perspective ribs (V0, V2, V4, V6)
    push hl
    push de
    call DRAW_PROJ_EDGE
    pop de
    pop hl

    ld bc, 8
    add hl, bc
    ex de, hl
    add hl, bc
    ex de, hl
    push hl
    push de
    call DRAW_PROJ_EDGE
    pop de
    pop hl

    add hl, bc
    ex de, hl
    add hl, bc
    ex de, hl
    push hl
    push de
    call DRAW_PROJ_EDGE
    pop de
    pop hl

    add hl, bc
    ex de, hl
    add hl, bc
    ex de, hl
    push hl
    push de
    call DRAW_PROJ_EDGE
    pop de
    pop hl

    ld bc, 64
    add iy, bc
    ret

ribs_twisted:
    ; Escher helical ribs: connect V[2k] -> V_near[2k+1]
    push hl
    push de
    ld bc, 4
    ex de, hl
    add hl, bc
    ex de, hl
    call DRAW_PROJ_EDGE
    pop de
    pop hl

    ld bc, 8
    add hl, bc
    ex de, hl
    add hl, bc
    ex de, hl
    push hl
    push de
    ld bc, 4
    ex de, hl
    add hl, bc
    ex de, hl
    call DRAW_PROJ_EDGE
    pop de
    pop hl

    ld bc, 8
    add hl, bc
    ex de, hl
    add hl, bc
    ex de, hl
    push hl
    push de
    ld bc, 4
    ex de, hl
    add hl, bc
    ex de, hl
    call DRAW_PROJ_EDGE
    pop de
    pop hl

    ld bc, 8
    add hl, bc
    ex de, hl
    add hl, bc
    ex de, hl
    push hl
    push de
    ld bc, 4
    ex de, hl
    add hl, bc
    ex de, hl
    call DRAW_PROJ_EDGE
    pop de
    pop hl

    ld bc, 64
    add iy, bc
    ret

; ----------------------------------------------------------------------------
; DRAW_INNER_ARCHITECTURE: Dispatch on SL_TYPE (IX+1) using inner F0..F7 (IY+32)
; ----------------------------------------------------------------------------
DRAW_INNER_ARCHITECTURE:
    ld a, (ix + 1)
    or a
    jr z, arch_draw_gothic
    cp ARCH_STAIRS
    jr z, arch_draw_stairs
    cp ARCH_PENROSE
    jp z, arch_draw_penrose
    cp ARCH_HYPERCUBE
    jp z, arch_draw_hypercube
    jp arch_draw_cross

; --- Type 0: Gothic Pointed Arch + Buttress Pillars ---
arch_draw_gothic:
    ld hl, 32+0
    ld de, 32+8
    call EDGE_IY_OFF
    ld hl, 32+8
    ld de, 32+12
    call EDGE_IY_OFF
    ld hl, 32+12
    ld de, 32+16
    call EDGE_IY_OFF
    ld hl, 32+16
    ld de, 32+20
    call EDGE_IY_OFF
    ld hl, 32+20
    ld de, 32+24
    call EDGE_IY_OFF
    ld hl, 32+24
    ld de, 32+4
    call EDGE_IY_OFF
    ld hl, 32+0
    ld de, 32+28
    call EDGE_IY_OFF
    ld hl, 32+28
    ld de, 32+4
    call EDGE_IY_OFF
    ld hl, 32+16
    ld de, 20
    call EDGE_IY_OFF
    ld hl, 32+8
    ld de, 12
    call EDGE_IY_OFF
    ld hl, 32+20
    ld de, 28
    call EDGE_IY_OFF
    ret

; --- Type 1: Escher "Relativity" Dual Perpendicular Staircases ---
arch_draw_stairs:
    ld hl, 32+0
    ld de, 32+4
    call EDGE_IY_OFF
    ld hl, 32+4
    ld de, 32+8
    call EDGE_IY_OFF
    ld hl, 32+8
    ld de, 32+12
    call EDGE_IY_OFF
    ld hl, 32+16
    ld de, 32+20
    call EDGE_IY_OFF
    ld hl, 32+20
    ld de, 32+24
    call EDGE_IY_OFF
    ld hl, 32+24
    ld de, 32+28
    call EDGE_IY_OFF
    ld hl, 32+4
    ld de, 32+24
    call EDGE_IY_OFF
    ld hl, 32+8
    ld de, 32+20
    call EDGE_IY_OFF
    ld hl, 32+0
    ld de, 32+28
    call EDGE_IY_OFF
    ret

; --- Type 2: Interlocking Counter-Rotated Penrose Frames ---
arch_draw_penrose:
    ld hl, 32+0
    ld de, 32+4
    call EDGE_IY_OFF
    ld hl, 32+4
    ld de, 32+8
    call EDGE_IY_OFF
    ld hl, 32+8
    ld de, 32+12
    call EDGE_IY_OFF
    ld hl, 32+12
    ld de, 32+0
    call EDGE_IY_OFF
    ld hl, 32+16
    ld de, 32+20
    call EDGE_IY_OFF
    ld hl, 32+20
    ld de, 32+24
    call EDGE_IY_OFF
    ld hl, 32+24
    ld de, 32+28
    call EDGE_IY_OFF
    ld hl, 32+28
    ld de, 32+16
    call EDGE_IY_OFF
    ld hl, 4
    ld de, 32+16
    call EDGE_IY_OFF
    ld hl, 20
    ld de, 32+24
    call EDGE_IY_OFF
    ret

; --- Type 3: Recursive Tesseract / Hypercube Portal ---
arch_draw_hypercube:
    ld hl, 32+0
    ld de, 32+4
    call EDGE_IY_OFF
    ld hl, 32+4
    ld de, 32+8
    call EDGE_IY_OFF
    ld hl, 32+8
    ld de, 32+12
    call EDGE_IY_OFF
    ld hl, 32+12
    ld de, 32+0
    call EDGE_IY_OFF
    ld hl, 32+16
    ld de, 32+20
    call EDGE_IY_OFF
    ld hl, 32+20
    ld de, 32+24
    call EDGE_IY_OFF
    ld hl, 32+24
    ld de, 32+28
    call EDGE_IY_OFF
    ld hl, 32+28
    ld de, 32+16
    call EDGE_IY_OFF
    ld hl, 32+16
    ld de, 32+0
    call EDGE_IY_OFF
    ld hl, 32+20
    ld de, 32+4
    call EDGE_IY_OFF
    ld hl, 32+24
    ld de, 32+8
    call EDGE_IY_OFF
    ld hl, 32+28
    ld de, 32+12
    call EDGE_IY_OFF
    bit 3, (ix + 6)
    ret z
    ld hl, 32+0
    ld de, 4
    call EDGE_IY_OFF
    ld hl, 32+8
    ld de, 20
    call EDGE_IY_OFF
    ret

; --- Type 4: Folding Cross-Vault & Keystone Diamond ---
arch_draw_cross:
    ld hl, 32+0
    ld de, 32+4
    call EDGE_IY_OFF
    ld hl, 32+8
    ld de, 32+12
    call EDGE_IY_OFF
    ld hl, 32+16
    ld de, 32+20
    call EDGE_IY_OFF
    ld hl, 32+20
    ld de, 32+24
    call EDGE_IY_OFF
    ld hl, 32+24
    ld de, 32+28
    call EDGE_IY_OFF
    ld hl, 32+28
    ld de, 32+16
    call EDGE_IY_OFF
    ld hl, 32+4
    ld de, 32+20
    call EDGE_IY_OFF
    ld hl, 32+12
    ld de, 32+28
    call EDGE_IY_OFF
    ret

; Helper: HL = byte offset A in IY, DE = byte offset B in IY -> DRAW_PROJ_EDGE
EDGE_IY_OFF:
    push iy
    pop bc
    add hl, bc
    ex de, hl
    add hl, bc
    ex de, hl
    ; fall through to DRAW_PROJ_EDGE

; DRAW_PROJ_EDGE: HL -> (x0_s16, y0_s16), DE -> (x1_s16, y1_s16)
DRAW_PROJ_EDGE:
    ld c, (hl)
    inc hl
    ld b, (hl)
    ld (clip_x0), bc
    inc hl
    ld c, (hl)
    inc hl
    ld b, (hl)
    ld (clip_y0), bc

    ex de, hl
    ld c, (hl)
    inc hl
    ld b, (hl)
    ld (clip_x1), bc
    inc hl
    ld c, (hl)
    inc hl
    ld b, (hl)
    ld (clip_y1), bc
    ; fall through to DRAW_CLIPPED_LINE

; ============================================================================
; DRAW_CLIPPED_LINE: 16-bit Signed Cohen-Sutherland Clipper (0..255 x 0..191)
; ============================================================================
DRAW_CLIPPED_LINE:
    ld a, 4
    ld (clip_iter), a

clip_loop:
    ld de, (clip_x0)
    ld hl, (clip_y0)
    call COMPUTE_OUTCODE
    ld (clip_out0), a
    ld b, a

    ld de, (clip_x1)
    ld hl, (clip_y1)
    call COMPUTE_OUTCODE
    ld (clip_out1), a
    ld c, a

    ; Trivially accept if both outcodes == 0
    ld a, b
    or c
    jr nz, clip_not_trivial_accept
    ld a, (clip_x0)
    ld b, a
    ld a, (clip_y0)
    ld c, a
    ld a, (clip_x1)
    ld d, a
    ld a, (clip_y1)
    ld e, a
    jp DRAW_LINE_FAST

clip_not_trivial_accept:
    ; Trivially reject if (out0 & out1) != 0
    ld a, b
    and c
    ret nz

    ld hl, clip_iter
    dec (hl)
    ret z

    ; Ensure P0 is outside the viewport (if out0 == 0, swap P0 <-> P1)
    ld a, b
    or a
    jr nz, clip_p0_outside
    ld hl, (clip_x0)
    ld de, (clip_x1)
    ld (clip_x0), de
    ld (clip_x1), hl
    ld hl, (clip_y0)
    ld de, (clip_y1)
    ld (clip_y0), de
    ld (clip_y1), hl
    ld a, c
    ld (clip_out0), a

clip_p0_outside:
    bit 0, a
    jr nz, clip_left
    bit 1, a
    jr nz, clip_right
    bit 2, a
    jp nz, clip_top
    jp clip_bottom

clip_left:
    ld de, 0
    jr clip_to_x
clip_right:
    ld de, 255
clip_to_x:
    push de
    ld hl, (clip_y1)
    ld bc, (clip_y0)
    or a
    sbc hl, bc
    ld (clip_a), hl
    ex de, hl
    ld bc, (clip_x0)
    or a
    sbc hl, bc
    ld (clip_b), hl
    ld hl, (clip_x1)
    ld bc, (clip_x0)
    or a
    sbc hl, bc
    ld (clip_c), hl
    call SCALE_DIV_S16
    ld hl, (clip_y0)
    add hl, de
    ld (clip_y0), hl
    pop de
    ld (clip_x0), de
    jp clip_loop

clip_top:
    ld de, 0
    jr clip_to_y
clip_bottom:
    ld de, 191
clip_to_y:
    push de
    ld hl, (clip_x1)
    ld bc, (clip_x0)
    or a
    sbc hl, bc
    ld (clip_a), hl
    ex de, hl
    ld bc, (clip_y0)
    or a
    sbc hl, bc
    ld (clip_b), hl
    ld hl, (clip_y1)
    ld bc, (clip_y0)
    or a
    sbc hl, bc
    ld (clip_c), hl
    call SCALE_DIV_S16
    ld hl, (clip_x0)
    add hl, de
    ld (clip_x0), hl
    pop de
    ld (clip_y0), de
    jp clip_loop

; COMPUTE_OUTCODE: DE = signed x, HL = signed y -> A = 4-bit Cohen-Sutherland code
COMPUTE_OUTCODE:
    ld c, 0
    bit 7, d
    jr z, outc_x_nonneg
    set 0, c
    jr outc_chk_y
outc_x_nonneg:
    ld a, d
    or a
    jr z, outc_chk_y
    set 1, c
outc_chk_y:
    bit 7, h
    jr z, outc_y_nonneg
    set 2, c
    ld a, c
    ret
outc_y_nonneg:
    ld a, h
    or a
    jr nz, outc_y_gt
    ld a, l
    cp 192
    jr c, outc_done
outc_y_gt:
    set 3, c
outc_done:
    ld a, c
    ret

; ============================================================================
; DRAW_LINE_FAST: Clipped 8-bit Bresenham Line Drawer into Active Back Buffer
; Input: B = x0 (0..255), C = y0 (0..191), D = x1 (0..255), E = y1 (0..191)
; Preserves: IX, IY
; ============================================================================
DRAW_LINE_FAST:
    ld a, d
    sub b
    jr nc, dlf_dx_pos
    neg
dlf_dx_pos:
    ld h, a                         ; H = dx

    ld a, e
    sub c
    jr nc, dlf_dy_pos
    neg
dlf_dy_pos:
    ld l, a                         ; L = dy

    ld a, h
    cp l
    jp c, dlf_y_major

; --- X-Major (dx >= dy) ---
    ld a, d
    cp b
    jr nc, dlf_x_ordered
    ld a, b
    ld b, d
    ld d, a
    ld a, c
    ld c, e
    ld e, a
dlf_x_ordered:
    ld a, e
    cp c                            ; Carry set => y0 > y1 (step UP)
    push af
    push hl                         ; save H=dx, L=dy
    call CALC_PIX_ADDR              ; HL = VRAM addr, A = pixel mask
    ld c, a                         ; C = pixel mask
    pop de                          ; D = dx, E = dy
    ld b, d
    inc b                           ; B = dx + 1 (0 == 256 pixels)
    ld a, d
    srl a
    ex af, af'                      ; A' = dx >> 1
    pop af
    jr c, dlf_x_loop_up

dlf_x_loop_down:
    ld a, (hl)
    or c
    ld (hl), a
    rrc c
    jr nc, dlf_xd_no_inc
    inc l
dlf_xd_no_inc:
    ex af, af'
    sub e
    jr nc, dlf_xd_noy
    add a, d
    ex af, af'
    inc h
    ld a, h
    and 7
    jr nz, dlf_xd_next
    ld a, l
    add a, 32
    ld l, a
    jr c, dlf_xd_next
    ld a, h
    sub 8
    ld h, a
dlf_xd_next:
    djnz dlf_x_loop_down
    ret
dlf_xd_noy:
    ex af, af'
    djnz dlf_x_loop_down
    ret

dlf_x_loop_up:
    ld a, (hl)
    or c
    ld (hl), a
    rrc c
    jr nc, dlf_xu_no_inc
    inc l
dlf_xu_no_inc:
    ex af, af'
    sub e
    jr nc, dlf_xu_noy
    add a, d
    ex af, af'
    ld a, h
    dec h
    and 7
    jr nz, dlf_xu_next
    ld a, l
    sub 32
    ld l, a
    jr c, dlf_xu_next
    ld a, h
    add a, 8
    ld h, a
dlf_xu_next:
    djnz dlf_x_loop_up
    ret
dlf_xu_noy:
    ex af, af'
    djnz dlf_x_loop_up
    ret

; --- Y-Major (dy > dx) ---
dlf_y_major:
    ld a, e
    cp c
    jr nc, dlf_y_ordered
    ld a, b
    ld b, d
    ld d, a
    ld a, c
    ld c, e
    ld e, a
dlf_y_ordered:
    ld a, d
    cp b                            ; Carry set => x1 < x0 (step LEFT)
    push af
    push hl                         ; H=dx, L=dy
    call CALC_PIX_ADDR
    ld c, a                         ; C = pixel mask
    pop de
    ld a, d
    ld d, e                         ; D = dy (major)
    ld e, a                         ; E = dx (minor)
    ld b, d
    inc b                           ; B = dy + 1
    ld a, d
    srl a
    ex af, af'                      ; A' = dy >> 1
    pop af
    jr c, dlf_y_loop_left

dlf_y_loop_right:
    ld a, (hl)
    or c
    ld (hl), a
    ex af, af'
    sub e
    jr nc, dlf_yr_nox
    add a, d
    ex af, af'
    rrc c
    jr nc, dlf_yr_step_y
    inc l
    jr dlf_yr_step_y
dlf_yr_nox:
    ex af, af'
dlf_yr_step_y:
    inc h
    ld a, h
    and 7
    jr nz, dlf_yr_next
    ld a, l
    add a, 32
    ld l, a
    jr c, dlf_yr_next
    ld a, h
    sub 8
    ld h, a
dlf_yr_next:
    djnz dlf_y_loop_right
    ret

dlf_y_loop_left:
    ld a, (hl)
    or c
    ld (hl), a
    ex af, af'
    sub e
    jr nc, dlf_yl_nox
    add a, d
    ex af, af'
    rlc c
    jr nc, dlf_yl_step_y
    dec l
    jr dlf_yl_step_y
dlf_yl_nox:
    ex af, af'
dlf_yl_step_y:
    inc h
    ld a, h
    and 7
    jr nz, dlf_yl_next
    ld a, l
    add a, 32
    ld l, a
    jr c, dlf_yl_next
    ld a, h
    sub 8
    ld h, a
dlf_yl_next:
    djnz dlf_y_loop_left
    ret

; CALC_PIX_ADDR: Input B = x (0..255), C = y (0..191)
;                Output HL = VRAM address, A = pixel bitmask
CALC_PIX_ADDR:
    ld h, HIGH Y_ADDR_LO
    ld l, c
    ld e, (hl)
    inc h                           ; HIGH Y_ADDR_HI
    ld a, (buf_hi_mask)
    or (hl)
    ld d, a
    ld h, HIGH X_OFF_TAB
    ld l, b
    ld a, (hl)
    or e
    ld e, a
    inc h                           ; HIGH X_MASK_TAB
    ld a, (hl)
    ex de, hl
    ret

; ============================================================================
; MUSIC MODULE & RUNTIME DATA
; ============================================================================
    INCLUDE "music.asm"

; Runtime Variables
cur_port_7ffd:  DB PORT_7FFD_BANK5
cur_screen:     DB 0
buf_hi_mask:    DB 0
frame_ticks:    DB 0
frame_dt:       DB 1
clr_saved_sp:   DW 0

prng_state:     DW $A73C
cur_regime:     DB 0
slice_counter:  DB 0
retired_new_z:  DB 0

global_angle:   DW 0
curve_phase_x:  DW 0
curve_phase_y:  DW 0
twist_phase:    DW 0
z_sub_accum:    DB 0

proj_scale:     DB 0
proj_theta:     DB 0
proj_ang:       DB 0
proj_cx:        DW 128
proj_cy:        DW 96

clip_x0:        DW 0
clip_y0:        DW 0
clip_x1:        DW 0
clip_y1:        DW 0
clip_out0:      DB 0
clip_out1:      DB 0
clip_iter:      DB 0
clip_a:         DW 0
clip_b:         DW 0
clip_c:         DW 0

; 8 active tunnel slices * 16 bytes = 128 bytes
SLICE_ARRAY:    DS N_SLICES * SLICE_SIZE, 0

; Projected 2D vertices: 8 slices * 16 vertices * 4 bytes = 512 bytes
PROJ_BUF:       DS N_SLICES * 64, 0

    IF $ > $BC00
        .ERROR "Program exceeded $BC00 stack boundary!"
    ENDIF

    END STARTUP
