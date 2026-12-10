# Amiga arcade ports: lessons learned (Psychic 5 on the A1200)

What this project found out the hard way, written for the next port (any
arcade game on an A1200 / AGA in 68020 asm). Each item: the fact, how it was
found or measured, where the code is. Project specifics are in each project's CLAUDE.md; the code cited is in the
Psychic 5 repository (`vibechic5`, branch `v2-proto`, folder `game/`).

## 0. vasm

- **Operator precedence (Motorola syntax): `<<`, `>>`, `|`, `&` bind tighter
  than `*` and `+`.** Checked: `5*2<<16|62` assembles to $000A0136
  (5 x ($20000|62)), `2+3<<4` to 50. Put parentheses around every product
  or sum inside a shifted / ORed constant: `(NPL-1)*2<<16|(BPR-2)` gave a
  wrong blitter modulo (Psychic 5 `gameecs/`).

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
  A mid-screen split (a ring wrap) rewrites every pointer at the end of the
  line before: from a WAIT at $DF, 14 MOVEs (7 planes) arrive in time, 16
  (8 planes) do not (one plane 64 px off below the split); a WAIT at $D5
  fixes it with no damage to the line before (Psychic 5 `game256/`). Test a
  split at a camera where it is on screen: a test that never wraps the ring
  shows nothing.
- **AGA colour banks: the CPU and the copper must not both use BPLCON3.** A
  colour above 31 is a BPLCON3 bank select, then the COLORxx write. If the
  copper also switches banks during the frame (e.g. reloading a panel's
  colours), a CPU palette write can land in the copper's bank: wrong
  registers. In the emulator it showed once (a grey band in a demo); on an
  A1200 with a PiStorm every tile and BOB colour was wrong. Fix: the CPU
  writes a shadow palette and a list of changed colours, and the copper
  list writes them at its start in the vertical blank (Psychic 5
  `game256/palette.s` setcolour / col_emit).
- **Copper WAITs past line 255** need one `WAIT $FFDF` first, once per list,
  before the first wait with line >= 256 (PAL bottom areas, a ring split
  low on the screen). Never put a split exactly on line 255 without it.
  `game/copper.s` `.wait`.
