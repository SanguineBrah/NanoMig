# Resource and timing optimisations (Nov 2026)

The Tang Nano 20k (GW2AR-18) AGA build was effectively full: 97% logic,
99% CLS, and clk28 met timing with no margin (28.6 MHz vs 28.5 MHz
required). This document describes the changes that freed up space and
timing headroom so that more functionality can be added.

All changes are meant to be **cycle- and bit-exact**: the logic at every
module port behaves exactly as before. None of them changes what the core
does, only how much FPGA it needs to do it. The one exception, listed first,
is a fix for a synthesis tool bug that silently broke the TG68K.

Each change is a separate commit on the `resource-optimisations` branch, so
any of them can be reviewed, bisected or reverted on its own.

> **Status:** verified in synthesis, place & route and formal/brute-force
> checks as described below, but **not yet tested on hardware**. The CPU
> changes (TG68K, FX68K) need the most testing.

## Results

Full place & route, Gowin EDA V1.9.12.04, nano20k with `-place_option 3`.

| Build | Before | After | clk28 Fmax (28.5 MHz required) |
|---|---|---|---|
| nano20k AGA (TG68K) | 20000 logic (97%), CLS 99% | 17755 logic (86%), CLS 92% | 28.6 → 36.5 MHz |
| nano20k OCS (FX68K) | 16070 logic (78%), CLS 89% | 13479 logic (65%), CLS 85% | 40.6 → 43.6 MHz |
| tp25k (same sources) | 16902 logic (74%) | 16222 logic (71%) | 42.0 → 47.7 MHz |

"Logic" is Gowin's LUT + ALU + 6 × SSRAM(RAM16) figure. On the AGA build
this is about 3000 logic of free space where there were about 700 before,
and the critical clock has about 8 MHz of slack where it had none.

All nano20k builds meet timing with no setup or hold violations. The tp25k
build reports 1 setup and 6 hold violations on the `rLockOut` →
`rst_sync`/`clk_div` reset paths. The unmodified sources report the same
ones, so they are not caused by these changes.

## The changes

