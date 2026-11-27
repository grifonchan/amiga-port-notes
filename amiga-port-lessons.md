# Amiga arcade ports: lessons learned (Psychic 5 on the A1200)

What this project found out the hard way, written for the next port (any
arcade game on an A1200 / AGA in 68020 asm). Each item: the fact, how it was
found or measured, where the code is. Project specifics are in each project's CLAUDE.md; the code cited is in the
Psychic 5 repository (`vibechic5`, branch `v2-proto`, folder `game/`).

## 1. Display (AGA)

- **64-bit fetch (FMODE 3)**: bitplane pointers, modulos and line widths must
  be multiples of 8 bytes; a chip buffer's start needs `cnop 0,8` or an
  AllocMem block (8-aligned). Sprite data must be 64-bit aligned too (a
  misaligned sprite block shows as stripes).
- **Write bitplane pointers in the order the AGA fetches the planes** (4 6 2 7
  3 5 1 for 7 planes) and write the pointers of planes the previous region
  does not fetch earlier (e.g. during a 5-plane panel): with all 7 written at
  a boundary line, the last ones arrived after the first fetch and plane 7
  showed shifted by 64 px. `game/copper.s` (ord17 / ord15 / ord67).
- **Copper WAITs past line 255** need one `WAIT $FFDF` first, once per list,
  before the first wait with line >= 256 (PAL bottom areas, a ring split
  low on the screen). Never put a split exactly on line 255 without it.
  `game/copper.s` `.wait`.
- **DIWSTOP's vertical is 8 bits with V8 = !V7**: $05 means $105, $2C means
  $12C; compute (top + height) & $FF.
- **A vertical game on a horizontal screen**: rotate the graphics once on the
  PC (ROT270), keep the arcade's coordinates in the logic, convert only when
  drawing. A scrolling world fits a ring buffer of N rows with a copper
  split where the ring wraps; when N is not a power of two, replace every
  `and #RING-1` with a `divu` (few sites).
- **Light / shadow blends** of arcade sprites: one extra bitplane as a
  "light" plane (colours 64-127 = colours 0-63 lightened) costs one OR blit
  of the mask; shadows were invisible in practice and dropped.
- **Wide sprites**: FMODE $000F gives 64-px sprites at no extra DMA cost;
  a tall object (a giant leg) can be 3 attached pairs with zero chip writes
  per frame: copy it to chip once, let the copper write SPRxPT/POS/CTL each
  frame, end each sprite's data exactly where it should stop (an early VSTOP
  makes the DMA read image data as control words).

## 2. Performance (measured on Amiberry cycle-exact, A1200 68EC020 14 MHz)

- **Blitter non-nasty + a blit queue run by the blitter-finished interrupt**:
  the CPU computes the next frame while the blits run; nasty mode stalls the
  CPU on every chip access (24 -> 20 BOBs). Capacity at 60 fps with display
  7 planes, sprites, audio: about **26 BOBs 16x16** (a 32x32 = 2.76 of them,
  a 3-block platform as one opaque rectangle blit = 1.9).
- **Keep everything but buffers in fast RAM**; images the CPU copies into
  sprites (player frames) do not need chip RAM.
- **Cap the load** (here 25 BOB units): defer new small enemies instead of
  dropping them; the arcade peaks (boss rooms) fit.
- Measure with a mailbox the host reads (frames, missed frames, longest
  frame in lines) rather than by eye; for the why, a profiling build that
  logs per frame the line when the blits are queued, when the logic ends,
  when the blitter ends, and the blits by kind (erasing / tiles / objects):
  it showed at once whether the CPU or the blitter was late
  (`-DPROFLOG`, `play.py` step `prof`).
- **Background tiles that change in place** (an animated boss face: 16
  cells every other frame) cost 3 blits per cell (two screen buffers and
  the clean one): draw into the buffer being built and the clean one now,
  into the buffer on the screen the next frame (when it is the one being
  built); skip cells whose tile does not change. Boss fights went from up
  to 80 missed frames a minute to about 10 (NTSC).
- **Linear searches grow with the data**: a glyph lookup that scanned every
  glyph (300, then 600 after adding screens) made text redraws cost 250
  lines; index by code once per load.

## 3. Time base and PAL / NTSC

- The arcade ran at 54 Hz. **NTSC**: logic once a frame, frame counts x 60/54,
  speeds x 54/60, the arcade-tick parts on a 54-in-60 accumulator.
  **PAL**: run the whole logic at the arcade's rate (54 Hz: once or twice a
  frame, 54 in 50) with the arcade's values untouched; draw once a frame;
  ignore a press in the second step. This was simpler and more faithful
  than rescaling to 50.
- **One executable, mode at runtime**: every rate- or display-dependent value
  becomes a variable copied at start from an NTSC and a PAL table
  (`game/mode.s`). Auto from graphics.library's PAL flag, overridable by
  `-PAL` / `-NTSC` arguments or tooltypes.
- Regression trick: a deterministic per-frame log of the player (script-fed
  input) compared byte for byte before / after a refactor proved NTSC
  unchanged across a 50-file change.