- **A palette reload between two screen regions needs a line of its own** (OCS / ECS, or any region
  change that rewrites most of the 32 colour registers): the horizontal blank holds about 28 MOVEs at
  most, so the copper turns the planes off on a whole line (WAIT $07, BPLCON0 without planes, the
  colours, scroll, modulos and pointers, then the new depth after a WAIT at $D1): 45-47 MOVEs end
  near $C3. Make that line an extra **black spacer** line; never take it from a panel on the belief that
  its edge row is empty: check the data. Psychic 5 `gameecs/` used the top panel's last line and the
  bottom panel's first for this and both rows (box edges, the tops of letters) were missing on every
  machine, emulator included: the user saw it on an A1200. Lines usable (Amiberry): NTSC $15-$105 (241,
  $14 is still in the vertical blank; $105 is the frame's last line), PAL much more. 16 + 1 + 208 + 1 +
  16 = 242 does not fit in NTSC: one playfield line hides under the spacer (`gameecs/copper.s`,
  `mode.s` mode_set).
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
- **Rescaled 60 Hz logic feels less smooth than the arcade's own steps**
  (Psychic 5, 2026-12-02, the user on a PAL A1200 with PiStorm): the PAL
  AGA / ECS builds "run buttery like the arcade", the RTG / FamiOS builds
  (always the NTSC tables at 60) did not, with no dropped frames. Cause:
  rescaled speeds give uneven pixel steps (walk 1, 1, 2 instead of the
  arcade's 1, 2, 1, 2) and the 54-in-60 parts hold still one frame in 10;
  at 3x / 4x every pixel step is 3-4 monitor pixels. Fix: the RTG builds
  follow the machine's PAL flag like the others; PAL = the arcade's logic
  and values, 54 calls in 60 display frames (a frame with no tick redraws
  the same; a press in that frame kept for the next tick), the display
  still at 60. A `Video: NTSC / PAL` cycle in the launcher, defaulting to
  the machine's. Exact regression runs on a PAL test machine then need a
  forced-NTSC build switch.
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
- **Restarting a ring mixer: turn the audio DMA off first** (Psychic 5,
  2026-11-29). A Paula channel already playing takes new AUDxLC / AUDxLEN
  only when its current loop ends, so "set the pointers, DMACON on" does
  not restart it: it keeps reading the ring out of step with the mixer's
  tick 0 and plays noise until something switches the DMA off (here: a
  new game taking the machine). It hid in the emulator because a silence
  command usually turned the DMA off before the sound set changed; on a
  PiStorm the change came first. The mixer's init writes DMACON $000F
  (channels off) and Paula is started again on the next timer tick.

- **Byte-summing mixers: pick the gains from every tune, or per tune**
  (Psychic 5, 2026-11-30). Summing a channel's voices in bytes (`add.b`,
  each voice already x volume >> shift through a table) is cheap but
  wraps silently: +144 becomes -112, a full-scale click per sample. The
  shifts had been chosen from the in-game tunes' peaks only; the game
  over's continue tune (peaks 169 / 163 of 127) was garbled for its first
  two seconds on the real machine. Fix without CPU cost: the converter
  plays every tune through the reference mixer (two rounds of its loop)
  and stores per tune and channel the extra shift that keeps every sum in
  the byte; the mixer switches volume tables at the tune command, tags
  each ring chunk with its shifts, and the timer tick writes Paula's
  AUDxVOL (64 >> (7 - shift), the balance unchanged) when Paula starts a
  chunk with other shifts. A reference mixer that keeps the unwrapped sums
  (Python ints) finds such wraps offline: count `not -128 <= sum <= 127`.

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
- **A Ctrl+letter quit key** (Ctrl+Q beside F10, Psychic 5 2026-12-01):
  with the machine taken (CIA serial port, or a WHDLoad level 2 queue)
  track the raw Ctrl code yourself ($63 down / $E3 up) and test it before
  any other use of the letter (a cheat key on Q); clear the flag whenever
  the machine is taken back after a load (the release may have gone to the
  OS). With the OS running (IDCMP_RAWKEY) use the message's qualifier
  (IEQUALIFIER_CONTROL, bit 3) instead: a Ctrl released while another
  window was active would leave a tracked flag stuck. Turning the letter
  into the F10 code in the key ring keeps one quit path.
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

### Real hardware vs Amiberry (A1200 with a PiStorm, 2026-11-28)

Things that worked in Amiberry and failed on the real machine:

- **OS calls may change d0, d1, a0, a1**: load an argument register
  *after* the previous call. `move.l wa_Lock,d1` before `OpenLibrary`, then
  `CurrentDir(d1)`: Amiberry's Kickstart kept d1, the real one did not;
  CurrentDir got garbage and the first file Open hung (the game sat on
  its chip RAM, never started). Worth a scan: every `jsr _LVO` whose
  argument registers were set before an earlier `jsr`.
- **Wait for the whole blit queue before giving the machine back**, not
  only the blit running: a fast CPU (PiStorm) reaches the DMA / interrupt
  off with blits still queued, which never run (screens drawn just before
  a disk read stayed uncleared).
- **Level 6 (EXTER) is shared**: if the game owns the level 6 vector (for
  CIA-B timer A), other devices may assert INT6 too (RTG drivers once the
  Workbench is up). Clearing INTREQ does not release a device's line: the
  interrupt comes back for ever, lower levels (vertical blank) starve and
  the game freezes. After serving the CIA-B, if INTREQR's EXTER is still
  set, jump to the saved system handler (`move.l old,-(sp); rts`, the
  registers restored) so it serves its device. Confirmed in Cadash
  (ptplayer's CIA-B handler, 2026-11-28): from the Workbench on the
  PiStorm the game froze on the first screen with music (no music, F10
  dead); without startup-sequence it worked. Fix: a level-6 entry that
  reads the CIA-B ICR once, hands timer A/B to the player and anything
  else to the saved system vector.
- A machine with lots of RAM takes different code paths (preloading
  everything): test that profile too (Amiberry: 32-bit 68020 + Zorro III
  RAM, PAL), and remember that `sys_free` turning DMA off also stops
  audio DMA: start Paula again when taking the machine back.
- **Psychic 5 on the PiStorm with the Workbench on RTG (2026-11-28)**: black screens and hangs at random
  moments (start, after LOADING, at the title's end, on re-entry), never in Amiberry, never without a
  startup-sequence. Several causes, found one by one with a test build that left marks in a chip block
  (AllocAbs) read after a warm reset by a small tool (`game/diag.s`, `game/p5peek.s`):
  - **Never write memory the game does not own**: a test mailbox at $3C0 reached $40F, the system's.
    Ask for a fixed block with `AllocAbs` and **clear it** (AllocAbs does not: the garbage read as
    "quit" and as input on the real machine; emulators give zeroed RAM).
  - **Turn the data cache off while the game runs** (CacheControl CopyBack | EnableD, as found back
    at the exit): the 68040.library of a PiStorm turns it on; the chipset then reads stale copper
    lists and sprites. And run on **a stack of your own** (StackSwap): from the Workbench or a shell
    the process' may be 4 KB.
  - **Level 1 is shared too**: a sound mixer on the software interrupt (SOFTINT) took the system's
    Cause() requests (a driver served at level 6 asks for one): the node stays queued and is never
    queued again, the driver hangs. At the end of the handler, if exec's SysFlags bit 13 (SINT, byte
    $124 bit 5) is set, set SOFTINT again and jump to the system's level-1 handler; when giving the
    machine back, set SOFTINT again if SINT is pending (INTREQ was cleared).
  - **Giving the machine back mid-game and taking it again**: do the full take (LoadView(0), WaitTOF,
    Supervisor for the VBR) **once** at the start; for a load keep your own (black) copper list
    running, no system view, and take it back with OwnBlitter, WaitBlit, Forbid, interrupts and
    vectors only, as Cadash does. Taking it again with the full ritual hung after the reads.
  - **Read the files before taking the machine** when they fit in memory, and do not give the
    machine back for data already in memory (copy it with only the sound's interrupts off); writes
    that need the disk (a high score table) can wait for the exit. Keep a NOCACHE tooltype /
    argument so the disk path stays tested.
  - **Test the Workbench start automatically**: a copy of the user's OS in the emulator, the game's
    project icon (default tool = the game) put once in WBStartup, the Workbench launches it as a
    double-click; the build deploys only if it starts, plays and quits back to the Workbench
    (`game/wbtest.sh`). It does not reproduce a PiStorm's cache or RTG driver: those need the
    machine and the marks above.
  - **Interrupt handlers on a fast CPU (Psychic 5, 2026-11-29)**: the game started from the
    Workbench, quit with F10, then hung at once on the second start (one vertical blank, then no more
    interrupts). A diagnostic build with three extra chip-register reads in the level-6 handler never
    hung (6 starts in a row): a timing race, invisible in Amiberry. The handlers were changed to
    ptplayer's (Cadash's) form and the hang went away: a `nop` before every `rte` (the INTREQ write
    reaches the chip before the handler returns, or the same interrupt is taken again), and the CIA-B
    ICR read **once** at level 6 (the read clears it; timer A ours, anything else passed to the
    system's handler), not read again in a loop until empty. When a bug vanishes as soon as a
    handler gets slower, suspect the handler's exit, not the code the marks point at.
- A PAL WAIT on line 255 must not be followed by `$FFDF`: the MOVEs after
  a `WAIT 255,$DF` run into line 256 (VPOS low byte 0) and the `$FFDF`
  WAIT then holds the copper to the next frame.

- **A reference captured by poking RAM can be wrong**: Cadash's shield was tested in MAME by writing the
  shield field only; the arcade's shop handler also sets another field that switches the body's back arm to
  a different sprite set (arm reaching for the shield). The port copied the poked captures, and two careful
  comparisons "proved" it matched the arcade. A save state from a real game (item bought, not poked) showed
  the difference at once. When an item or state changes graphics, read what the routine that grants it
  writes, or capture from a real play-through, before trusting a poked reference.

- **Same graphics recoloured per level = most of the disk**: Cadash stored the player sheets once per level
  in each level's palette (78 of 100 MB). Pixels were identical, only pen numbers differed: one canonical sheet
  per class plus a small per-level pen table, expanded at level load (~150-210 ms on a stock A1200, inside the
  black transition), gave byte-identical sheets and 100 -> 24 MB. Check with "compress all levels together vs
  one by one" before assuming per-level data is really different.
- **Thousands of small files in one FFS directory are slow**: every Open walks the directory hash chains
  (~25 blocks per Open with ~1900 entries). Packing the data into one file per level plus one common file,
  with an index (name, offset, size), took startup from 1901 Opens to 30 and a level change from ~70 Opens to
  1, without touching the game's name-based loading: only f_open/f_read change. Keep a fallback to loose
  files, put files read mid-game near the start of big packs (FFS Seek walks extension blocks), and keep
  writable files (high scores) outside the packs.
- **Verify "no loading screen" with counters, not with sampled screenshots**: a burst of screenshots missed a
  loading window that in fact always appeared (the cache check could never succeed). Count DOS calls or set a
  flag, then confirm with photos.

- **Taking the machine back mid-frame shows garbage for one frame (Cadash,
  2026-11-29, fixed and confirmed on the PiStorm)**: after giving the system
  back to load data, the game took over again around line 145-175, turned
  bitplane/copper DMA back on at once and only then put its black copper
  list into COP1LC, which takes effect from the next frame. For the rest of
  that frame the copper and the bitplane pointers were wherever the system
  had left them, while the CPU was already unpacking the next picture into
  the screen buffers: full-screen random pixels for one frame on the real
  machine, never visible in Amiberry (cycle-exact or fast CPU). Fix: before
  re-enabling DMA, clear the planes in BPLCON0 ($0200) and restart the copper
  at the black list with a COPJMP1 write, so the screen is black from that
  line on, before any write to the screen memory. Also: do not give the
  system back at all when nothing needs loading (a cache check that treated
  0-byte files as missing made it happen at every scene change).
- **A stray write only on the real machine (Cadash, 2026-12-01; cause found 2026-12-09, see the next point)**: on the
  PiStorm the credit screen's copper list had its colour MOVEs overwritten (80 bytes of
  `$FF`, or ~290 bytes of zeros) at every start, never in Amiberry (cycle-exact, fast CPU,
  chip pre-filled with random values), not with the system's drivers (also with no
  startup-sequence). What helped to see it:
  - **The hunk layout differs**: the OS may put a small chip hunk into a hole, so on the
    real machine `chip` was followed directly by `bufs` while Amiberry had `finchip` in
    between. A stray write then hits a different object on each machine, or nothing
    visible. Compare `buf - cop_st` (any two labels) from a dump with the listing's
    section offsets to find the neighbours.
  - **A symptom can hide behind leftover registers**: copper MOVEs that are overwritten
    simply do not happen, so the colour registers keep the previous screen's values. In
    the normal flow the previous screen used the same palette, so it only showed after a
    menu that restarted the attract. Look at the list in memory, not at the screen.
  - **A diagnostic build + a file written at the exit**: record state into a buffer
    (snapshots, the first change of a watched area found in the vblank with the
    interrupted PC, all registers, the addresses of a code label and of every section),
    write it with dos.library after giving the machine back (F10), fetch it with AmiMate
    and compare with the same run in Amiberry. Checkpoints along the start-up (compare
    the area after each step) tell when it changes.
  - **Instrumenting moves it**: each change of the diagnostic build moved the damage
    (once the D menu went black, once the demo's graphics), the sign of a timing race.
  - **Count time, not CPU loops**: `waitblit`'s watchdog (queue busy with the blitter
    idle for N x 256 loops = 2-3 frames on a 68020) lasted microseconds on the PiStorm
    and restarted the blit queue while the end-of-blit interrupt was only late. Measured
    in raster lines (VHPOSR) now. Without any watchdog the game hung on the PiStorm: the
    blitter interrupt really gets lost there. This did not remove the stray write.
  - Kept as a plaster: a pristine copy of the copper list taken at start-up, put back
    each time the screen opens. To be looked at again with an RTG version.
- **Never write COP1LC / COPJMP (or any custom pointer register) from the CPU while the
  blitter works** (Cadash, 2026-12-09, the cause of the point above). On the real A1200
  (PiStorm; probably stock too) the D pointer of the running blit can be replaced by the
  value written: the blit goes on at the copper list's address. Amiberry does not
  reproduce it (cycle-exact too). Symptoms: copper lists and hunk headers overwritten with
  pieces of graphics, a blit that "continues" from the start of a copper list (Cadash: the
  black of a plane, `$FFFF` rows 80 bytes wide with the screen's modulo, from `cop_black`
  with the 8 words left in the row; background tiles in the selection list).
  Proved with a diagnostic build: the CPU checked each blit's last word at its end, and
  every wrong blit had a COP1LC write from the vertical blank while BBUSY was set; in
  Amiberry 13% of those writes hit a running blit with no damage.
  Fix: in the vertical blank write COP1LC (and strobe COPJMP1) only when the list changes,
  and only with the blitter idle (short bounded wait, else retry at the next vblank); every
  other CPU write of COP1LC / COPJMP1 goes through a helper that disables interrupts (no
  queued blit can start), waits for BBUSY = 0, writes. Bitplane / sprite pointers only
  from copper lists. After that, 3 runs on the A1200 clean.

## 6. Tooling that paid off

- **Amiberry headless** (Xvfb, IPC socket): read / write memory, send keys,
  screenshots; a mailbox at a fixed chip address with frame counters, state
  and an input word lets a Python script drive the game frame by frame
  (`game/play.py`, `game/run.sh`). `sleep` steps for after-exit checks.
- **Amiberry is built on SDL3 now (2026-12-06, GrimSky intro)**: the
  disk audio driver ignores SDL2's `SDL_DISKAUDIOFILE` and writes
  `sdlaudio.raw` into the current directory (two parallel runs then share
  one file). Set `SDL_AUDIO_DISK_OUTPUT_FILE` (SDL3) as well, and start
  each run in its own directory (`grimsky-intro-asm/test/abrun.py`).
- **IPC `GET_COPPER_STATE`** returns COP1LC / COP2LC: with `READ_MEM` it
  dumps another program's copper list (display window, fetch, scroll), e.g.
  to match the exact screen position of a reference build.
- **Several headless Amiberry at once (2026-12-06, GrimSky intro)**: they
  raced for the same Xvfb display number and the same IPC socket name
  (`$XDG_RUNTIME_DIR/amiberry.sock`, `amiberry_1.sock`, ...). A test then
  read memory from *another* run's emulator and got garbage numbers. Give
  each run its own `XDG_RUNTIME_DIR` (a folder under the run's output) and
  let Xvfb pick the display with `-displayfd` (`grimsky-intro-asm/test/abrun.py`,
  class `Machine`).
- **A private Amiberry must not touch the user's settings (Psychic 5, 2026-12-10)**: a test that
  needs Amiberry's own settings (`amiberry.conf`: `rom_path`, `whdboot_path`...; e.g. `--autoload
  game.lha` through the WHDBooter) was given its own folders with `AMIBERRY_HOME_DIR`,
  `AMIBERRY_CONFIG_DIR` and `AMIBERRY_DATA_DIR`. Amiberry 8.5 took that `amiberry.conf` for an old
  file to migrate: it moved it into the user's `~/.config/amiberry` (a "Legacy Migration Backups"
  folder) and saved the user's `amiberry.conf` again. Isolate the whole run instead: `HOME`,
  `XDG_CONFIG_HOME`, `XDG_DATA_HOME`, `XDG_STATE_HOME` all under the test's folder, the settings in
  `$HOME/.config/amiberry/amiberry.conf`; and check the user's `~/.config/amiberry` and
  `~/.local/share/amiberry` are unchanged at the end (a hash before and after; Psychic 5
  `whdload/lhatest.sh`). Back up the user's file before the first try of anything new. The
  `--config file.uae` runs (`game/run.sh`) never wrote there.
- **Amiberry's WHDBooter, the model for THEA500 Mini / THEA1200 (Psychic 5, 2026-12-10)**: from
  its source (`amiberry_whdbooter.cpp`): an archive not in `whdload_db` gets the A1200 (68020,
  8 MB fast) if its file name contains "AGA" or "CD32" (case-sensitive), else from the slave's
  flags (`ReqAGA`, `Req68020`); without the A600 Kickstart in the ROM folder everything gets the
  A1200. The slave is found anywhere in the archive. WHDLoad must be the file `WHDLoad` in the
  WHDBooter's folder (it is not in `boot-data.zip`), the Kickstart given with `-r`. A slave
  without `ReqAGA` (so that it also runs on ECS) should ship as `Name_AGA.lha`. Stored LHA
  (`-lh0-`, level 2 headers) is enough and easy to write (Psychic 5 `make_game.py` lha_store);
  `7z t` checks it.
- **CIA TOD as a profiler** (the CIA-B counter counts HSYNC = raster lines):
  read high, middle, low byte, and repeat until two reads agree. A single
  read was sometimes 256 off (the middle byte taken across a carry), which
  showed up as a "negative" time.
- **Measure decode cost per frame, not in total**:
  - The first decoder (a 68000 at 7 MHz, Rice-coded 8-bit audio) refilled
    a 512-byte buffer in one go: up to 399 raster lines, more than a whole
    frame.
  - The new design decodes a fixed slice each frame (256 samples) into a
    pending buffer, with a block-wise inner loop: 77 lines on average, 179
    at most (about 0.3 to 0.7 lines a sample). That fits even a 262-line
    NTSC frame.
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

### Where things are (FamiOS SDK, toolchains, kits)

- **The latest FamiOS SDK** is always on the PC 192.168.1.10 in
  `~/.local/share/AmiMate/Dev/FamiOS_SDK` (its `VERSION` file gives the
  build, e.g. `2026-12-01.1640`); a toolchain folder sits beside it
  (`~/.local/share/AmiMate/Dev/toolchain`). The author (Fabrizio Radica)
  updates it with FamiOS; copy it locally before use (`rsync -a
  griffon@192.168.1.10:.local/share/AmiMate/Dev/FamiOS_SDK/ ...`).
  Local copies on the development PC: `/home/griffon/Claude/famios-sdk/`
  (`sdk/` = 2026-11-28, `sdk-2026-12-01/` = 2026-12-01.1640). Older zips
  were also put on the share (`AmigaShare/FamiOS_SDK-*.zip`). The SDK's
  own CLAUDE.md / AGENTS.md are third-party docs.
- **Bartman m68k-amiga-elf GCC 15.1** (for FamiOS C code):
  `/home/griffon/Claude/tools/bartman/toolchain` (from vscode-amiga-debug
  1.8.2 .vsix).
- **VideoCore.card work** (vblank interrupt, our 2.0 build installed on the
  user's A1200): since 10-12-2026 its own project **VideoCorePi3** on .10,
  `/mnt/SSD_1Tb/Claude/VideoCorePi3` (full history; branch `vblank` = the
  A1200 build, `pi3` = Pi 3 support + HDMI audio for the Pi 3; references in
  its `ref/`). The old folder `/home/griffon/Claude/emu68-vc4-vblank` (+
  `/home/griffon/Claude/emu68-src`) stays on .11 as a copy; a copy of both on the share in
  `AmigaShare/VideoCore-2.0-vblank/`; the original 1.5 backed up on the
  Amiga in `Dati:VC-backup-15`.
- **AHI**: AHI 6.6 + emu68hdmi.audio installed on the A1200 (backup of the
  old AHI 4.18 in `Dati:AHI-backup-418`); AHI kits for the emulator in the
  Psychic 5 repo's `build/ahi`.

### Driving the user's real Amiga with AmiMate (A1200 PiStorm, from 2026-11-30)

The user's A1200 (PiStorm/Emu68, network stack, FamiOS) runs the **AmiMate
agent** (port 7711). The Amiga's address is **dynamic** (DHCP: .67 one day, .58
another): never hard-code it, read it each time from the AmiMate config on the PC,
`~/.config/AmiMate/config.json` `["amigas"][0]["host"]`. The AmiMate application and
its Python client are on the PC, whose address is fixed (192.168.1.10). The client
lives inside the AmiMate AppImage on that PC: extract it once
(`~/AppImages/amimate.appimage --appimage-extract`, e.g. into
`/tmp/amx_list`), then use its own Python
(`/tmp/amx_list/squashfs-root/usr/python/bin/python3 -E script.py`) with
`sys.path.insert(0, ".../squashfs-root/usr/share/amimate/server")`,
`import amimate_client as c`, `am = c.Amiga(host, token, timeout=...)`;
host and token from `~/.config/AmiMate/config.json` `["amigas"][0]` on .10.
**Never print the token.** Calls: `.info()`, `.shell(cmd)` -> (rc, output)
(several commands separated by newlines in one call), `.read_file`,
`.write_file`, `.list_dir`, `.key(raw)` (press; `raw|0x80` release),
`.click(x, y)`, `.screenshot()` -> PNG bytes. One client at a time: open,
do the work, `.close()`; retry the connection a few times (it may answer
"busy" or be rebooting).

- **Scripts, not one-liners**: the remote shell on .10 is fish; write the
  Python script locally, `scp` it to .10, run it with `ssh .10 'bash -c
  "..."'`. Copy screenshots back with `scp` and look at them.
- **Transferring files**: put them on the shared drive first
  (`/mnt/Giochi/AmigaShare/<folder>` on .10, `scp` / `rsync` without
  `--delete`; the Amiga sees it as `PC:`), then copy them onto an Amiga
  partition with an AmiMate shell command, e.g. `MakeDir Dati:X` and
  `Copy PC:X/#? Dati:X ALL CLONE QUIET`, and check with `List`. The user
  asked to keep test folders on **Dati:** (loading ~10 MB from `PC:` over
  the network took ~25 s, from Dati: < 8 s). An executable copied this way
  once said "file not executable" (HDMIDiag) even with `rwed` set: if that
  happens, compare checksums before blaming the program.
- **Before deleting or replacing** anything on the Amiga: `List` it first,
  save user files (high scores `p5hi`, options) aside and put them back
  (`Copy ... CLONE`); back up system files (e.g. DEVS:ahi.device, DEVS:AHI,
  DEVS:AudioModes, ENVARC:Sys/ahi.prefs into `Dati:AHI-backup-418`) before
  installing anything, and tell the user how to roll back.
- **Launching a test**: `CD <folder>` then `Run >NIL: prog ARGS` in one
  shell call, wait, screenshot, send keys (raw codes: digits 1-9 = $01-$09,
  `5` = $05 coin, `1` = $01 start, F10 = $59), screenshot again. Read the
  program's own log file (`Type <folder>/p5.log`) for what happened inside:
  a `-DDIAG` build that appends one line per OS call localises hangs.
- **Scope**: the user allowed AmiMate on the real machine for the RTG
  version's tests (the OS stays alive). Native AGA/ECS builds take the
  machine over: the agent freezes while they run. Never reboot or install
  without the user's go; read-only checks (`Version`, `List`, `Avail`) are
  fine.

## 7. vasm / 68020 pitfalls hit

- `divu.w` with a dirty upper word in the dividend: always `moveq #0` /
  `and.l #$ffff` first (several bugs: wrong blit heights, a spin that never
  turned).
- The same with `lsl.w` / `or.w` / `move.w` building an offset that is
  then added as a long (`add.l d0,a1`, `(a0,d0.l)`): the upper word is
  whatever was there. Psychic 5 RTG (`gamertg/rtgdraw.s` txt_draw,
  2026-11-30): the glyph offset made with word ops kept the caller's upper
  word of d0 until the first cell of the call reset it, so only the
  **first text cell drawn each frame** read a wrong glyph (a black square
  in front of START!, the bonus icon's first quarter garbage on the user's
  A1200). It came and went with whatever the caller left in d0, so it
  looked like a new bug after unrelated changes; it was there since the
  first commit. `moveq #0` before the word ops (or `and.l`).
- No memory-to-memory `sub`/`add`/`cmp`: go through a register.
- `moveq #n` with n > 127 is only a **warning** in vasm ("using signed
  operand as unsigned: 167 (valid: -128..127), -89 to fix") and assembles
  the negative value: as a `dbf` count it loops 65449 times and writes
  far past the buffer (Psychic 5 RTG, a 4x copy loop: `moveq
  #RTGW*12/16-1,d0`; caught by the copy self-test crashing). Use `move.w`
  for loop counts computed from equates, and never filter a build's
  output so that its warnings are hidden.
- `bsr.s` / `bra.s` out of range after code grows: use the long forms.
- A global label in the middle of a routine ends the scope of its local
  `.labels`: add a flag test at the top instead of a second entry point.
- A cursor that moves between fixed places (a menu arrow that also
  blinks): erase the **old** place before storing the new choice, or
  simply erase every place it can be, as the arcade does each frame.
  Psychic 5 CONTINUE ? (all four versions, 2026-12-01): the erase used the
  choice already updated, so a move while the arrow was shown left a
  second arrow (one per colour) until the end of the screen; a move while
  it blinked off was fine, so it showed up only sometimes, and more often
  where the frame timing differed (RTG). The arcade (39BD, 3B6F) clears
  the whole column of both places every frame, then draws the arrow.
- Clobbered registers after a helper call (a `bsr` that sets d0) silently
  aborted a sequence; reload loop variables after calls.
- `pkill -f PATTERN` matches the shell running it: use exact PIDs.
- **`move.l $dff004` (VPOSR + VHPOSR) is two word reads**: from line 255 to
  256 it can return V8 = 0 with V7-0 = 0, a false line 0 (GrimSky intro,
  2026-12-06: a beam wait that treated "line went down" as a new frame
  returned twice per frame and the intro ran at double speed). Read twice
  until both agree before comparing lines.

## 8. More lessons from the Cadash port (A1200 AGA, 7 planes, NTSC 60 Hz)

Code cited is in the Cadash repository (`vibedash-code`, branch `lavoro-t230`, folder `amiga/proto/`); the
measurements and the history are in its `docs/LIVELLO5.md`.

- **A one-vblank glitch is invisible to one screenshot per logic step**: pausing the emulator after each frame
  counter change and shooting showed clean frames, while the user saw a corrupted frame at every door. Take
  screenshots as fast as the IPC allows **without pausing** (about 115 per second in Amiberry, more than the
  60 vblanks) and score each distinct image against its neighbours (best vertical shift) to find the outlier.
- **Too many copper MOVEs on one line**: with 7 planes fetching, about 34 MOVEs (sprite pointers + HUD colours)
  placed from mid-line did not finish before the next line, so the 14 MOVEs of the ring wrap that followed
  landed past the line's start and the upper planes stayed shifted down to the bottom of the screen for that
  frame. It happened only when the buffer's vertical wrap fell on the HUD line (one camera height). Spread
  events that may coincide over two lines (colours one line earlier). `bg16.s` `hs_cop`.
- **Copper list switch racing the vertical blank**: write the "list to show" variable **before** COP1LC (a
  VERTB between the two put the old list back), and after the switch check the beam line: if VERTB already
  passed, either restart the copper (COPJMP1) while still above the display window, or wait for the next
  frame and repeat a clean one. Otherwise the double buffer hands the still-displayed buffer to the next
  frame's drawing and objects show half-redrawn for one vblank. `proto.s` `cop_switch`, `-DSWLATEOLD`.
- **Waiting for an exact beam line misses it** when an interrupt longer than a line runs there (a music
  timer starting a note and copying sample data took 8-24 lines on ~10% of frames): the loop finished in time
  but waited a whole extra frame. More than half the "lost" frames of normal levels were these. Accept the
  switch until a few lines into the next frame, or keep long work out of interrupts. `-DLATESW` (prototype).
- **Long work inside a high-priority interrupt also stalls the blit queue** run by the blitter-finished
  interrupt (level 3 below the level-6 CIA music): copying samples in the CIA interrupt froze the blitter.
- **Own the blitter** (OwnBlitter + WaitBlit) every time the game takes the machine back after giving it to
  the system (loads), and DisownBlitter after Permit: the documented way, costs nothing. In Cadash it was
  **not** the cause of the Workbench crash it was first blamed for (next item).
- **Started from the Workbench icon, CurrentDir to `sm_ArgList[0].wa_Lock` before opening any file** (section 5
  says it; Cadash forgot it). Without it the process' current directory is not the icon's: every relative
  `Open`/`Lock` failed (66 of 66 files, IoErr 205) and the game went on without data: black screen after the
  loading message, a main loop at one turn a second, random writes and Software Failures with changing codes
  (`8000 0003`, `80F8 1682`) and reboots, on a real A1200, on a PiStorm with 1.7 GB and in Amiberry; from a Shell
  everything worked. Misleading clues on the way: a smaller memory reserve for the file cache seemed to cause
  the crash (it only moved the memory layout), and a home-made WBStartup launcher did not show the bug because
  CreateNewProc copies the launcher's current directory. **Test Workbench starts with a real Workbench** (an
  emulated Workbench disk, the icon double-clicked with the emulator's relative mouse moves). Also check that the
  game fails cleanly (message and exit) when its data directory is missing, instead of running without data.
- **Leave the system some fast RAM when a file cache takes "all the free memory"**: Cadash keeps 512 KB free for
  a Workbench that is running (256 KB was enough in tests, kept as margin).
- **A time base built as `(vblank_count & 255) * lines + beam_line`** jumps back every 256 frames: 16-bit
  differences then looked like a 780-line frame and switched the game to half rate every 4.3 s. Make the
  counter continuous (e.g. `line*k + vb_count*lines*k`, wrapping only at 16 bits).
- **A half-rate wait that never waited**: "wait until vb_count differs from the value saved at the switch" does
  nothing if the switch (and the save) happens at a line just before the VERTB: the count is already past when
  the next loop ends. Check with a per-frame histogram that the mode really changes frame times.
- **A home-made WBStartup launcher is not a Workbench start**: LoadSeg + CreateNewProc + PutMsg of a WBStartup
  tests the message handling and the exit, but the new process inherits the launcher's current directory and
  hides directory bugs (see above). Use it only as a quick check; the real test is a Workbench disk in the
  emulator and a double-click on the icon.
- **Keep the display off until the first real frame** at start-up (bitplane and sprite DMA off until the
  title screen enables them): otherwise one or two frames show whatever the first draw left in the buffers.
- **"LOADING" only when a file really comes from disk**: check the file cache for every file the load will
  read before opening the message; with everything in fast RAM (PiStorm) the passage stays plain black.
- **Spread margin tiles by blitter load**: estimate the frame's blit load from the objects to restore and draw
  and, above a threshold, draw the off-screen margin tiles in the next frame (the visible ones always now).
- **Large-memory Amiga accelerators (PiStorm)** are worth emulating with a fast CPU and a large Z3 fast area
  for tests; cache files in fast RAM sized by AvailMem and free the caches at exit.
- **Error exits free memory exactly like the normal exit.** A port usually has several ways out before the
  game runs (data missing, bad data, not enough memory, screen not opened); each tends to get its own cleanup,
  written once and never updated, so memory added later to the start-up leaks on every failed launch. Watch
  for allocations made *implicitly* (a cache or pack filled at the first file open, a buffer allocated on first
  use): they happen earlier than they look. Keep one release routine for all exits, each part safe to call
  when nothing was allocated.
- **Test for leaks with repeated launches, not one**: a Shell script that launches the game several times in a
  row with `Avail` before and after each (`FailAt 21` so it goes on after RC 20), both for normal quits and
  for every failure that can be provoked (data removed, fast RAM taken by a test hog). Free RAM must stay the
  same from the second launch on. A drop after the first launch only is not a leak: libraries and devices
  loaded from disk stay resident until expunged.
- **A memory check at start must allow for a restart in the same process** (a restart key that re-runs start-up
  without leaving): the second start sees less free RAM than the first, by the libraries the first run left
  resident, so a machine that just passed the check fails it on restart. Lower the threshold on a restart by
  that amount. A test that wastes RAM to sit exactly at the limit must waste it only on the first start.
- **Measure the arcade's camera, don't derive it from the screen layout** (Psychic 5, 2026-11-30): log the
  scroll registers and the player's sprite every frame of the attract demo in MAME and compare them frame by
  frame with the port's camera (an extra column in the demo log). Three things a "follow the player" camera
  gets wrong: (1) the **limits** (the arcade may stop short of the map's end, or show a few wrapped lines
  of the map ring at the top); (2) the **dead zone in the arcade's screen rows** (a port with a smaller or
  panelled window must keep the player on the same arcade row, not centred in its own window); (3) the
  arcade's dead zone is often **incremental**: the room is computed from the position *before* the move,
  on 8 bits, so a player outside the zone (after a life's start) moves freely until he crosses its edge
  from inside; a position-based follow snaps the camera instead. And the **camera at a life's start**
  usually comes from a per-checkpoint ROM table (scroll + the player's screen position), not from the
  player: copy the table. In Psychic 5 none of this changed the player's regression logs (the camera fed
  no tested logic), so the evidence was the camera trace against MAME.

## 9. An RTG version (graphics card, the OS kept running; Psychic 5 `gamertg/`, 2026-11-30)

A fourth build for PiStorm / Vampire / 040-060 with a Zorro card: no copper,
blitter, bitplanes or hardware sprites, the system never taken over. Code:
`gamertg/rtg.s` (system side), `rtgdraw.s` / `rtgscr.s` (CPU renderer).

- **Boundary**: the game logic only writes its own state (object records,
  camera, text buffer, map cells, tint state); everything that wrote
  chip registers or the blit queue is replaced by a CPU renderer with the
  same entry points. The 4 exact regression logs stayed identical, so the
  logic was untouched. Worth designing every port's display side that way.
- **Renderer**: a chunky RGB565 frame in fast RAM; the background as a ring
  of 8-bit palette indices expanded each frame through a 256-entry LUT
  (tints, blackout, grey, colour cycling = LUT recomputes, background only
  as the arcade); sprites as 8-bit pen images, blended pens done as real
  saturated add / subtract on the frame pixel; the LUT in the card's own
  format so the present is a plain copy (`LockBitMapTagList`).
- **Screen**: cybergraphics.library 40 (Picasso96 and CyberGraphX both);
  `BestCModeIDTagList` for 1x; for 2x walk `NextDisplayInfo` +
  `IsCyberModeID` and take the smallest 16-bit mode that holds the doubled
  frame (the real PiStorm offered 480x512, the emulator 640x512).
  Double buffer with `AllocScreenBuffer` / `ChangeScreenBuffer`; never free
  a buffer while it is shown (guru 81000005).
- **Window on the Workbench**: a friend bitmap of the Workbench screen
  (`AllocBitMap` with BMF_MINPLANES: on the card, the Workbench's format)
  written with LockBitMap, then `BltBitMapRastPort` into the window: the
  layers clip it, so a moved or covered window is safe. Pixel formats other
  than the frame's: two 256-entry tables (high byte, low byte) ORed, exact
  because each output bit comes from one input bit. Worked on the real
  A1200 with a 1920x1080 24-bit Workbench.
- **Pacing**: timer.device `UNIT_WAITECLOCK` with deadlines in E-clock
  ticks (UNIT_WAITUNTIL / VBLANK answer only at the vertical blank); 60 Hz
  regardless of the monitor. `divu.l` of a 64-bit E-clock overflowed: use
  `divul.l` / keep differences 32-bit.
- **The second fire button with the OS running**: nobody writes POTGO for
  you, and POTGOR then reads pin 9 as pressed on the real A1200 (in Amiberry
  it read released): the PUSH START screen waited for "all buttons up" and
  never accepted START. Take the bits with potgo.resource (`AllocPotBits`
  $C000 for port 2, `WritePotgo` to pull them up, `FreePotBits` at exit);
  if someone else owns them, do not read the button. (Fix written
  2026-11-30, to confirm on the machine.)
- **Sound the OS way**: Paula channels from audio.device, the CIA-B timer
  with ciab.resource `AddICRVector`, `CacheClearE` over the chip rings once
  a frame. A mixer requested with `Cause()` hung the emulated system right
  after start (cause not found); mixing inside the CIA handler worked.
- **WBStartup and a game that keeps the OS**: a launcher left running in
  WBStartup makes the Workbench show "has not yet returned" on the next
  start; tests start the launcher from a script instead. The same
  requester comes up a few seconds after the boot over a launcher whose
  menu is a window on the Workbench (GadTools), and as the active window it
  takes the keys: such a launcher is tested from a script too (Psychic 5
  `launcher/disttest.sh` `wbrun`).
- **Finding a window from the host**: exec's LibList (ExecBase+378) ->
  intuition.library, `ib_FirstScreen` (+60) -> screens (`sc_FirstWindow`
  +4) -> windows (`wd_Title` +32, `wd_FirstGadget` +62; a gadget's Flags
  +12, $0100 GFLG_DISABLED): a test sees a menu window and its disabled
  gadgets through the emulator's memory reads, no screenshots to parse.
- **Driving the real machine from the PC** (AmiMate agent on the Amiga,
  Python client on the PC): shell, keys (raw codes: the digit keys are
  $01-$0A, `5` is $05), screenshots, files on a shared drive. A start log
  written with dos.library beside the program (`DLOG` lines: each OS call's
  result, the first frames) localises a hang after a reboot. Loading ~10 MB
  from the network share took ~25 s: time the loading screen accordingly,
  or test from a local disk.
- **Stale mailbox between runs**: a host-visible mailbox survives a quit;
  read a new run's fields only after its frame counter has restarted.

### 9b. RTG: more details (setup, measures, real hardware, open work)

**Decisions** (with the user, 30-11-2026): machines PiStorm (Emu68),
Vampire, 040/060 with a Zorro card; 16-bit colour (all arcade colours, real
blends); scale 1x/2x/3x; own screen or a Workbench window; logic always at
60 with the NTSC tables, paced by timer.device; the arcade's 224x256 screen;
sound on Paula the OS way (AHI later); separate folder; no WHDLoad.

**Emulated test machine** (`gamertg/run.sh wb`): A1200 AGA with a 68040 +
FPU + MMU at max speed (not cycle-exact, no JIT), 64 MB Zorro III, uaegfx
Zorro III card 16 MB, PAL; a copy of the user's AmigaOS 3.2 disk with
Picasso96 2.0 (Aminet, freely distributable shareware: the author asks
$20) and MMULib 47.12 installed by a one-off "setup boot" (a
startup-sequence that copies the files, then a marker file). uaegfx modes:
320x200 ... 1280x1024, each 8-bit, 16-bit RGB16PC and 32-bit RGBA32 (no
15-bit or packed 24-bit). The Workbench screen mode for window tests is set
by writing `ENVARC:Sys/screenmode.prefs` in a setup boot. Amiberry's IPC
screenshot captures the card's output.

**Real machine** (the user's A1200: PiStorm/Emu68, FamiOS, Workbench RTG
1920x1080 32-bit BGRA, format 12): 1x own screen = 320x256 16-bit; 2x own
screen = **480x512** (not 640x512 as in the emulator: pick modes by
walking the list, never assume a size); 2x and 3x windows (448x512,
672x768) on the 1920x1080 Workbench; sound OK. Loading ~10 MB from the
PC: network share took ~25 s, from a local disk < 8 s: test from a local
drive. The first launch once left the machine unreachable (cause unknown,
never again with the same code): keep a start log in test builds.

**Start log** (`-DDIAG`, `DLOG "name",value` macro): one line per OS call
(OpenLibrary, BestCModeID, GetCyberIDAttr, OpenScreen/Window,
AllocScreenBuffer, OpenDevice, the window path's pubscr / format / depth /
friend bitmap, the chosen scale and mode) and the first frames' lock /
unlock / change, appended with dos.library to `p5.log` beside the program:
readable from the share after a hang and a reboot.

**Costs** (emulated 040 at max speed: relative only): CPU draw of the
whole frame 2.3-2.9 ms in every mode (background LUT expansion + sprites +
text); copy to the card 1.7-1.9 ms 1x, 3.3-3.8 ms 2x, 5.6-6.4 ms 3x on a
16-bit screen; window on a 32-bit Workbench 3.8-4.3 / 5.4-6.2 / 9.5-11 ms
(longest frame 17-22 ms at 3x: over budget). Bandwidth arithmetic for real
cards: Zorro III ~10-15 MB/s; 1x 16-bit at 60 fps = 6.9 MB/s (fits), 2x =
27 MB/s (no), 3x 32-bit window = ~120 MB/s (no): slow machines need 1x or
a 30 fps present; PiStorm and Vampire do 2x/3x.

**Tearing** (seen by the user in the 3x window on the PiStorm): the
present was paced by timer.device, not by the display, and a window has
no page flip, so the copy sometimes lands while the monitor scans that
area. Plan: measure the display refresh at start (WaitBOVP timed with the
E-clock); near 60 Hz pace on the vertical blank and copy right after it;
copy only changed rows in a window; present at 30 fps when the copy does
not fit (logic stays 60). The own screen flips with ChangeScreenBuffer.

**Copy paths** (`rtg_copy`, a jump table format x 3 + scale): RGB16 1x a
plain copy; 2x each source pair a:b written as longs a:a, b:b on two rows;
3x three longs from registers into three rows (card memory never read
back); RGB16PC the same with bytes swapped; other formats through two
256-entry tables (high and low byte of the RGB565 pixel give their part of
the card pixel, ORed: exact since each output bit comes from one input
bit); packed 24-bit 3x builds the tripled row in fast RAM then copies it
three times. Checked by a self-test build (`-DCOPYTEST`): every 2x/3x pixel
equal to its 1x source for RGB16, RGB16PC, RGB15, ARGB32, RGB24.

**Window details**: LockPubScreen(default); refuse (requester, then the
own screen) if the Workbench bitmap is not a CGX bitmap, is LUT8 or depth
< 15; window centred, drag/depth/close gadgets, simple refresh +
NoCareRefresh, RAWKEY + CLOSEWINDOW; the close gadget pushes F10 into the
key ring; scale 3 -> 2 -> 1 until the window fits the screen; WaitBlit
before freeing the friend bitmap.

**Things only the real machine showed**: POTGOR pin 9 reads "pressed"
with the OS running (potgo.resource fix, see above); the 2x mode size;
tearing in a window. Things only the emulator showed: Cause() mixer hang.

**Layout facts for an arcade-accurate RTG screen**: frame row R is the
arcade's screen row R and shows view line `camy - 24 + R`, so drawing all
256 rows with the same camera matches the arcade; the AGA-style opaque
HUD bands are not needed: draw background and sprites over 0-255 (ring
filled from `(camy-24)>>4`, 17 slots, rows wrapped mod 64 at the map's
limits as the arcade shows), the HUD composed every frame with its
"nothing" index transparent. Keep the logic's window (216) so the
regression logs stay identical; arcade differences found on the way (dead
zone 12 lines higher, fireball removal and a generator sound tested on the
216 window, the end ball's target, the demon's base 8 off) were logic
changes for later (the camera ones done afterwards in all four versions:
see "Measure the arcade's camera" in section 8).

**Launcher**: RTG offered only when cybergraphics.library 40 opens and a
`NextDisplayInfo` mode accepted by `IsCyberModeID` has RGB16/RGB16PC (what
the own screen needs), on AGA and on ECS machines with a card; SCALE /
WINDOW passed as arguments; the menu moved to a Workbench window with
GadTools cycle gadgets (so RTG users don't swap to a native screen just
to choose).

**Display sync for the present (step B, 2026-11-30; Psychic 5
`gamertg/rtg.s` rtg_vmeasure / rtg_tick / rtg_vwait / rtg_show /
rtg_dirty / rtg_adapt)**:
- Measure, never assume: at start time 8 `WaitBOVP` on the ViewPort
  actually shown (the own screen's; `window->WScreen->ViewPort` for a
  window) with the E-clock. On uaegfx + Picasso96 2.0 it returned at once
  (8 calls in 0-1 E-clock ticks) and `ChangeScreenBuffer` flipped at once
  (the "safe" message after 0.3 ms): the emulator gives no blank for a
  card screen. Only a result of 58-62 Hz switches to blank pacing;
  anything else (50 Hz native beam, 75/120 Hz, instant return) keeps the
  timer. An option (`NOVSYNC`) never calls `WaitBOVP` at all, in case it
  misbehaves on some driver.
- Logic stays at 60/s on the E-clock grid; the blank only places the
  present. A blank earlier than 3/4 frame before the deadline waits for
  the next (frame shown twice); a frame entered half a frame late or more
  runs the logic only (no draw, no copy). Different margins matter: with
  1/2 and 1/2 a 60.2 Hz display flip-flopped (19 repeats + 17 skips in
  1065 frames instead of ~4), because after a repeat a long frame's work
  pushed the next one over the late threshold. With the asymmetric
  margins each event moves the phase by a whole period, never back.
- Present right after the blank, the costly work before it: write the
  window's friend bitmap (CPU, over the bus) at the end of the frame,
  and do only the `BltBitMapRastPort` (card-internal) right after the
  blank. One frame more latency, no tear.
- Skipping a draw is only safe if the renderer has no side effects the
  logic reads: here a fireball image counter was advanced in the draw
  routine and read by the logic, and the changed-cells queue (40 entries)
  holds one frame: the skip path does both. The 4 exact regression logs
  stayed identical with forced skips (`-DFAKEVBL=5994`).
- A window only needs the changed rows: compare the frame with a copy of
  the last one written, row by row (`cmpm.l` / `dbne`), write the runs of
  changed rows, blit the band. In the emulator 3x on a 32-bit Workbench
  10.7 -> 3.8 ms a frame (few rows changing), 2x 6.2 -> 2.5. Without
  `WA_NoCareRefresh`: on IDCMP_REFRESHWINDOW `BeginRefresh`/`EndRefresh`
  and on IDCMP_CHANGEWINDOW a full blit, else a damaged static window
  stays damaged.
- Adaptive half rate: the work of each frame measured from the tick's
  return to its next call (input, draw, copy, logic); over 90% of 32
  frames (a skipped-late frame counted as a full frame) -> draw every
  second frame; back under 75% over 16 drawn frames. Tested with a
  build option that adds 14 ms per copy for a range of frames: on and off
  in both pacings, logic frames = 1/60 s deadlines.
- Simulate what the emulator lacks: `-DFAKEVBL=n` replaces `WaitBOVP`
  with timer waits on an n/100 Hz grid, so the pacing logic (repeats,
  skips, deferred flips) is tested on 59.94 and 60.2 Hz displays.

**The full arcade frame, HUD overlaid (step C, 2026-11-30; Psychic 5
`gamertg/scroll.s` emit_tiles / vslot, `rtgdraw.s` rtg_bg / rtg_spr /
rtg_hud)**:
- Drawing all 256 rows with the logic's own camera needs one more ring
  slot's worth of rows only if the ring was sized for the window plus a
  prefetch row: 17 slots of 16 lines hold exactly the 256 + 15 lines a
  frame can touch. Rows outside the map (r < 0 or > 63) are drawn from
  r & 63 and kept in the slot table *with their sign*, so a wrapped row
  and its original never pass for each other; "empty" must then be a value
  no row can take ($8000, not -1). Changed cells are written to the
  wrapped copies too (row - 64, row + 64).
- A transparent HUD over a moving frame is composed every frame: list its
  opaque runs once when it changes (offset, length, colours already in the
  frame's format), then each frame only copy those pixels. Measured
  (emulated 040, 8 scenes): draw 2.2-2.5 ms before, 2.9-3.3 with the HUD
  composed byte by byte (4 bytes of "nothing" skipped at a time, each
  pixel through the LUT), 2.7-3.0 with the run list (40 more background
  rows included).
- Screens that used to rely on the opaque bands for their black (bonus,
  selection, name entry, PUSH START) must black those rows themselves.
- Compare with MAME without timing alignment: for each port screenshot
  search all MAME snapshots (every 2 frames) and shifts (dx, dy) for the
  best match of the game rows, then score the band rows with that shift,
  excluding both HUDs (Psychic 5 `build/rtg-shots/stepC/cmpsearch.py`).
  Where a snapshot with the same camera exists: game rows 93-100 %, the
  background under the HUD 91-99 % equal at 4 bits a channel.
- What the bands had hidden: the port's camera clamp (kept from the AGA
  216-line window) stops 16 lines lower than the arcade's at the map's
  bottom, so the frame's last 16 rows show the map's first row wrapped
  where the arcade shows its last row. A logic change (camera clamp, with
  the dead zone), left for later: the regression logs depend on it.

**Sound through AHI (step E, 2026-11-30; Psychic 5 `gamertg/ahi.s`, the
user asked for at least 22 kHz, 44.1 kHz where the AHI output allows)**:
- Open `ahi.device` with unit `AHI_NO_UNIT` (255) and an `AHIRequest`
  (80 bytes, `ahir_Version` 4 at +48): `io_Device` is the library base for
  the low-level calls. `AHI_GetAudioAttrsA(AHI_DEFAULT_ID, NULL, ...)`
  gives the user's mode (the prefs' "music unit") and its
  `AHIDB_MaxMixFreq`; after `AHI_AllocAudioA` ask the real rate with
  `AHIC_MixFreq_Query` (paula.audio gave 22030 for 22050) and render at
  exactly that rate.
- Streaming your own mix: one channel, two `AHIST_DYNAMICSAMPLE`
  `AHIST_S16S` sounds (~23 ms each), played at `AHI_MIXFREQ` (no
  resampling by AHI), `AHIA_SoundFunc` called when one starts: fill the
  other right there and queue it with `AHI_SetSound` without
  `AHISF_IMM`. Filling inside the hook is race-free (the other sound has
  ended and is not read until this one does) and needs no task; the hook
  may run in an interrupt, so save d2-d7/a2-a6 and use no OS calls but
  AHI's Set* and timer's `ReadEClock`. `AHIA_AntiClickSamples, 0` (V6).
- Count the music's tick in output samples (16.16: rate x tick-period /
  clock), not with `AHIA_PlayerFunc`: AHI calls the player once per pass
  of an integer number of samples, so its rate is rounded; the sample
  count keeps the tick on the output's crystal, exact, no drift.
- Main code that resets the mixer state must pause the hook: a flag the
  hook checks (it outputs silence) plus a "busy" flag it sets while
  filling; wait on busy with dos `Delay(1)` (the hook may be in AHI's
  own task of lower priority), never a bare spin.
- Mix in 32-bit sums from a sample x volume table of longs (one 1 KB row
  per voice per piece stays in a 68040's data cache): no byte sums, no
  per-tune shifts, nothing wraps; measure peaks over every tune and
  effect offline to set a master gain (here x 2, worst 26700 of 32767).
- 4x oversampled samples read by the integer position: ~20 dB SNR
  against an ideal resampler (fine behind Paula's 11 kHz and filter,
  audible at 44.1 kHz); linear interpolation ~35 dB for one `muls.w` a
  sample (t0 + ((t1 - t0) x (frac >> 1) >> 15), exact in Python too). At
  the loop end the "next" sample is the loop start (or silence): reading
  the byte after the sample buzzes on short loops. Square waves: rebuild
  the band-limited cycles for the new Nyquist (512 bytes, up to the 127th
  harmonic).
- Choose the rate by timing the worst case at start (here 13 voices for
  1/50 s at 44.1 kHz, with and without interpolation, best of 3 under
  Forbid, E-clock): first of 44.1 interpolated, 44.1 plain, 22.05
  interpolated, 22.05 plain within 10 % of the time. Emulated 040 at max
  speed: 1.28 / 0.83 ms (6.4 / 4.2 %); in game 4-6 % at 44.1, 3 % at 22.
- A failing AHI driver may open a requester itself (toccata.audio without
  toccata.library: "Cannot open toccata.library v12") and the program
  waits in `AHI_AllocAudioA` until the user clicks; without the board it
  just fails. Fall back to the Paula path on any failure, with a log line.
- An optional output path costs nothing when it is off only if its tables
  are not in the executable: a hunk file's BSS and incbin data are
  allocated at load whatever path runs (here 132 KB of volume table in BSS
  and 32 KB of square cycles incbin'd: 164 KB of fast RAM on a Paula
  player). Allocate them (`AllocVec`, MEMF_ANY: fast first) and read
  their data from a file next to the game (dos.library) only when that
  path is chosen, before the start-up bench that needs them; a failed
  allocation or a missing / short file refuses the path (log line, the
  other path), and the close frees the block after the hook is stopped.
- Bit-exact checking with effects and restarts: log every command with its
  tick from the last reset (and which queue it went to: a 00 sent to both
  queues must stop only that queue's part in the replay), write the
  capture to a file on the game's drive (a host folder: far faster than
  reading emulator memory 4 bytes at a time), replay in Python. It found a
  real difference: a voice re-created by a new tune kept the old step and
  moved on while keyed with no period yet.
- Emulator test setup: AHI 6.0 from Aminet (`driver/audio/m68k-amigaos-
  ahiusr.lha` for ahi.device, `-ahidrv.lha` for paula.audio and
  toccata.audio, public domain) plus `util/libs/toclib12.lha`
  (toccata.library 12, needed by toccata.audio); Amiberry 8.5 emulates a
  Toccata with `toccata=true` in the config (48 kHz top in AHI's
  database) and paula.audio works (14-bit stereo++ tops at 27429 Hz on a
  15 kHz display). The prefs (`ENVARC:Sys/ahi.prefs`): IFF FORM PREF,
  PRHD, AHIG (22 bytes), AHIU (32 bytes) for unit 255 (the music unit)
  and 0-3; mode IDs from `DEVS:AudioModes/*` (Toccata 16 bit stereo++
  $000A0001, Paula 14 bit stereo++ $00020001).

**Real A1200 results, 30-11-2026 (PiStorm/Emu68, Picasso96, FamiOS):**
- `WaitBOVP` on a card's ViewPort returns at once (3 E-clock ticks), as
  in the emulator: no vertical-blank pacing available through it, so a
  window on the Workbench stays on the timer (tearing can remain; the
  changed-rows copy makes it shorter). Use the own screen for tear-free.
- `ChangeScreenBuffer` **does** wait for the blank there (flips 16.1 ms
  apart, 60.8 Hz; emulator: 0.3 ms): the own screen is tear-free, but the
  time blocked in the flip and in the "safe to write" wait must not be
  counted as frame work, or an adaptive-rate scheme drops to 30 fps at once
  (fixed: rtg_blk).
- The display ran at 60.8 Hz while the logic is held at 60.0: about one
  repeated frame every 1.2 s, the price of a fixed logic rate.
- AHI with only the Paula driver (ahi.device 4.180, no ahi.prefs): the
  default mode was usable, max rate 27429 Hz, the game played at 22030 Hz.

**Correction (30-11-2026, measured with a test program on the user's A1200,
Pi 4, VideoCore.card 1.5, rtg.library 40.3945): `WaitBOVP` on the RTG
Workbench DOES wait for the blank** (16.67 ms, 59.98 Hz at 1920x1080).
Back-to-back calls return at once while still inside the same blank, so a
measurement of "N WaitBOVP in a row" reads ~0 and wrongly concludes there
is no blank. Measure with a pause (2 ms) after each return. The driver
1.5 polls the HVS line counter (busy wait, `end` ignored, no timeout); its
unreleased 2.0 source (github.com/michalsc/VideoCore.card, MPL-2.0) adds a
real vblank interrupt (BIF_VBLANKINTERRUPT). WaitTOF on that machine still
follows the chipset (59.2 Hz), not the HDMI. The own 320x256 16-bit screen
ran at 60.8 Hz while the 1920x1080 Workbench ran at 59.98: each mode has
its own refresh, measure the one actually shown.

**Display lock (30-11-2026, Psychic 5 `gamertg/rtg.s` rtg_vmeasure /
rtg_tick / rtg_vwait / rtg_vseen / rtg_flipwait / rtg_blkend; the user's
choice after the real-A1200 measures above)**:
- A logic held at 60.0 Hz on a 60.8 Hz display repeats a frame every ~1.2 s
  and a long vertical jump visibly stutters; a 59.98 Hz display drops one
  every ~50 s. For a perfectly regular scroll run **one logic call per
  displayed frame**, paced by the display, when the refresh is near the
  logic's (58-62 Hz): the game runs 1.3 % fast at 60.8 Hz, the music keeps
  its own clock (CIA or AHI, unchanged). No deadline, no catch-up, no
  skipped frame: a blank missed because the work did not fit is only
  counted. Outside 58-62 Hz (50, 75, 120 Hz, no blank at all) the timer
  pacing with catch-up as before.
- Measure each blank primitive with a pause: N x (2 ms busy wait on the
  E-clock, WaitBOVP, timestamp), the **median** of the periods (12 here;
  an interrupted call gives one 2x outlier). 40-200 Hz = a WaitBOVP that
  waits; a WaitBOVP that returns at once reads ~2 ms = 500 Hz and is
  refused. For a double-buffered own screen time the flips too (10 changes,
  each with its wait for the safe message; the median of the last 8
  periods, a flip "waits" if its shortest wait is over 2 ms). Measure the
  periods between the returns, not call-to-return (that is only the time
  to the next blank; the old code divided by it).
- Who gives the blank: an own screen whose ChangeScreenBuffer waits for it
  is paced by its own flip (no other wait: the flip or the safe wait that
  blocked >= 0.5 ms marks "this frame's blank seen"); a window, or an own
  screen that flips at once, waits with WaitBOVP and then blits / flips
  what was drawn last (one frame of latency, no tear). A WaitBOVP more
  than 1 Hz off the flips is not the same blank: not used.
- WaitBOVP called inside a blank returns at once (the same blank again):
  sleep with timer.device until 2 ms before the expected one (last +
  period) and never call it less than 2 ms after the last one.
- Half rate on the lock (work over 90 % of the period): the logic still
  once a blank, so two logic calls per picture. The frame not drawn must
  **not** wait for its own blank, or the drawn frame has one period for
  its work and keeps missing (measured: 623 blanks missed in 2700
  frames); the picture is shown on the second blank after the last shown
  one (a second WaitBOVP if the first came too soon; for a flipping
  screen, a wait for the first blank before the change when it has not
  passed, so the change lands on the second).
- Measured in the emulator with the simulated displays: 59.98 Hz window
  and own screen (WaitBOVP + present after it) and 60.8 Hz own screen
  (paced by its flips, with and without a usable WaitBOVP): 0 blanks
  missed in play; the window's blit ends 0.01-0.23 ms after the blank;
  half rate on and off with a 16 ms copy, 44-61 missed (the 32 frames
  before it switches) instead of 623.
- Count missed blanks as blanks seen (round(gap / period) at each blank
  seen; 0 when the flip and its safe message report the same blank) less
  logic ticks: it works for full and half rate alike.
- Test without the hardware: `-DFAKEVBL=n` (blanks on an n/100 Hz timer
  grid), `-DFAKEFLIP` (ChangeScreenBuffer waits for that grid, as on the
  PiStorm), `-DNOBOVP` (WaitBOVP returning at once, as on uaegfx),
  `-DSLOWCOPY=n` (n x 0.1 ms added to each copy from frame 1200 to 2399:
  half rate on, then off). The exact-script regression logs stay identical
  with the lock: the script feeds one input per logic call whatever paces
  the calls.

**A high-rate sample set for AHI (step H, 2026-11-30; Psychic 5
`scripts/sndhq.py`, `gamertg/mksound.py --ahi`, `gamertg/load.s` snd_ahiset)**:
- Samples cut for Paula (8-11 kHz, then 4x oversampled for the mixer) have
  nothing above 4-5.5 kHz: an AHI path at 44.1 kHz only sounds as good as
  its data. Make the samples again from the source recordings (MAME, 48
  kHz) rather than upsampling the old ones: same places, same loop
  starts, same scale, only the rate changes, so the streams (sample
  index, period, volume per tick) stay byte for byte and only the sample
  block differs.
- First make the old converter reproduce its own output bit for bit
  (here: `sndbin.py` run again with its write redirected, compared with
  the shipped file), then wrap the functions that cut the samples
  (monkeypatching module globals: the converter looks them up at call
  time) to keep each sample's 48 kHz segment, DC, peak, loop start and
  the note's pitch. A sample whose source cannot be found again (a
  percussion bank built from older recordings) takes the closest take by
  correlation, scaled by least squares.
- Keep the period streams; store the sample at 2^shift its old rate and
  multiply the mixer's step by 2^shift (a per-sample shift in unused bits
  of the sample table's offset: no new table format for the tunes).
- Band-limit each sample for its output and for the highest pitch the
  streams play it at relative to its own (here up to 4x; median 1.2):
  cut = min(0.45 x stored rate, 0.45 x output rate / that ratio). A set
  made for 44.1 kHz read at 22.05 kHz aliases (error -24 dB against an
  ideal resampler, -39 dB for a set band-limited for 22 kHz): one set per
  output rate, only the one in use loaded.
- Linear interpolation needs the content well under the stored Nyquist:
  stored at 4x the old rate (26-44 kHz), cut for 44.1 kHz output, the
  reading errs -33 dB (most of it 6-15 kHz: the interpolator's droop and
  images); stored at 8x, -44 dB but twice the memory. Cutting lower in
  the stored band changes nothing (-33.2 at 0.30 x): the output limit
  binds.
- Restoring the high band raises peaks (here up to 1.47x the old ones):
  scale such samples down by 16 / (16 + g) and give the mixer a per-
  sample gain x (16 + g) / 16 applied to the volume table's row once per
  voice and piece (4 more bits in the offset), not clipping (3 dB of
  clipped peaks on bright FM).
- Choose the output (AHI or Paula) before reading any sound file, so the
  set for that output is read instead of the other, never both; the
  preloader's file list follows the choice. Effects grew 4x (305 KB to
  1.2 MB): their buffer allocated by the file's size (AllocVec) instead of
  a fixed BSS one, so the Paula path keeps its 320 KB and AHI pays only
  for what it reads. A missing set falls back to the old samples through
  the same mixer (flags in the table say which reading each sample needs).
- Measured against MAME's mix, the share of energy above 6 kHz: an Esper
  tune -16.9 dB (MAME), -24.3 (old), -14.6 (new, 44.1 kHz); the title
  tune -15.7 / -25.9 / -19.5; an effect ($30) -16.1 / -23.7 / -17.6. Loop joins
  (the step at the wrap over the mean step): median 0.85, was 4.45.

**Scale 4x and a launcher that proposes the scale (step I, 2026-12-01;
Psychic 5 `gamertg/rtg.s` rtg_copy, `launcher/launcher.s` rtg_probe /
wb_probe / scale_init)**:
- A 4x copy writes four rows from registers: with a0 (source), a3/a4
  (format tables) and a routine contract that keeps a6, four row
  pointers do not fit; save a6 on the stack around the loop rather than
  using indexed modes. Card memory still never read; self-test
  (`-DCOPYTEST`) extended to 4x for RGB16, RGB16PC, RGB15, ARGB32, RGB24.
- Costs (emulated 040, relative): own 16-bit screen 1280 x 1024 at 4x,
  copy 7.9-8.9 ms (longest frame 17-18 ms); a 4x window on a 32-bit
  Workbench 6 ms with few changed rows, 12 ms when all change (longest
  frame 22-25 ms: the adaptive half rate kicks in). 4x is for PiStorm /
  Vampire class machines only.
- Amiberry's uaegfx lists the host screen's size as its largest mode:
  a headless Xvfb at 1280x1024 gives at most 1280 x 1024 (no room for a
  1024-line window plus borders), `Xvfb -screen 0 1920x1200x24` adds a
  1920 x 1200 mode (ID $5099xxxx here) for a 4x window test. The
  Workbench opened on the 1280 and 1920 modes came out 1024 pixels wide.
- A launcher that offers display options should probe what the game will
  find, with the game's own formulas: the Workbench (CGX bitmap, format,
  depth >= 15; window size = frame x scale + WBorLeft/Right, WBorTop +
  BarHeight + WBorBottom + 1) and the card's modes (the same
  NextDisplayInfo / IsCyberModeID walk), then offer only the scales that
  work for each display, start the window at the largest that fits (the
  user's request), lower a tooltype that asks for too much, and disable
  "Window" on a planar Workbench. GadTools: changing a cycle's choices
  live is `GT_SetGadgetAttrs` with `GTCY_Labels` + `GTCY_Active` (two
  fixed label arrays, never one edited in place).
- Test hook: put a small state block (magic + values) in the menu
  window's `wd_UserData` (+120); the host test finds the window through
  intuition's screens and reads the menu's state without parsing
  screenshots.
- **The own RTG screen at 1x by default (user's decision, 2026-12-01)**:
  writing big frames into an own screen's buffer on a PiStorm is slow
  (measured 18 ms for a 3x frame in a 1024 x 768 mode), while the Pi (or
  the card / monitor) scales a small mode to the display for free. So the
  own screen always takes the smallest 16-bit mode that holds the 1x
  frame; a bigger scale only when the user forces it with a tooltype /
  argument (SCALE=n: "whoever does it, does it knowingly"). Windows keep
  the scale (there the Workbench's resolution is fixed). In the launcher:
  Display: Screen shows 1X with the Scale cycle disabled (GA_Disabled
  through `GT_SetGadgetAttrs`, updated live when Display changes) unless
  the icon carries SCALE=, and SCALE= is passed on only if it came from
  the user.


**AHI through the Pi's HDMI under Emu68 already exists** (checked
2026-12-01, before writing one): `emu68hdmi.audio`, Artur Jarosik
(arczi84) with flype44, GPL-3.0-or-later, source included,
https://github.com/arczi84/emu68-hdmi-audio (release 4.18, 05.11.2026;
fork github.com/flype44/emu68-hdmi-audio). Pi 4 / CM4 only (BCM2711,
HDMI0), Emu68 1.1+ with its ROM (devicetree.resource, mailbox.resource,
gic400.library >= 1.3), 48 kHz stereo only, 16-bit or 24-bit ("HiFi"),
normal (2 x 96 ms) or low-latency (3 x 16 ms, for games) modes, IDs
`001f0010`-`001f0013`, up to 4 AHI clients mixed, AHIC_OutputVolume.
How it works: it does not set up HDMI video (the firmware / VideoCore.card
do), it programs only the HDMI0 audio side (MAI format / rate / channel
map, CTS/N from the BVB clock read through mailbox.resource, audio
packet config), saving and restoring those registers; legacy DMA channel
chosen from the firmware's "get DMA channels" mask, IEC958 sub-frames
packed by the 68k into DMA memory, one gic400 interrupt per ring segment.
Built on Circle's BCM2711 HDMI audio code. Requires AHI 6.x (tested 6.6);
AHI 4.18 "unverified". The jack has two too (Emu68PWM by Andreas Winkler,
Aminet driver/audio/Emu68PWM, and its derivative audiopi), not wanted
for our users since not every Pi has the jack. No Pi 3 (VC4) HDMI audio
driver found. Lesson: search Aminet and GitHub forks first; the Emu68
scene moved fast in late 2026 and much of it is not under michalsc.

**AHI over HDMI on the real A1200 (01-12-2026, Pi 4, Emu68 1.1.0-beta.1):**
installed AHI 6.6 (ahi.device 68020-60, Prefs/AHI 6.2; AHI 4.18 backed up
first) + emu68hdmi.audio 4.18 (github.com/arczi84/emu68-hdmi-audio, GPL-3)
and its AudioModes file; ENVARC/ENV ahi.prefs written by our generator
(gamertg/ahiprefs.py prefs(0x001F0012, 48000): music unit and units 0-3 on
"16 bit 48 kHz low latency"); reboot. Psychic 5 with AUDIO=AHI: mode
001F0012, asked 44100, got 48000 (MixFreq_Query), the 44 kHz sample set;
the user heard the sound through HDMI. Note: files copied from the PC:
share to an Amiga partition lost nothing visible, yet the package's
HDMIDiag said "file not executable" (not investigated; not needed).

**Confirmed on the real A1200 (01-12-2026):** with WaitBOVP measured with a
pause and the logic locked to the display, the Workbench window at 3x and
4x (1920x1080, 32-bit) shows no tearing anymore; 3x and 4x run fine on
the Pi 4. The per-tune mixer headroom fixed the CONTINUE music on the
real machine.

**Mouse pointer trails on the Workbench (01-12-2026, A1200, Pi 4,
rtg.library 40.3945, VideoCore.card 2.0 our build, FamiOS with FamiGPU
"Boost GPU windows" on):** copies of the pointer stay on the desktop
(seen in an AmiMate screenshot: three whole pointers and a piece of one,
so they are *in the Workbench bitmap*, not a display artefact). Cause: the
monitor icon of the Emu68 Imager (and of emu68-hatcher, which copies it:
github.com/rootrootde/emu68-hatcher, `configure_hardware.py`
VIDEOCORE_TOOLTYPES) has `SOFTSPRITE=Yes`: rtg.library then draws the
pointer *into the framebuffer* (save-under buffer, restored on every
move). Anything that reads or writes the screen's pixels behind
rtg.library's back keeps the pointer it read and later puts it back where
rtg.library has already erased it. FamiGPU is such a thing: its symbols
(`damage_*`, `read_surface`, `read_pixels_as`, `write_pixels`,
`gl_direct_screen`, `note_rectfill`/`note_text`/`note_scroll` patches)
show a damage-tracking compositor that reads window rectangles from the
screen into textures and draws the composed result back onto the screen.
Software pointer + a compositor = trails; with VideoCore 1.5 too.
- **The driver has a real hardware cursor**: BIF_HARDWARESPRITE, SetSprite,
  SetSpritePosition, SetSpriteImage, SetSpriteColor (VC4 and VC6): an
  extra HVS plane, 32x48, 2-bit palette image, colours with alpha
  `VC4_SPRITE_OPACITY` (0-255, default 255 = opaque), placed after the
  screen's plane in the display list, so it is never in the bitmap (and
  never in screenshots). `SoftSpriteFlags` = 0: hardware in every format.