Savings are Gowin synthesis LUT counts unless stated otherwise. Gowin's
results move by up to ±250 LUT inside the TG68K from unrelated edits, so
small changes were measured on the module's own LUT count (see
[Measuring](#measuring)), not on the device total.

### 0. TG68K: remove VHDL input port defaults (bug fix, not an optimisation)

`src/tg68k/TG68K_Pack.vhd`, `TG68K_ALU.vhd`, `TG68KdotC_Kernel.vhd`

GowinSynthesis V1.9.12.04 ignores the signal connected to a VHDL input port
when that port has a default value and the entity is instantiated from
Verilog. It uses the default instead. That silently tied `CPU`, `IPL`,
`clkena_in` and others to constants, so **AGA builds made with this Gowin
version had a broken CPU**. The defaults are removed (every instantiation
connects these ports anyway) and a comment in the kernel entity explains why.

### 1. TG68K: `syn_keep` on internal datapath nets (≈ −1000 logic)

`src/tg68k/TG68K_ALU.vhd`, `src/tg68k/TG68KdotC_Kernel.vhd`

This is the biggest single win. Gowin duplicates large shared logic cones
(the ALU operand mux, the barrel shifter, the bitfield masks and others)
into every consumer across the hierarchy, instead of building them once.
`attribute syn_keep` on the shared net forces it to exist as a real net,
which stops the duplication.

Kept nets:
- ALU: `OP1in`, `BSout`, `bf_set2`, `datareg`, `shifted_bitmask`,
  `unshifted_bitmask`, `result_bs`, `ALU`, `bits_out`, `div_quot`,
  `bs_shift_mod`, `bit_nr`, `result`
- Kernel: `OP2out`, `memaddr_a`

**Verification:** none needed. `syn_keep` is a synthesis attribute only and
cannot change behaviour.

The same attribute was tried in the FX68K and the chipset, where it saved
nothing or made things worse.

### 2. TG68K: cheaper BFFFO offset, ASL overflow flag and divider (≈ −100 to −200 LUT, timing)

`src/tg68k/TG68K_ALU.vhd`, `src/tg68k/TG68KdotC_Kernel.vhd`

- **BFFFO.** The kernel computed `bf_full_offset + bf_width + 1` into a
  register and the ALU then subtracted `bf_firstbit`. The kernel now passes
  `bf_full_offset` unchanged, and the ALU adds the small 7-bit term
  `ffo_delta = bf_width + 1 - bf_firstbit`, sign-extended. That is one
  32-bit adder instead of two, and the 32-bit add moves off the kernel's
  path.
- **ASL V flag.** `asl_over_xor - hot_msb` was a 33-bit subtractor used
  only for its borrow bit. The borrow is equivalent to "any
  `asl_over_xor` bit at a position at or above `bit_msb`", which is now
  computed with an AND against the existing `asr_sign` mask.
- **Divider.** The two adders (`A + ('1'&X)` for a negative signed
  divisor, `A - ('0'&X)` otherwise) became one adder with a conditional
  inversion: `A - X = A + ~X + 1`, with the +1 brought in as a carry-in
  bit.

**Verification:**
- The ASL flag was brute-force checked.
- The BFFFO and divider rewrites were checked by reasoning against the
  source.
- The divider relies on `OP2outext = OP2out(31:16)` whenever `signedOP='1'`,
  noted in a code comment.

### 3. TG68K: byte-lane register file (small LUT saving, mainly timing)

`src/tg68k/TG68KdotC_Kernel.vhd`

The register file was a single 32-bit array. Byte and word writes merged
the old value back in through `regin` (`regin(15:8) <= reg_QA(15:8)` and so
on), which put the read mux in front of the write data. The array is now
split into three lanes (`regfile_b0` for 7:0, `regfile_b1` for 15:8,
`regfile_w1` for 31:16), each with its own write enable. Writing back the
old value is the same as not writing.

**Verification:** by reasoning. `regin` feeds only the register file and an
unconnected debug port, so removing the merge does not change anything
visible.

### 4. FX68K: register file as RAM with a live value table (≈ −2300 logic, OCS)

`src/fx68k/fx68k.sv`

The FX68K register file (18 × 32 bit) has two write ports (RX and RY) and
supports byte writes. Gowin therefore built it from 576 flip-flops, each
with its own write mux. It now uses the standard "live value table" (LVT)
construction:

- Two banks per half: `regsLx`/`regsLy` and `regsHx`/`regsHy`. Each bank
  has one write port, so it maps to distributed RAM (RAM16).
- `lvtL`/`lvtH` hold one bit per register recording which bank was written
  last. A read returns `lvt[i] ? y[i] : x[i]`.
- RY has priority when both ports write the same register in the same
  cycle, as in the original sequential code.
- A byte write needs the old upper byte. It is read from the register
  itself, or, when RX writes the same register in the same cycle, taken
  from RX's new value (`ryKeepHi`). This keeps the original "RX first, then
  RY" semantics.
- The four read ports (`rxL_rd` etc.) are built once and shared by all bus
  muxes.

**Verification:** proven with a yosys/ABC PDR sequential equivalence check
on a model of the register file (old code against new code). The model
was written by hand, so the diff deserves a careful review.

### 5. HDMI: constant video timing thresholds

`src/hdmi/hdmi.sv`

Thresholds such as `screen_width + hsync_pulse_start` were computed at run
time from the muxed timing values, which built adders behind muxes. The
timing constants are now localparams. Each threshold is selected from
per-mode constants folded at elaboration time, with each value written as
the expression it replaces. `num_packets_alongside` (4/3/1 for the three
modes) is a constant per mode.

**Verification:** register-cut combinational equivalence (yosys SAT) of the
whole `hdmi` module, with a planted-bug control.

### 6. HDMI: narrower audio frame counter

`src/hdmi/packet_picker.sv`, `src/hdmi/audio_sample_packet.sv`

The IEC 60958 frame counter advances by 4 and wraps at 192, so its two
low bits are always zero. Only the upper six bits (0..47) are stored now.
`audio_sample_packet` then needs no adders or wrap logic for
`frame_counter + i`: the result is `{frame_counter[7:2], i}`.

**Verification:** included in the `hdmi` equivalence check.

### 7. HDMI: audio double buffer without read mux (≈ −296 LUT)

`src/hdmi/packet_picker.sv`, `src/tang/nano20k/nanomig_hdmi.sdc`, `src/mistle/gw5a_25/nanomig.sdc`

The ping-pong buffer `audio_sample_word_buffer[2][4][2]` needed a 2:1 read
mux plus indexed writes on both halves. It is replaced by:

- `sample_fill` holds samples 0..2 of the set being collected.
- When the 4th sample arrives, all four are copied into `sample_done`.

`sample_done` always equals the half the old code read (the last completely
filled one).

The `audio_sample_word_transfer_mux` only differed from its input when no
transfer was taking place, and it is only used during a transfer, so it is
now a plain assignment.

The SDC false paths that pointed at `audio_sample_word_buffer` now point at
`sample_fill`/`sample_done`.

**Verification:** yosys/ABC PDR sequential proof, plus the `hdmi`
register-cut check with a planted-bug control. As with the FX68K, part of
the proof used a hand-written model, so the diff deserves a careful
review.

### 8. Agnus beam counter: compare-then-select (≈ −57 LUT)

`src/minimig-aga/agnus_beamcounter.v`

`hpos == (sel ? reg : CONST)` became `sel ? (hpos == reg) : (hpos == CONST)`
for all programmable beam registers (`hsstrt`, `hsstop`, `hcenter`,
`hbstrt`, `hbstop`, `htotal`, `vsstrt`, `vsstrt+1`, `vsstop`, `vtotal`,
`vbstop`). Comparing against a constant is much cheaper than muxing an 11-bit
operand first.

**Verification:** yosys/ABC PDR sequential proof.

### 9. Blitter address generator: single adder (≈ −89 LUT)

`src/minimig-aga/agnus_blitter_adrgen.v`

The pointer ±1 step followed by ±modulo used two chained 20-bit
add/subtract stages. It is now one add, `ptr + op_mod + op_c`. A
subtraction is written as `~mod + 1`, and the +1, together with the ±1
step, goes into the small constant `op_c`.

**Verification:** register-cut equivalence, planted bug caught.

### 10. Denise sprite shifter: index instead of shift (≈ −116 to −131 LUT, AGA)

`src/minimig-aga/denise_sprites_shifter.v` (`DENISE_EBR` branch only)

The two 16-bit sprite shift registers shifted left every pixel. The words
now stay static and the output bit is `shifta[~shiftidx]`, using the
existing `shiftidx` counter. After 16 shifts the real shift register would
be all zeros; a new `drained` flag reproduces that.

**Verification:** register-cut equivalence of the sprite modules.

### 11. Floppy: narrow LBA computation

`src/minimig-aga/paula_floppy.v`

`track * 11 + sector` was computed at 32 bits, the width the integer
constant implies. The largest value is 255 × 11 + 255 = 3060, so it is now
computed at 12 bits and zero-extended, and the read path shares one
computation.

**Verification:** register-cut equivalence with a planted-bug control.

### 12. userio: shared mouse counter adders

`src/minimig-aga/userio.v`

- Each mouse counter had a +1 adder and a −1 adder. It now has one adder
  that adds `+1` or `0xFF`; increment still has priority.
- The JOY0DAT read had separate adders for joystick and mouse mode. It now
  masks the low two bits of `mouse0dat` in joystick mode and uses one pair
  of 8-bit adders. No carry can come out of the masked bits.

**Verification:** register-cut equivalence with a planted-bug control.

### 13. Keymap as a parallel case (≈ −46 LUT)

`src/misc/amiga_keymap.v`

A long `?:` priority chain became a `case` statement (the keys are
distinct, so priority never mattered), with the per-key comments kept.

**Verification:** PDR proof.

### 14. IDE identify table as a parallel case (≈ −34 LUT)

`src/nanomig.v`

The same pattern as the keymap: a 43-deep `?:` chain on `ide_exec_cnt`
became a `case` statement with default `16'h0000`. The full design
dropped from 19597 to 19363 logic, but only 34 of that is in `nanomig`
itself; the rest is spread over other modules and is likely synthesis
noise.

**Verification:** register-cut equivalence with a planted-bug control.

### 15. SD card: remove dead read-CRC logic (≈ −19 LUT)

`src/misc/sd_rw.v`

- The read CRC was computed (`data_crc` during `RDATA`) and the card's CRC
  was received (`read_crc`), but they were never compared. Both are
  removed.
- `data_crc` is still used for writes. The CRC is now shifted out instead
  of read through a 16:1 mux.
- `ridx` is 24 bits instead of 26; the largest timeout fits.

**Verification:** equivalence at the `sd_rw` ports.

### 16. Build and constraints

- **`src/scripts/build.tcl`:** `set_option_int -place_option 3` for nano20k.
  The default placer missed timing on 2 of 3 AGA netlists before the other
  changes. `place_option 3` met it every time; `place_option 4` failed.
- **`src/tang/nano20k/nanomig_hdmi.sdc`:** `clk_hdmi` is defined on the PLL
  output pin (`amigaclks/tmdsclk_inst/CLKOUT`) instead of the net
  `clk_pixel_x5`. V1.9.12.04 renames that net, so the constraint was
  silently dropped. The other boards already use the pin style.
- **Generated SDCs:** `nanomig_tang_nano20k*.sdc` are regenerated by the
  build.

## Verification method

The equivalence checks used yosys 0.33, with no external SMT solvers.

- **Register-cut combinational equivalence.**
  - Every flip-flop of the original and the new module becomes a pair of
    ports: Q as an input, D as an output. `expose -evert-dff` does this.
    The SAT solver then proves that all outputs and next-state values
    match.
  - This works for changes that keep the same state registers.
  - Child modules are replaced by stubs so that only the changed module is
    compared.
- **Sequential proofs.** For changes that add, remove or
  re-encode state (the frame counter, the sprite `drained` flag, the
  packet_picker buffer, the LVT), a miter of both versions is written as
  AIGER and proven with ABC's PDR engine.
- **Planted-bug controls.** Every proof was re-run with a deliberate bug in
  the new code, and the bug had to be found. This caught a real problem in
  the harness: `miter -ignore_gold_x` silently masked differences, so it is
  not used, and all proofs were re-run without it.
- **VHDL.** yosys 0.33 has no VHDL front end here, so the TG68K changes
  were checked by reasoning and brute force as described for each change.
- **Simulation copy.** `src/tg68k/verilog/` holds a Verilog translation of
  the TG68K that the Verilator simulation uses. It was not changed; the
  changes are synthesis-equivalent, so it still describes the same CPU.

## Measuring

- Each change was measured with a synthesis-only Gowin run (about 3.5
  minutes) on a copy of the tree.
- Per-module LUT counts were taken from Gowin's `*_syn_rsc.xml` report
  (each module's own cells, without its children) and compared between
  runs.
- Device-total numbers come from full place & route builds.

Compare per-module counts, not totals: an unrelated edit can move the TG68K
by ±250 LUT.

## Option not applied: `BarrelShifter => 0`

Adding `.BarrelShifter(0)` to the TG68K instantiation in
`src/minimig-aga/cpu_wrapper.v` (the kernel default is 1) saves another 579 logic on AGA (86% → 84%). The cost is that shifts and
rotates take one cycle per bit, as on a 68000, instead of being
constant-time as on a real 68020, and clk28 drops to 31.9 MHz. It is left
enabled.

## Ideas rejected

- **Keymap or IDE identify table in BSRAM** (about 60–90 LUT each): a block
  RAM read adds a clock of latency.
- **Deriving `sectoraddr` in `sd_rw.v`** (about −37 LUT, −32 registers):
  only safe once the `sd_card` race below is fixed.
- **OCS (non-EBR) sprite shifter variant** (about −48 logic net): each
  extra counter costs ALUs, and it was not proven.
- **`syn_keep` outside the TG68K:** no gain, or worse.
- **Binary `micro_state` encoding in the TG68K:** worse.
- **Global Gowin options:**
  - `-dsp_style dsp` and `-rom_style block_rom` both overflowed the device.
  - `place_option 4` missed timing.

## Existing bugs found (not fixed)

These change behaviour, so they are outside the scope of an exact
optimisation. They are listed here for follow-up.

- **`src/misc/sd_rw.v`:** the read state machine enters `RTIMEOUT` but
  `RTIMEOUT` has no case branch, so a read timeout never recovers.
- **`src/misc/sd_card.v` (around lines 412–453):** an MCU request can race
  a core request and change the sector address in the middle of a read.
- **RTC chain (`src/minimig-aga/minimig.v` around line 981):** the
  tens-of-minutes step tests and updates `rtc_reg_2` (the minutes ones)
  again instead of the next digit, so the minutes carry is wrong. RTC is
  not enabled on nano20k.