## 4. Sound

- **Never time music by counting frames**: a non-interlaced frame is 262 or
  263 lines and the audio drifted (noise, cacophony). Use a CIA-B timer (its
  E-clock comes from the same crystal as Paula's): tick = colour clocks / 5.
- Mixing several channels into one Paula channel: do it in a level-1
  (software) interrupt requested by the timer, a few ticks ahead of Paula,
  into rings in chip RAM that Paula loops by itself.
- Samples oversampled x4 offline (sinc) make nearest-sample reading as good
  as interpolation at no CPU cost; square waves from band-limited tables
  (pick the table with the harmonics below Nyquist).
- PAL mixer: keep samples-per-tick **even** if the mixer works in pairs; with
  a tick of 23100 colour clocks: period 330, 70 samples (153.545 Hz).
- Keep a Python reference of the mixer and compare captures byte for byte
  (`game/sndref.py`, `game/sndcap.py`); start the capture at the first tune
  command, not at boot.
- Split the sound by game phase (play / game over / ending) when memory is
  short: the arcade's music does not change per level.

## 5. Taking over and giving back the machine (OS-friendly)

- Take: LoadView(NULL), WaitTOF x2, OwnBlitter, WaitBlit, Forbid, VBR via
  Supervisor (68010+), save DMACON / INTENA, all interrupts off, own vectors.
- Give back: interrupts and DMA off, vectors back, **CIA state exactly as
  found**: read the enabled CIA-B interrupts with ciab.resource
  `AbleICR(0)` before touching them and restore that mask (writing a fixed
  `$84` was a guess), restore the timer's control register and latch;
  restore DMACON (if the game started before any screen existed, bitplane
  DMA was off: turn the display DMA on); `gb_copinit` into COP1LC, Permit,
  LoadView(old view), WaitTOF x2, DisownBlitter, intuition
  `RethinkDisplay()`.
- **Workbench start**: if `pr_CLI` is 0, WaitPort + GetMsg the WBStartup
  message first, CurrentDir to `sm_ArgList[0].wa_Lock` (files beside the
  icon), read tooltypes (icon.library GetDiskObject / FindToolType), and at
  the very end Forbid + ReplyMsg. Give the icon a stack size.
- **Quit / restart from anywhere** (F10 / F9): save the stack pointer at the
  game's entry and restore it from the keyboard handler, after waiting for
  the blit queue to empty; simpler than unwinding every screen loop.
- **Testing the exit**: a startup-sequence with an `echo` after the game,
  and a screenshot a few seconds after the quit: the shell window with the
  text = the system is back (Exec alive is not enough: read ExecBase's
  task lists through the emulator to see who is missing). Run it several
  times: failures can be intermittent.
- **Amiberry pitfall (2026-11-27)**: with the emulated hard disk as a host
  directory (`filesystem2=...`/`uaehf0=dir`) **on btrfs**, the boot shell
  sometimes died after the game quit (screen black, Exec alive, the shell's
  process gone) for every build, old ones too; the same directory on tmpfs:
  always fine. Not the game: test exits from a tmpfs copy (or an HDF).
  Found by bisecting with `git worktree` (the worktree lived on /tmp).
- Do not write into low chip memory (a mailbox at $3C0 reaches past $400)
  once the system is running again.

## 6. Tooling that paid off

- **Amiberry headless** (Xvfb, IPC socket): read / write memory, send keys,
  screenshots; a mailbox at a fixed chip address with frame counters, state
  and an input word lets a Python script drive the game frame by frame
  (`game/play.py`, `game/run.sh`). `sleep` steps for after-exit checks.
- **MAME Lua** for the arcade side: per-frame RAM logs, captures of screens
  (`register_frame_done` works with `-video none`), snapshots, RAM pokes to
  reach states (time up, game over, a given score). Always pass an empty
  `-cfg_directory`: a saved cfg can force DIP switches (an invulnerability
  DIP hid every death).
- Behaviour specs written from MAME observation + disassembly reading, then
  rewritten (not translated) in 68k: docs/*-spec.md.
- Graphics come from the user's ROM at build time and are never committed;
  generators write to build/.
- **Bisecting a regression**: `git worktree add` at an old commit, symlink
  build/ roms/ tools/, rebuild there; compare under the same test.

## 7. vasm / 68020 pitfalls hit

- `divu.w` with a dirty upper word in the dividend: always `moveq #0` /
  `and.l #$ffff` first (several bugs: wrong blit heights, a spin that never
  turned).
- No memory-to-memory `sub`/`add`/`cmp`: go through a register.
- `bsr.s` / `bra.s` out of range after code grows: use the long forms.
- A global label in the middle of a routine ends the scope of its local
  `.labels`: add a flag test at the top instead of a second entry point.
- Clobbered registers after a helper call (a `bsr` that sets d0) silently
  aborted a sequence; reload loop variables after calls.
- `pkill -f PATTERN` matches the shell running it: use exact PIDs.