- **rtg.library 40.3945 uses it** (disassembly, around h4:$11FF2): if
  MouseImage is set and the bit of the screen's RGBF format in
  SoftSpriteFlags is clear it calls SetSpritePosition, SetSpriteImage,
  SetSprite(TRUE) (return value ignored); otherwise the soft sprite. The
  SOFTSPRITE tooltype ("use software sprite in all modes", P96 guide)
  forces the latter. BIGSPRITE makes rtg.library pass a doubled image.
- **Why the Imager set SOFTSPRITE**: no stated reason found online; the
  1.5 driver's hardware sprite had real faults, fixed by flype in 2.0
  (PR #3, Oct 2026, commits 9b6ba8b, cbc32fd, 114a47a, 4e912ac, dca1839):
  wrong position near the top / left edges (position-word masks, unsigned
  division of a negative hot spot), a jump on shape change on scaled or
  panned screens, BIGSPRITE writing 4x past the 32x48 buffer, and a
  shifted copy of the pointer for a whole frame when the position was
  written mid-frame (now written at the vertical blank by the interrupt;
  checked by flype on a Pi 4 with rtg.library 43.787).
- **Fix**: with VideoCore.card 2.0 put SOFTSPRITE in parentheses (keep
  BIGSPRITE off), reboot. Rollback: remove the parentheses. To be
  confirmed on the machine: no trails, pointer shape and colours right
  with rtg.library 40.3945, pointer visible over FamiGPU-composed windows.
  A quick check of the cause without touching the driver: FamiGPU's Boost
  GPU windows off -> the trails should stop even with SOFTSPRITE.

**Double buffering flips every other frame with the VideoCore.card 2.0
vblank interrupt (01-12-2026, A1200, Pi 4, rtg.library 40.3945; driver work
in `emu68-vc4-vblank`, branch `vblank`, commit 98d18b6).** Measured: a
game's own screen (AllocScreenBuffer / ChangeScreenBuffer, waits for the
SafeMessage before drawing) flips 16.7 ms apart with 1.5 (polling), 33.4 ms
with 2.0 (BIF_VBLANKINTERRUPT), while WaitBOVP becomes exact (16.68 ms).
- **rtg.library 40.3945 ChangeScreenBuffer** (disassembly h4:$6646; the
  display switch h4:$12822 -> h4:$11A36): SetInterrupt(FALSE) ($11D0A),
  SetPanning ($11D1A), WaitVerticalSync(FALSE) ($11D44). Without the
  interrupt flag (h4:$66B4): WaitVerticalSync(FALSE), (TRUE), then ReplyMsg
  of SafeMessage (dbi+$08) and DispMessage (dbi+$28) at once. With it
  (h4:$6728-$67C6): both links of the DBufInfo into DoubleBufferList ($612)
  with count 1, then SetInterrupt(TRUE); the SoftInterrupt (h4:$15338: $65FC
  for DoubleBufferList, $6804 for WaitQ) replies when the count reaches 0,
  i.e. at the next vblank interrupt.
- **First guess (98d18b6), wrong**: "SetPanning waits for the blank and
  VBlank_Arm clears that blank's status as stale". A trace on the machine
  showed no blank lost, and the fix never ran: two buffers of the same
  width and format take SetPanning's `offset_only` path, which only writes
  the new address into the live display list (no wait, no mark).
- **Measured cause** (tracing build 4071fe9: an event ring in the driver,
  `vctrace FLIPTEST` / `DUMP`, Pi system timer, PV status, HVS line;
  return addresses mapped to h4 offsets): every ChangeScreenBuffer took
  **three** vblank interrupts (FLIPTEST 50 ms a loop, a drawing game 33.4):
  (1) SetInterrupt(FALSE) $11D14, SetPanning $11D42, WaitVerticalSync(FALSE)
  $11D4E spinning to the end of the frame (HVS line = height; the PV
  front-porch interrupt 150 us later), as 1.5 does; (2) rtg.library's own
  task put in WaitQ + SetInterrupt(TRUE) from $12264: served only at the
  next interrupt, a whole frame later; (3) then the DBufInfo (count 1) +
  SetInterrupt(TRUE) from $67C4: one more frame. With polling (1.5) steps 2
  and 3 are WaitVerticalSync calls that return at once inside the blank.
- **Fix** (emu68-vc4-vblank, branch vblank, after 4071fe9; not yet run on
  the machine): the driver follows a flip. SetPanning brackets the write
  that changes what is shown (VBlank_FlipBegin: Disable + source armed;
  VBlank_FlipEnd: pending; if the PV front-porch status is already set
  after the write, count from the blank after). At the blank that takes it
  the flip is "shown" until the next blank (who already waits is served by
  that blank); in that frame SetInterrupt(TRUE) causes the soft interrupt
  at once, at most once for WaitQ and once for DoubleBufferList. The
  source stays on while a flip is followed (one extra interrupt per flip).
  Plain WaitTOF/WaitBOVP loops with no flip are unchanged; another task's
  WaitTOF starting in the frame after a flip can be woken once early (as
  with polling).
- **Lesson**: with BIF_VBLANKINTERRUPT, rtg.library 40.3945 waits for "the
  next interrupt" twice inside a ChangeScreenBuffer that already waited for
  the blank, so a plain "Cause at every vblank" driver costs two extra
  frames per flip; the driver must know a flip was just taken and serve
  the waits of that frame at once. A trace ring in the driver (timer,
  hardware status, caller addresses) found in one run what reading the
  disassembly guessed wrong. Flip period = 2x or 3x the refresh = this.
  With FamiGPU on, 2.0 gave 50 ms (three frames) even in games: probably
  the same three steps (to recheck with the fixed driver).

**A spinning WaitVerticalSync steals the CPU from same-priority tasks
(01-12-2026, A1200, Pi 4, VideoCore.card 1.5 and 2.0).** Games lost about
100 frames in 10 s (ChangeScreenBuffer sometimes 80-116 ms, a 1.2 ms CPU
copy sometimes 18 ms) with either driver. A probe task spinning at pri 0 on
the E-clock (`emu68-vc4-vblank/test/stallmon.c`) on an idle Workbench: 37%
of the CPU gone, gaps of 5-18 ms spaced by multiples of 16.87 ms (the
*chipset* vblank, 59.28 Hz) whose length is a sawtooth (13 -> 5 ms over
0.7 s, then 17.5): a task woken at the chipset blank busy-waiting until the
*HDMI* blank (59.95 Hz), the wait sliding with the phase between the two.
- VideoCore.card's WaitVerticalSync (1.5 and 2.0) spins on the HVS line up
  to a whole frame; rtg.library 40.3945 calls it from the code that shows a
  bitmap (h4:$11A36: ChangeScreenBuffer, LoadView / ScrollVPort), in the
  caller's task. rtg.library has no VERTB server of its own; its task
  "Picasso96" runs at pri 0, like games.
- Fix (emu68-vc4-vblank, branch vblank): with the vblank interrupt, the
  start of the blank (WaitVerticalSync(FALSE), the wait before a new display
  list) sleeps: the task on a private list, Wait(SIGF_SINGLE) under Disable,
  the interrupt handler Signal()s it at the blank. Spins only in an
  interrupt / supervisor (stack outside the task's), without the interrupt,
  or with DPMS. Not yet confirmed on the machine (trace events name the
  task and the caller).
- Lesson: on a card whose blank is not the chipset's, any busy-wait for the
  card's blank from a task woken by the chipset's blank costs a sliding
  part of every frame; a pri-0 game loses CPU to it in round robin. Measure
  stolen CPU with a spinning probe before blaming the game, and look at the
  gap spacing (whose clock) and length (whose phase).

**The HVS takes a frame buffer address only at the frame start: VideoCore
flips do not tear (05-12-2026, A1200, Pi 4, VideoCore.card 2.0, measured
with `vc4-study/hvslatch` run through AmiMate).** VideoCore.card's
SetPanning writes the new address (ptr0) into the display list in use at
any line; Linux's vc4_plane_async_set_fb suggested the HVS might take it at
once (a torn frame). Measured: `POKE` (each frame, ptr0 + 64 rows written
mid-frame, put back in the blank) 0 of 114 frames took it mid-frame;
`CONTROL` (ptr0 + 64 rows written in the blank, kept one frame) 10 of 10
frames started exactly 64 rows lower. The HVS copies ptr0 into its own
context word (the next one, which it walks line by line) at the plane's
first line; a write after that waits for the next frame. So a blank-time
"queued flip" is not needed for tearing.
- The HVS line counter (SCALER_DISPSTAT1 bits 11-0) does *not* stay on the
  display height for the whole blank: the HVS composes about 15 us a line,
  ahead of the pixelvalve, and waits on its last line only ~140 us of a
  16.7 ms frame (0.85%); then line 0 of the next frame. Bit 30 is set
  while it waits, bit 29 while a line is being composed. A busy-wait for
  "line >= height" has a 140 us window (VideoCore 1.5's vsync.c relies on
  it; 2.0 uses the vblank interrupt).
- The user's HDMI mode was 1680x1050: the 1920x1080 Workbench is scaled
  by the HVS to 1680x945 at y 52 (plane "scaled": pos1 03b10690, pos2
  04380780). Read the display list (DISPLIST1 at $F2400024, list at
  $F2404000 on VC6) before assuming the output size.

### 9c. An RTG layer under an existing AGA engine without rewriting it (Cadash, 2026-12-06)

Cadash's AGA engine (72k lines, copper lists, blitter queue, ptplayer) got a
system-friendly RTG shell as an assembly option (`-DRTG`) of the same sources;
the AGA build stays byte-identical without the option (checked by md5 after
every edit). What made it cheap:
- **Shadow register blocks**: `CUSTOM equ rtg_cust` and `CIAB equ rtg_ciab`
  (512 bytes and 4 KB in fast RAM) under the option. Every write the engine
  makes to DMACON, INTENA, INTREQ, COP1LC, colours, POTGO, Paula and the CIA-B
  timers lands there, harmless with the OS running, with no edit at the ~150
  sites. Only the blitter code (a handful of routines) uses `$dff000` for real;
  the blit queue runs synchronously (no blit interrupt). Reads that matter are
  fed into the shadow by the display task (JOY0DAT, JOY1DAT, POTGOR each frame).
- **Balance the takeover**: every `Forbid` in the engine was immediately
  followed by `take_over`, so the RTG `take_over` starts with `Permit`; the RTG
  `give_back` does nothing to the OS.
- **A display process** (dos `CreateNewProc`, priority above the game) owns
  the screen, window, timer and IDCMP (signals belong to the task that made the
  ports), runs the old vertical-blank interrupt's work on an E-clock grid, and
  presents. The game's beam waits keep working with a **virtual beam**:
  `VPOSR` computed from the next deadline of that grid.
- **A software Paula** in the AHI sound hook plays the shadow `AUDx`
  registers with Paula's rules (DMA on latches LC/LEN and raises the channel's
  INTREQR bit; the block's end reloads the current LC/LEN with the bit again);
  ptplayer runs unchanged in the hook, its tick counted in output samples from
  `mt_curcia`, its TimerB two steps done right after the tick. Two traps: a
  DMACON shadow word loses earlier writes, so ptplayer's channel-off writes are
  OR-ed into a pending word (macro), and its `INTENA $4000/$C000` locks become
  Forbid + a lock counter the hook honours (the tick is delayed 32 samples).
- **A compositor of the AGA picture** (copper list + planes + sprites ->
  RGB565) is fine as a first step in the emulator (9 ms a frame on the
  emulated 040) but not on a PiStorm: measured 38 ms a frame on average, 100
  ms at worst on the real A1200 (it reads the planes from chip RAM over the
  bus). The RTG picture must be drawn in fast RAM.
- **Keep the display task from starving the game**: a higher-priority display
  task whose work does not fit the frame never sleeps (the timer deadline is
  always past), and the game below it barely runs (the attract's countdown
  went visibly slower on the real machine). Cap its work (after a draw of
  length D, no draw for D) and make the virtual beam follow the time grid even
  when the task is late (`(now - deadline) mod frame`).

**An AGA engine kept for the RTG version: its "chip" in fast RAM and a software blitter (Cadash t258, 06-12-2026,
A1200 Pi 4, measured).** Reading chip RAM over the PiStorm costs ~1.2 us a word, ~1.5 us a long (256 KB: 155 /
97 ms; writes 38 ms; fast->fast 0.1 ms). A compositor reading ~75 KB of bitplanes a frame cannot go under ~25 ms
however it reads. With the system alive nothing needs the chip: assemble the engine's `_c` sections as plain
ones, run each blit (queue and direct ones) at once in a CPU blitter (minterm via 3 nested selects, A/B shifts
carried across rows, FWM/LWM, BLTxDAT for unused channels, descending, fill): compositor 31 -> 1.4 ms, native
render 7.5 -> 1.7 ms (it read HUD and tables from chip too).
- **No exact-line waits on a virtual beam.** An AGA `waitvbl`/`waitline` spinning for one exact line (63 us) misses
  it whenever the task is switched out there (display task, sound, system) and loses a whole frame: 2.4 vblanks
  a picture at 9.5 ms of work. Wait for the next point of an E-clock grid instead, return at once when late,
  and give the frames passed to the logic as catch-up steps. Do not mix the E-clock grid with a vblank counter
  advanced by another task (late when it sleeps in a flip) in one time value.
- **Never raise the game above 0 while any spin-wait is left**: after a pri-1 variant with one leftover exact-line
  wait (up to a frame each loop) AmiMate stopped answering (TCP reset, ping fine; cause not proven: in the
  emulator a pri-0 Echo/Wait loop got 87 of ~160 ticks with it, 152 without the wait, 162 at pri 0). Sleep with timer.device (UNIT_WAITECLOCK, a port of the game's own task) to ~1 ms
  before the deadline, spin only the rest; sleeping alone did not change the late loops at pri 0.

**Screens outside the game for RTG: replay the arcade's video RAM, not the AGA pictures (Cadash t258, 07-12-2026,
bench).** With per-frame MAME dumps of the video chip state (tilemaps, scroll and rowscroll, sprite list,
palette, text characters) the attract can be rebuilt at full width exactly: store per step only what changed
(cells as pre-flipped 8x8 indices deduplicated in a table + colour, text cells as the raw word plus changed
characters, rowscroll and palette as runs, the sprite list when it changes), keep the BG layers in fast RAM as
512x512 pen bitmaps and compose like MAME (bottom opaque, top transparent, sprites, text) through a pen->card
colour LUT. Cadash: 7 scenes, 1758 steps, 1.7 MB; a Python copy of the player compared with the dump renders
gave 0 different pixels on every step. Fades that look like palette work may be character rewrites (Cadash: the
whole text layer is one character whose pixels change): encode characters, not rasterised cells (2 MB -> 0.3 MB).
Dynamic content (high-score names, port credits) goes in as cells or sprite images written by the game, with the
arcade's own cells removed from the stream. Keep the AGA sequence code only to know which scene and step to show.

## 10. A FamiOS version (C shell on the FamiOS core, asm engine; Psychic 5 `gamefami/`, 2026-12-01)

FamiOS (a desktop on AmigaOS 3.2 + RTG; its SDK is Apache-2.0) wants every
program to share one "app contract" (menus in the window and on the screen,
splash, About, Shell arguments with `-h`, one copy running, FamiOS's
refresh and colours). The SDK's core is C, compiled into the program.

- **Toolchain on Linux without PowerShell**: Bartman's m68k-amiga-elf GCC
  15.1 is inside the VS Code extension's release file
  (`github.com/BartmanAbyss/vscode-amiga-debug/releases/download/1.8.2/
  amiga-debug-1.8.2.vsix`, a zip of 200 MB): its `extension/bin/linux`
  (gcc, ld, objdump, elf2hunk, a vasm) is the whole toolchain; `chmod -R
  u+x` it. `build.ps1` is only: gcc -S of the program's .c files and every
  `include/core/*.c` (the file with `PROGRAM()` first), the SDK's
  `tools/emu68_mul_fix.py` over the .s files, gcc link with
  `--emit-relocs,--gc-sections,-Ttext=0`, `elf2hunk`, `tools/hunk_zero_pad.py`:
  a 40-line bash script does the same (`gamefami/build.sh`). The core alone
  compiles in ~4 s; HelloWindow comes out at 90 KB as the docs say.
- **Linking a vasm engine into that ELF**: `vasm -Felf`, but first every
  `section NAME,TYPE` rewritten to `.text` / `.data` / `.bss` (elf2hunk and
  the default linker script expect those; a hunk build made a hunk per
  name), the chip types to plain ones when nothing in them is for the
  custom chips, and one `cnop 0,8` at the start of the first data and BSS
  section (else the ELF section is only 2-aligned and the long-aligned
  buffers after it are not). elf2hunk refuses PC-relative relocations to
  other sections: a hunk-format engine has none (vasm resolves its own
  PC-relative references). The toolchain's vasm took a variable named
  `vbr` for the control register: assemble with the repo's vasm 2.0f.
  A global label inside a routine ends the local `.label` scope there too
  (an undefined ` p5_run .on` at link time).
- **An asm engine with its own loops inside a C shell: a coroutine.** The
  engine waited for its frames in many places (title, menus, game over,
  the game). Instead of turning it inside out, run it on its own stack and
  switch back to C at each frame boundary: `p5_run` (C calls it) saves
  d2-d7/a2-a6 and sp, switches to the engine's stack (first time: jumps to
  its start), the engine's frame wait (`rtg_tick`) saves all registers and
  sp and switches back with a reason code (tick / frame drawn / show now /
  ended). Swap the task's `tc_SPLower` / `tc_SPUpper` (+58, +62) with the
  stack. The C shell then owns the window loop, the menus (modal: the game
  simply is not resumed while a menu or requester is up) and the timing;
  the engine is unchanged and the exact regression logs stayed identical.
- **The FamiOS core runs on a plain Workbench**: menus, theme, splash,
  `screen_begin`, `app_begin` worked in the emulated AmigaOS 3.2 without
  FamiOS installed (useful: no FamiOS image is needed for the CPU path's
  tests). `tools/famios_conform.py --name X file.c` checks the contract
  statically; its `ask-agent` rule wants an agent action in
  `menubar_attach` (not -1) unless the program is the agent itself.
- **F10 belongs to FamiOS's menu bar** (`menubar_key`); a game that quit
  on F10 keeps that inside (the shell sends F10 to the engine for Quit, the
  close gadget, Ctrl+Q). Ctrl+letter arrives as RAWKEY with the qualifier
  when only IDCMP_RAWKEY is asked: `key_command(qualifier)`,
  `key_plain(code, qualifier)` -> `menubar_shortcut`.
- **Sound through the core's asio**: `asio_start(&asio, rate, block,
  0 or ASIO_PAULA_ONLY, render, data)` runs `render(WORD *stereo, frames,
  data)` in its own process (priority 20) and plays through AHI unit 0
  (CMD_WRITE requests at the program's rate) or, when AHI is missing or
  silent for 0.4 s, Paula straight (both channel pairs, 14 bits, ~28.6
  kHz: the program's rate is averaged down, never up: render at 28.6 kHz
  or more). A mixer that already filled AHI sound buffers from a hook
  (16-bit stereo, the tick counted in output samples) is the render
  function as it is; pause it with its own flag (silence, its time
  frozen) while the shell is in a modal menu, and quiet it (flag + wait
  for a fill under way) before its memory is freed, as asio keeps calling
  until `asio_stop`.
- **Presenting a CPU-drawn RGB565 frame through the GPU** (ogles3 on the
  Pi 4; FamiOS's `gpu_view_*`): one triangle over the view, the frame in a
  shader storage buffer (two, in turn, `glMapBufferRange` with
  `GL_MAP_INVALIDATE_BUFFER_BIT`, `CopyMemQuick`), the fragment shader
  reads `p[i >> 1]`: the 68k's long as the shader's uint (the SDK's kit:
  RGBA bytes come out `.wzyx`), the first pixel in the top half; position
  from `gl_FragCoord` (y up: flip with the view's height), the picture's
  rectangle and the view's height as integer uniforms (no floats in a
  soft-float program), black outside. Needs
  `GL_MAX_FRAGMENT_SHADER_STORAGE_BLOCKS` > 0, else the CPU's path.
  (Written 2026-12-01, to try on the real Pi 4.)
- **Auditing hand-written asm for the Emu68 multiply fault**: assemble the
  engine with `vasm -Felf` (sections renamed as above) and pipe
  `m68k-amiga-elf-objdump -d` into the SDK's `tools/emu68_mul_scan.py`; a
  source-level scan (Psychic 5 `gamefami/mulscan.py`: a mul[su].l, then
  within 12 straight-line instructions an `lsr.l Dx,Dn` on its result
  before anything else writes it) gives file and line. All five Psychic 5
  versions: none (5-27 32-bit multiplies each; two `lsr.l #2` by an
  immediate count only). The FamiOS build guards every one anyway
  (`move.l Dn,Dn` after it, refused where the next instruction reads V, or
  N / Z of a 64-bit product, which the move would change).
- **Measured on the real A1200 (PiStorm Pi 4, FamiOS with ogles3 1.0,
  VideoCore.card 2.0, Workbench 1920 x 1080 32-bit), a 224 x 256 RGB565
  frame drawn by the CPU, shown in a 3x window, per-frame averages:**
  - the CPU's way (changed rows converted into a friend bitmap of the
    screen, the band blitted into the window): engine 0.8 ms, row copy
    0.3, blit 0.5, work 1.8 ms; the picture in the window 0.6 ms after
    the blank, no tearing; ~5% of the blanks missed;
  - the GPU without FamiGPU (the view's own bitmap): `aglSwapBuffers`
    5.9 ms + the blit of the whole content 1.6 -> work 9.2 ms, shown
    7.6 ms after the blank (tearing), ~20% missed;
  - the GPU shared with FamiGPU ("Boost GPU windows" on: the texture
    handed over, `glFinish` + Signal): `glFinish` 14.3-14.6 ms -> work
    16-17 ms, ~60% missed (~37 fps).
  The cost is ogles3 / FamiGPU synchronisation, not the drawing (our
  shader is one triangle reading a storage buffer). **Decision for a
  CPU-drawn game: the CPU's way by default, the GPU only on request**
  (Psychic 5: tooltype / argument `GPU`; the View menu has a disabled
  item naming the way in use, "Picture: CPU" / "Picture: GPU (FamiGPU)" /
  "Picture: GPU (own bitmap)"). Composing the frame on the GPU (tiles,
  sprites, blends) would not help while one present costs 6-15 ms. A
  timing log in PROGDIR: is worth keeping behind a tooltype (`LOG`):
  without it no file is written. A menu item whose label is only known
  after the window is up: attach the menus again (`menubar_detach` +
  `menubar_attach`, ticks restored), never from inside a menu action.

**Confirmed on the real A1200 (01-12-2026):** with VideoCore.card 2.0 and
the monitor icon's `SOFTSPRITE=Yes` turned off (in parentheses), the
mouse pointer is the driver's hardware sprite (an HVS plane) and the
trails under FamiOS / FamiGPU are gone; the pointer is fine at the edges.
Note: AmiMate screenshots no longer show the pointer.

**FamiGPU and a CPU-drawn window; the full screen as an own screen (01-12-2026):**
- Measured on the real A1200 (PiStorm Pi 4, VideoCore.card 2.0, FamiOS's
  "Boost GPU windows" on, so FamiGPU composes the whole Workbench): the
  same CPU path in a 4x window stuttered: blank measured irregular
  (58.4 Hz), the window blit 2.4 ms average up to 13 ms, waits up to
  57 ms, 27% of the blanks missed. Without FamiGPU: 1.8 ms of work, 5%
  missed, smooth. FamiGPU composes only the Workbench's screen, not
  other screens: **for a smooth full screen open an own RTG screen**
  rather than maximising the window.
- The own screen (Psychic 5 `gamefami/fami.c`, `enter_full` /
  `leave_full`), gamertg's recipe in C: the smallest 16-bit mode
  (RGB16 / RGB16PC, `NextDisplayInfo` + `IsCyberModeID` +
  `GetCyberIDAttr`) that holds the chosen scale (4 -> 3 -> 2 -> 1), the
  picture at the largest whole scale the mode holds, centred;
  `AllocScreenBuffer` (SB_SCREEN_BITMAP, SB_COPY_BITMAP), the safe
  messages to a port of ours, `DispMessage.mn_ReplyPort` NULL; the whole
  frame written through `LockBitMapTagList` into the buffer not shown;
  pacing: 10 flips each until the other buffer's safe message, the
  shortest of the last 8 at 2 ms or more -> the flips wait for the blank
  and their median is the refresh; then a flip (or a safe wait) blocked
  0.5 ms or more *is* the blank (the next tick does not wait), and that
  blocked time is not work for the half-rate decision. The screen's own
  bitmap shown again before the buffers are freed.
- **Clear both buffers by hand**: a 16-bit screen's `SetRast(rp, 0)` /
  the bitmap OpenScreen gives is the colour map's pen 0 (grey on the
  default palette), not black: zero the memory through LockBitMap.
- **No Amiga menus on a double-buffered screen**: Intuition renders
  menus into the screen's RastPort bitmap, not the buffer on display
  (FamiCodingKit's own double-buffered native screen traps the right
  button too, `kit_native.cpp`; its menus on the full screen are only on
  its single-buffered card screen). A backdrop borderless window, the
  pointer hidden (an empty sprite in chip RAM), `WA_RMBTrap`: the right
  button, Esc, Alt+Return or F10 go back to the window (F10 then opens
  the window's File menu), Ctrl+Q quits. Do the switches outside any
  menu action or message loop (a flag read by the main loop), keep the
  Workbench window open behind (its messages served; `lay_out` / the
  friend bitmap only on the way back: the copy's scale and format are
  global in the engine).
- `famios_conform.py`: Ctrl+F is Find in every program (no shortcut on a
  "Full screen" item: Alt+Return as FamiCodingKit), and every window,
  the backdrop one too, takes `window_refresh_tag()`.
- Testing the flip-paced path in the emulator (uaegfx flips at once,
  `WaitBOVP` returns at once): a build option that makes
  `ChangeScreenBuffer` and `WaitBOVP` wait for a simulated n Hz blank on
  the E-clock (`-DFAMI_FAKEFLIP=6080`) exercises the lock, the safe
  messages and the half rate.
- **FamiGPU and a window drawn by the CPU: `gpu_window_direct`** (SDK
  2026-12-01.1640, `include/core/core_gpudirect.h`, no GPU library
  needed). With FamiBoost's GPU windows on, FamiGPU composes the
  Workbench: everything a window draws is read back and uploaded to the
  GPU (13-23 ms a frame on the Pi 4 for a game-sized window). Its game
  mode shows the active window directly, but by itself only when the
  window redraws about 7/8 of its area for ~1.5 s, and it ends after 2 s
  without that: a game that blits only the rows that changed never gets
  there. Call `gpu_window_direct(win, 1)` after the window opens, again
  for a window opened anew or on the way back from an own screen (cheap:
  the same window is found in its slot), and `gpu_window_direct(win, 0)`
  before `CloseWindow` (frees the slot in FamiGPU's port). Only for the
  CPU's picture: a GPU view (`gpu_view_*`) is already handed to FamiGPU
  as a texture, an own screen is never composed. It returns false (and
  does nothing) without FamiGPU, with an older one, or when FamiGPU does
  not compose that window's screen: harmless in the emulator. Say in the
  UI which case holds (Psychic 5: View's first item "Picture: CPU (shown
  directly)").
- **Switching to a new SDK copy**: the build compiles every
  `include/core/*.c` (as build.ps1), so new core modules come in by
  themselves (2026-12-01.1640 added ~25: clock, crc, emu68, gpudirect,
  machine, ...; `--gc-sections` drops the unused); keep the SDK path one
  variable at the top of the build script, overridable from the
  environment, and rerun the new SDK's `famios_conform.py`.
- **On a PiStorm own screen, open the smallest mode and let the Pi
  scale** (measured on the A1200, Pi 4, VideoCore.card 2.0, 2026-12-01):
  a full screen opened at the window's scale (3x: a 1024 x 768 16-bit
  mode, the 672 x 768 picture copied whole into the back buffer each
  frame, about 1 MB) took 18 ms a frame for the copy alone (up to 30:
  writing big frames straight into the Pi's video memory through
  `LockBitMapTagList` is slow), the flips fell to ~20 Hz, and the Pi
  scaled the 1024 x 768 mode onto the 1920 x 1080 monitor anyway, so the
  picture was small with black bands. The same game's own screen at 1x
  (320 x 256, 115 KB a frame) was smooth and filled the monitor: the
  Pi's hardware scaler does the enlarging for free. So the own screen is
  always the smallest 16-bit mode that holds the picture at 1x; integer
  scaling by the CPU is for a window, where a friend bitmap in the
  card's memory written with the changed rows only and then
  `BltBitMapRastPort` is fast.
- **Double-buffered own screen: identical margins in both buffers.** Clear
  both `ScreenBuffer` bitmaps to the 16-bit black (zero bytes through the
  lock, not pen 0: on a hi/true-colour screen pen 0 is the palette's
  colour, grey by default) *after* opening the backdrop window on the
  screen, give that window `WA_BackFill, LAYERS_NOBACKFILL` and set
  colour 0 black with `SetRGB32`: Intuition and layers draw into the
  screen's own bitmap (`SB_SCREEN_BITMAP`, buffer 0) only, so any fill
  there leaves the two buffers' borders different and the border
  flashes at every flip (seen on the A1200).

- **FamiGPU slows an own RTG screen it does not compose** (measured 01-12-2026 on the A1200, Pi 4,
  VideoCore.card 2.0 d0f55d7, Psychic 5 `gamefami/` full screen, 320x256 16-bit, double-buffered):
  with "Boost GPU windows" off, flips one frame (16.7 ms), the CPU copy of a 224x256 frame into the
  back buffer 0.3 ms, 0-3 blanks missed in 600; with it on, flips 50 ms (3 frames, 19.6 Hz) and the
  same copy 15.8 ms on average. The window path with `gpu_window_direct` is fine with FamiGPU on.
  Reported to FamiOS's author; until it changes, with FamiGPU composing prefer a window (or a
  borderless Workbench-sized window) to an own screen for smooth full-screen play.
- **Full screen with FamiGPU on: a borderless window over the Workbench, not an own screen**
  (SDK 2026-12-01.2245, the author's answer to the report above; Psychic 5 `gamefami/`, 01-12-2026).
  `core_gpudirect.h` gained `int gpu_composes(struct Screen *)` (FamiGPU's port, magic and
  `port->screen == screen`), and FamiCodingKit `FullscreenWindow(on)` (`kit_display.cpp` open_full /
  finish_full): when asked, or by itself while `gpu_composes(LockPubScreen(NULL))`, the full screen
  is `OpenWindowTags` on that screen at 0,0 with the screen's whole size, `WA_Borderless`,
  `WA_Activate` (not backdrop: in front of the other windows, its title bar covered), the picture at
  the largest whole scale that fits, centred, the rest cleared; the kit's CPU path calls
  `gpu_window_direct` on it like on any window (`kit_draw.cpp` draw_begin), so FamiGPU shows it
  directly. Without FamiGPU the kit keeps its own screen. Psychic 5 does the same, with the own
  screen's keys (no menus there: Esc, F10, the right button, Alt+Return back to the window), a
  tooltype `FSWINDOW` to force it (tests in the emulator, where FamiGPU is absent), the friend
  bitmap made again at the full-screen scale (1-4, the CPU copy of the changed rows + the band's
  `BltBitMapRastPort`, exactly the window's path; 4x on a 1920 x 1080 Workbench), the margins
  drawn with a black pen (`ObtainBestPen` exact black; `LAYERS_NOBACKFILL` so that nothing paints
  pen 0 first), the pointer hidden, `gpu_window_direct(fsw, 0)` before `CloseWindow`, the pacing
  that of the window (same screen: `WaitBOVP` on its ViewPort, no new measurement). Check in the
  test: the emulator's screenshot is the Xvfb's size, the card's screen at its top left (crop, do
  not scale, before looking for black margins).
- **Is FamiOS there? `SYS:FamiOS/Libs/famicore.library`** (Psychic 5's launcher, 01-12-2026). The
  SDK has no "FamiOS present" call: its programs, the dock and the desktop open the core library by
  that path (`include/core/famicore_use.h` `FAMICORE_FILE`; `core_start.c` tells the user to
  reinstall FamiOS when it is missing), and FamiUpdater keeps it current: a `Lock` on that file (no
  library loaded) is the test. The emulator cannot run FamiOS, so a test system gets a dummy file at
  that path from a setup boot (`MakeDir DH0:FamiOS DH0:FamiOS/Libs`, `Echo >...famicore.library`):
  the launcher never opens it. Note that a FamiOS program usually works on a plain Workbench too (the
  core is linked in): the check only decides what a launcher offers and starts by default.
- **Launching a FamiOS program with arguments**: it reads them with `ReadArgs` and a fixed template
  (`args_read`), so an unknown word (`-PAL`, `WINDOW`, a duplicate switch) makes it print its help
  and quit. Pass it only the keywords of its template.
- **Finding the running program in a test**: exec's `ThisTask` may be one of its helper tasks, not
  the process (FamiOS's `asio` runs a task "FamiOS sound"): look for the process in exec's
  `TaskReady` / `TaskWait` lists (`pr_CLI` -> `cli_CommandName`) as well.

## 11. Shipping a port without ROM data: a generator for the end user (Cadash, 2026-11-28 / 12-01)

The port is distributed without any byte of the ROM: the user runs a PC tool on his own MAME
zip and gets the game's data files in a few minutes, without MAME. Cadash's tools are in
`tools/extract/` of `vibedash-code` (README there), the kit for end users in
`tools/extract/kit/` (`crea_gioco.py --roms cadash.zip`).

- **Target: byte-identical output.** The generator must rebuild exactly the data of the
  reference build made with MAME (`mkpak.py check`, `pakcmp`). Any difference is a bug, so
  every step can be tested by comparison.
- **PC only, pure Python + numpy**: no compiler, no C extensions (the `z80` wheel exists for
  Linux and Windows only; ymfm / Nuked-OPM have no pip bindings). Processes with `spawn`
  (Windows / macOS), at most 61 (Windows' limit).
- **Sound without recordings**: emulate the sound board itself (Z80 running the ROM's sound
  program, YM2151 ported from ymfm, the sound latch chip, the bank register) and replay what
  the main CPU does, as recorded once in MAME: the boot sequence (Z80 reset and first command
  at measured times), then each command at the same frame as the MAME recording script.
  Reproduce MAME's output chain (its `-wavwrite` resampler, DAC rounding, no filters) and the
  old cutting tool, and the WAVs come out equal to the recorded ones. Music that loops: find
  intro and loop from long renders by waveform correlation (repeats are not bit-equal, 0.96-0.999)
  and store the loop point beside the WAV.
- **Graphics: a "recipe" instead of the captures.** The generators read thousands of MAME
  states and captures (2.2 GB). Record what is really read (a traced build: numpy arrays that
  mark every element read, via a `sitecustomize.py` hook), then store each value as **value
  minus a prediction made from the user's ROM** (palette banks found at an address of the
  program, tile maps from the room map at the state's camera, text characters from the
  program, runs of 4+ words equal to the program as references). What is left is mostly zero
  and compresses well (Cadash: 977 KB for 2.2 GB of inputs).
- **Audit**: no 12-byte window of the recipe, the executable or the data equal to a window of
  the ROMs (`romscan.py`, `gfx_recipe.py audit`); the last residues (text layer runs of 1-3
  words) are subtracted byte by byte and kept as references. Quoting the game's phrases in
  comments and docs is fine (the user's call); bytes are not.
- **The user's own music modules** are shipped obfuscated with a key derived from the ROM
  (`mod_pack.py`): useless without the ROM, rebuilt by the generator.
- **The recipe must be rebuilt** whenever a generator or a build command line changes (a
  traced build, ~7 min), then the comparison with the MAME build again: plan it before each
  distribution, not after every change.
- **The kit** holds only what the end user needs: list the files the generator really opens
  (strace on it) and test the kit from a copy outside the repository with a guard that fails if
  it reads anything from the repository or the work folders.
- **Slow generators**: a disk cache keyed by the function's source, its arguments (arrays by
  content, files by content) and the input state of the dicts it fills (`gencache.py`
  `disk_memo`) made a full build about 3 times faster, byte-identical.

### 11b. More for the next generators (Psychic 5 plan, 2026-12-02)

- **Where Cadash's pieces are** (other PC, `/mnt/SSD_1Tb/Claude/Cadash/vibedash-code/tools/extract/`):
  `z80.py` (written from the Z80 manual, 555 lines), `ym2151.py` (ymfm port, BSD-3 notice kept;
  numpy blocks between register writes that change something, checked bit for bit against a
  scalar port and against ymfm in C++), `board.py` (the sound board), `sfx_rom.py` (the
  recordings: boot emulated once, every recording restarts from a snapshot; about 0.15 s of
  Python per second of board), MAME 0.289's "lofi" `-wavwrite` resampler ported from
  `src/emu/resampler.cpp` (BSD-3). Against MAME: the Z80's chip writes identical value by
  value and cycle by cycle, samples within 5 / 32768. `romscan.py`: strict 12-byte windows
  always count, loose ones only in runs of 32+, also interleaved and byte-swapped ROM views,
  the `dc.b/w/l` numbers of asm sources and the literals of `.py` files; with a vasm listing
  it tells repository bytes from generated ones inside the executable.
- **IlaMED** (the user's tracker, other PC `/mnt/SSD_1Tb/Claude/IlaMED`, GPL-2.0+) has the
  C pieces for a converter that runs **on the Amiga**: ymfm (YM2151, YM2203, YM2612 ...),
  DEFLATE / gzip and **zip member extraction** (`core/vgm/inflate.c`, `ila_zip_extract`),
  the bebbo-gcc Amiga build (68020-60 + 68881), Linux and Windows builds. No Z80 yet: a Z80
  written for a port should be made reusable and given to IlaMED too (the user's wish).
- **Python on the Amiga is not an option** (checked 2026-12-02): Python68k
  (rozen.itch.io/python68k, `pythonami` 0.9.0, MIT) is a Python-like subset with its own
  VM: no bytes / bytearray, bitwise operators not documented, 32-bit ints, soft-float
  binary32, no zlib / zipfile / struct / numpy / file seek. An Amiga-side generator is C.
- **A generator that must give the same bytes on several machines** (PC and Amiga): no
  floating point where a file is written (x86 doubles, the 68881's extended precision and
  Emu68 can round differently): integer / fixed point, every output checked with a hash of
  the reference build.
- **Executables with ROM data inside** (`incbin` of graphics or tables): either load them
  from a data file at run time (Cadash), or ship the executable with those ranges zeroed
  and let the generator write them back at recorded offsets (no source change; the hash of
  the whole file checks it). Icons made from the game's logo are ROM data too.

### 11c. Recordings of a sound board bit-exact without MAME (Psychic 5, 2026-12-02)

Psychic 5's sound board (Z80 at 5 MHz, two YM2203) emulated in Python (`emu/` of the
Psychic 5 repository: `board.py`, `ym2203.py`, `mamewav.py`, `sndrec.py`): the logs and
the `-wavwrite` WAVs of the MAME recording script come out **byte-identical**. What it took:

- **Record the main CPU's side once, with exact times**: a Lua script logs every write of
  the sound latch and every frame notifier call as `m.time.seconds` / `m.time.attoseconds`
  (integers; `%.9f` is not enough to reproduce `%.6f` logs). The audio CPU's I/O writes fall
  at whole cycles (5 MHz: 2e11 attoseconds); the latch is seen from the first cycle at or
  after the write. Recording times only (not ROM data): 8 s of MAME for 365 s.
- **The board's timing** (ymfm's timers in MAME): an OUT lands one cycle before the end of
  the instruction's last access; an IRQ due within one cycle after an instruction boundary
  is taken there. With both, all chip writes matched MAME's cycle for cycle.
- **YM2203 in MAME 0.289** is ymfm at "medium" fidelity: one stream at clock / 12 with 4
  outputs (FM, SSG A, B, C; the device rotates them so routes 0-2 are the SSG, 3 the FM);
  the prescaler changes the FM rate (every 6 / 3 / 2 samples) and the SSG resampler
  (4:3, 2:3, 1:3). A register write takes effect after the sample at floor(t x rate).
- **The output chain**: the speaker updated 50 times a second (first update 961 samples,
  then 960), MAME's "lofi" resampler per route (average of `1 + fs / ft` source samples,
  4-point interpolation), the routes summed in float in their order, `int(x * 32768)`
  clamped. The chip streams lead the resampler's source by **2 samples** (found by
  shifting: 0 differences at 2, hundreds at 1 or 3).
- **MAME's build matters**: CachyOS ships MAME compiled for x86-64-v4, and the compiler
  fuses multiply-adds. Plain float32 arithmetic left 2 samples off by 1 in 240,000; the
  pattern `fma(-s0, t0, round(s1 * t1))`, then `fma` for the other two terms and the
  accumulation, gives 0. A generator for other users must reproduce the arithmetic of the
  MAME build that made the reference (note its architecture), not of MAME's source alone.
- **WAV length**: MAME stops at the first frame after the script's end time; the WAV holds
  the samples of the last 50 Hz update before that (`48000 x T + 1` for a whole T).
- **Speed** (scalar Python, one sample at a time): about 1.4 s per second of audio for two
  YM2203 at 125 kHz, the Z80 0.16 s per second; parallel processes per recording.

### 11d. MAME captures made again by emulating the main board (Psychic 5, 2026-12-02)

The generators read MAME captures and bot logs (VRAM, palettes, text writes, sprite logs):
ROM data in another form (hex text too). Instead of a recipe of residues (Cadash), the main
board was emulated in Python and the Lua scripts rewritten: every capture comes out byte-
identical, so nothing captured needs shipping. Worth it when the main CPU is a Z80 (the
Python Z80 runs about 4 M instructions/s: 150 s of attract in 28 s, all 32 captures in 51 s
on 14 processes). `emu/mainboard.py`, `capattract.py`, `capclip.py`, `capbot.py`.

- **Where the frame starts**: MAME's frame notifier (`emu.register_frame_done`,
  `emu.add_machine_frame_notifier`: same time) fires at `f x frame period`, and that is the
  screen's vblank start (line 240 here): the screen starts at its vblank line at time 0, so
  scanline 0 comes `(lines - vbstart) x line` cycles after power-on (16548 cycles here).
  Found by trying the phases against `frames.txt`: 600 frames equal with the right one,
  15-47 with the others.
- **MAME's Z80 core (0.289) stops inside an instruction**: at the notifier the memory is
  the one of that exact time. Run the instruction across the edge whole, but if its write
  lands at or after the edge give the notifier the memory from before it, then put the
  notifier's own writes over the instruction's. A write exactly at the edge time is not seen.
  Write times: MAME's write tap time = our `t_acc` (one cycle after the sound board's OUT).
- **Inputs from Lua**: `field:set_value` from `emu.register_frame_done` counts at once;
  from `emu.add_machine_frame_notifier` only from the next frame (the frame's input update
  runs between the two kinds of callbacks). The same script logic gave a capture one frame
  off until this was modelled per API.
- **IM 0 with a vector**: `set_input_line_and_vector(0, HOLD_LINE, 0xd7)` on a Z80 that
  never sets IM: an RST from the bus, 13 cycles (2 for the acknowledge + 11), the line held
  until taken.
- **The bot's randomness**: Lua 5.4's `math.random` is xoshiro256** with
  `randomseed(n)` = state {n, 0xff, 0, 0} and 16 discards, and `random(m, n)` projects by
  masking to the next 2^k - 1 and retrying; checked against `lua5.4`.
- **Old captures' parameters**: a capture made weeks ago with other seeds / options does
  not match the script's defaults. The session logs (`~/.claude/projects/*/*.jsonl`) keep
  the exact commands: grep them for the output file name.
- **A file the user edited** (a font sheet made from the ROM, then retouched by hand):
  keep the tool that made the original, and ship only the points where the user's file
  differs, at the points the generator samples.
- **Check end to end**: a copy of the repository with only committed files, the ROM and
  what the emulators make; run every generator; every written file equal to the
  repository's (`pack/gendata.py`: a `sitecustomize.py` hook logs every file opened).

### 11e. The PC kit: skip what is done, guard what is read (Psychic 5, 2026-12-02)

- **Hashes for every intermediate, not only the end products.** A reference run in a fresh
  copy of the repository records, per part (each recording, each capture, each version's
  generator chain), the files it writes and their SHA-256. The user's run skips a part when all
  its files are there with those hashes; a chain of steps resumes from the first step whose
  outputs differ. An interrupted run (hours of sound emulation) restarts where it stopped, and a
  second version asked later costs seconds. Check first that no file is written by two parts.
- **The guard as an audit hook** (`sys.addaudithook` in a `sitecustomize.py` put on
  `PYTHONPATH`): the `open` event covers `open()`, `os.open` and the imports (`io.open_code`);
  add `cpython.run_file` for the main script, which the interpreter reads itself. A read outside
  the kit fails, so a missing source shows up at once.
- **Blind spots**: a child started with `python3 -I` ignores `PYTHONPATH` (no guard) and is not
  an import (modulefinder misses it): list such scripts by hand (`grep subprocess`). Folders that
  only hold generated files are not in the kit: create the parent folder of every expected
  output before the generators run. Python's `tempfile` probes `/tmp` (denied by a strict
  guard; it falls back to the current folder): harmless.
- **Test from a copy outside the repository**, with the guard, from nothing; then run again
  (everything skipped), `--only`, the cleanup question through a real tty (`script -q -c`), a
  wrong zip. Ask before deleting the work folder, and delete only a folder carrying the kit's
  own marker file.
- **Comments count**: a source that quotes the game's text in a comment is a run of the ROM in a
  shipped file. Fine in the repository, not in the kit: reword them (romscan with 12-byte
  windows finds them). A licence text can match a common word of the ROM ("Copyright"):
  exclude third-party licences from that scan, by name.

### 11f. The converter in C for AmigaOS: a freestanding build that really starts (Psychic 5, 2026-12-03)

The kit's Python generators ported to C (`conv/` in Psychic 5, `p5conv`) and built three ways: Linux gcc, Windows `zig cc -target x86_64-windows-gnu` (tested under Wine), AmigaOS with Bartman's m68k-amiga-elf GCC, `-ffreestanding -nostdlib`, our own little libc (`rt.c`: memory list, dos.library files, vsnprintf, qsort, libgcc's 64-bit divide / multiply helpers) and `elf2hunk`.
- **Port byte for byte, not "close"**: every output compared with the Python one (sha256 against the kit's manifest). What bit: Python's dict order (use insertion-ordered tables), stable `sorted` with `reverse` / key ties, `//` and `%` floor semantics, *negative indexes* (Python reads from the end where the 6502/Z80 table pointer falls below the bank: emulate the wrap, or C reads garbage / crashes), products past 2^63 (compare with a 128-bit helper; m68k GCC has no `__int128`), `min()` taking the first minimum in the dict's iteration order (interleaved keys like `i, i+64` matter). Built with `-fwrapv` so overflow wraps as numpy's int64.
- **The entry point must be the first byte of the first hunk**, and with `-ffunction-sections` it is not by default: GNU ld's default script places `.text.unlikely`, `.text.exit`, `.text.startup` (gcc puts `main` there at -O2) *before* plain `.text`, and a function called `exit` lands in `.text.exit`. The executable then began with `exit()`: Software Failure 8000 0007 (TRAPV: executing garbage) before printing anything. Fix: `_start` in `.section .text.unlikely._start,"ax"` and `start.s` first on the link line; check with `objdump -d file.elf | head`.
- **The CLI gives 4 KB of stack**: switch to your own (exec `StackSwap`, LVO -732) in assembly, around `main`, and make `exit()` come back through it (save SP after the swap; `exit` restores it, swaps back, frees the stack). Never swap stacks in C code that keeps locals SP-relative.
- **`failat 21`** at the top of a test startup-sequence: a usage message's return code 10 otherwise stops the script before its end mark.
- Text input: make `read_file` always 0-terminate (a parser ran past the end and read one entry too many).
- Folders: `p5_listdir` = POSIX `opendir`, Windows `FindFirstFileA`, AmigaOS `Lock` / `Examine` / `ExNext` with `AllocDosObject(DOS_FIB)`.
- Speed: the whole sound chain is minutes in C instead of 40+ in Python; a version's whole generator chain is about 1 s on a PC.
- **Verdict (2026-12-09): a kit that runs on the Amiga is not feasible; abandoned.** Even in C, with the per-sample 64-bit maths removed, the sound recordings (emulated Z80 + YM2203 FM synthesis, 228 recordings) take more than a day on a PiStorm Pi 4 (about 140 s per 20 s of sound), far more on a 68030 / 68060. The graphics chains alone would be fine, but the sound is not optional. Ship the end-user kit for PC only (Linux, Windows; macOS via the same C or Python) and let Amiga users run it there, copying the folders over. Do not start an Amiga build of a generator that emulates a sound board.

## 12. A shared intro and a notice page in front of a port (Psychic 5, 2026-12-09)

The user's GRIMSKY intro (`grimsky-intro-asm`, a separate repository) and a
Cadash-style notice page, put in front of all five Psychic 5 versions
(AGA 128, AGA 256, ECS, RTG, FamiOS, and the WHDLoad builds).

- **Include the intro module unchanged**, from its own folder (never copied
  into the game's repository; an env var moves it, and the build goes on
  without the intro, with a warning, if the folder is missing). Use its
  decoders, data and copper template; write the per-frame step in the game
  (one small include), so the game owns timing, keys and quitting.
- **One executable for PAL and NTSC**: the module had one timeline per
  build. A small script generates both timelines with their own labels
  (`gs_tl.i`) and the game picks one at run time from its own mode.
- **Once per launch**: a flag set after the first run; the attract loop,
  the "new game" key and the game over go straight to the title. No intro
  in exact-replay test builds (they compare logs from frame 0).
- **Chipset versions, no extra chip RAM**: run it after the machine is
  taken and before the game's init, with image, copper list, empty sprite
  and the whole thunder sample inside the game's screen buffers (offsets
  checked against their size at assembly time), cleared afterwards. Paula
  plays the sample by itself on one channel, interrupts off; keys read from
  the CIA-A like the game's poll. Keep the LOADING screen up until the
  intro's image and sample are decoded.
- **WHDLoad**: the intro grew the 256-colour executable past ExpMem by
  27 KB. Measure the largest ExpMem the smallest target still grants (A600,
  4 MB fast: $2E0000) and raise the slave's ExpMem inside that ($2A0000 ->
  $2B0000), then rerun every WHDLoad test on that machine.
- **RTG / FamiOS**: the 224-wide frame crops a 256-wide intro image by 16 px
  a side (fine if the logo is centred). Play its sample as a **raw effect
  of the game's own mixer** (a reserved key-on value, its own stream), so it
  goes out through Paula, AHI or FamiOS's audio with no second audio path;
  grow the chip effect buffer that Paula reads to fit it.
- **Notice page, fixed N seconds, not skippable**: still read the keys each
  frame and latch the quit keys (F10, Ctrl+Q), quitting when the page ends;
  skip the page if the user quit during the intro. Draw it in the **game's
  own font** from a tiny generated blob (32 colours, the 8x8 glyphs used,
  item positions), so every version shows the same page from one generator
  (and its C twin in the converter); the text must fit the narrowest
  screen (28 columns at 224 px). On NTSC 240 lines show rows 8-247 of a
  256-line page. Show a PNG of the page to the user before coding it.
- **Keep build helpers out of git-ignored folders** (`tools/` was ignored
  here): a helper that every build.sh calls has to be committed.
