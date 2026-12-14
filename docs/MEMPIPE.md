# Memory pipe (#58 step 2): one load or store per cycle

Status (4 Dec 2026): steps 2a and 2b pass the suite (lockstep 27/27, mp3dec trace = C4i's, BIOS, FPU regress,
x87irq, VGA latch); step 3's removals measured. With the MIG the pipe build places but misses timing on congestion
(Q1); with LiteDRAM in its place (docs/DDR3.md) there is room - first board build E1.

**5 Dec 2026: the pipe is the only path.** `MEMPIPE` / `MEMPIPE_PORT` are gone (always on): core 2's old read /
write ports and their held-read / orphan / read-gap logic, the second read port (M2, read2_* / rd2_*), the adapter
(`cpu_mpadapt.v`), and the TLB's fast read path and pre-read (dcache_pre_* / dcache_fast_*, M1) were removed from the
source. Synthesis had already removed them from the board build (step 3: held at reset values) - this is a source
clean-up, not an area change; the simulations without DEFINES now run the board's memory path.

- `hw/rtl/cpu/cpu_mpipe.v` - the pipe. `cpu_tlb` has two lookup ports for it (mpl_* for S, mpw_* for a store
  at accept) and holds its own code / check / flush requests while the pipe holds one (mp_hold); `cpu_dcache`
  answers a load from the pre-read set and merges a store into it (mp_*), with the request's own byte offset.
- `sim/mempipe/tb_mempipe.v`: random loads / stores against a reference memory,
  flushes, slow requests; `+pg` paging with page faults, read-only and supervisor pages and an aliased page;
  `+hot` all hits: ~1.1 cycles per access (today's path ~2); `+stall` a busy bus (the write queue fills);
  `+unal` unaligned accesses in the hot region (line-crossing stores into cached lines). Bugs found: the
  dcache shifted the line by the offset of whoever read the set last - the pipe now passes its own (mp_off);
  a write waiting in the dcache's check cycle for the write queue let the pre-read replace its line every
  cycle (M1's pre-read, which the pipe drives every cycle), so a split store's second half merged into
  another set's line with the same tag - it showed as a lockstep divergence (real_1, a checksum over a
  backwards copy); the dcache now pre-reads in a write's check cycle only when the write completes. The
  testbench catches it with `+hot +unal +stall`.
- Found by the lockstep programs in the adapter build: every paging program hung. A code translation that
  must set an Accessed bit retries until the pipeline is empty (ao486's rule), and the pipe yielded to it, so
  the pipeline's own load never got through. The pipe now yields only to TLB checks and flushes; code
  translations start when the pipe holds nothing (data first, as in the TLB's IDLE). A store decided fast
  whose TLB entry is gone by its check (a walk replaced it while it waited in K) goes the slow way without
  reporting anything - it is already done for the core.
- Timing fixes (3 Dec): the pre-read address is chosen from registers only (S re-reads, or K's set is read,
  in a cycle of their own: s_rr); a store's verdict comes from a look-ahead TLB lookup registered a cycle
  earlier (`la` = the store that will be presented; the store is accepted once the registered verdict is its
  own, st_match). Two more deadlocks followed, both TLB arbitration: a code translation took the idle cycle
  the store's look-ahead needed (code then waits for a request at the door too: mp_hold_c), and an INVLPG
  waited for that waiting load (flushes / checks wait only for requests inside the pipe: mp_hold).
  Arbitration, in order: TLB checks and flushes (the pipe yields, they wait for S and K to empty), data
  (the pipe), code translations (only when the pipe holds nothing and no request waits).
- Measurement build M1 (step 2a, 3 Dec): 61,902 LUTs after synthesis against C4i's 61,106 (+796), +137 FFs;
  placement failed by 117 slices. The removals of step 3 are what pays for the pipe.
- M1b (M1 with NO_NE2000, so it places): WNS -3.307 ns. 2,823 of the 3,000 worst endpoints went through st_match,
  which compared the registered verdict with `addr` - the adapter's mux, which also carries A's load address
  (register -> address adder): adder -> st_match -> acc -> write_done -> core 2's advance (q_eip CE), 32 levels.
  st_match now compares with the look-ahead lines (a store on the lines is always the look-ahead's; checked in
  simulation). The rest: the old TLB state -> pipe -> adapter -> W's load result (w_sd, -2.2 ns; register the
  slow path's result if it stays), and C4i's own core / FPU / bus paths, slower at 99.96 % of the slices.
- M1c: WNS +0.048 ns (58,448 LUTs, 99.91 % slices), but DRC LUTLP-1: st_fast included `req`, and the adapter's
  req includes core 2's read_do, which depends on write_done (= w_take && st_fast) - logically exclusive (a read
  is requested only without a write), structurally a loop. st_fast no longer includes req (its users do).
- M1d (M1c + that): DRC clean, WNS -0.178 ns (40 endpoints) - C4i's own FPU (roff -> pend_d) and core 2 (q ->
  q_eip) paths at 99.83 % of the slices; nothing of the pipe's in the worst paths.
- Decoder cycles, step 2a (adapter, 3 Dec): about 9 % above C4i (400,415 / 614,259 / 360,461 / 321,552 against
  366,599 / 564,531 / 329,365 / 292,831) - the re-read cycle and the store waiting for its own look-ahead verdict,
  with the adapter's held requests; the RTL trace is identical to C4i's (915,982 instructions). Step 2a is for
  correctness; the speed is step 2b's.
- Step 2b (`MEMPIPE MEMPIPE_PORT`, 3 Dec): core 2 on the pipe's port, the old ports idle. Requests are taken or
  not, never held: W's store (or x87 piece store) first, then W's x87 piece read, then A's load. Results come back in
  order, each to the oldest stage waiting for one (W, X, A: the M2 ownership rule), so loads in W, X and A can all be
  outstanding; a flush drops what the pipe holds (mp_flush = the core's flush register), so rd_hold / rd_orph / rdq_*
  have nothing left to do. The store look-ahead is X's store (W's while it waits to be taken), so a store that hits
  goes in its first W cycle; the verdict is checked against W's store registers (`sa`). A load goes ahead of an older
  store not yet in the pipe (X's, W's waiting) when their dwords by page offset (11:2) do not overlap, never past a
  store to the VGA window (ld_st_wait stopped every load behind any store in X). Loads wait while an x87 instruction
  with memory pieces is in X or W (its piece reads are W's, the oldest). The core's rd_reset no longer reaches the
  memory unit (it would clear the next slow load's fault); I/O waits for the pipe to empty (dcache_busy).
  Decoder: 325,993 / 495,037 / 292,833 / 260,371 cycles, 11-12 % below C4i; RTL trace identical to C4i's.
- P1 (step 2b, NO_NE2000, measurement): WNS -0.020 ns (2 endpoints: C4i's own FPU and core 2 paths), 61,321 LUTs
  after synthesis, 99.92 % of the slices - 2b's new paths are not among the worst.
- Step 3 (MEMPIPE_PORT): core 2's M2 / held-read / store-buffer registers held at their reset values, the TLB's M1
  and M2 shortcuts off, the TLB's fast read path off (the pipe's slow loads take the plain read; the pre-read and
  page compare are always the pipe's). Synthesis with the NE2000: 62,080 LUTs (S3a, registers only - synthesis had
  removed most of that already), 61,682 (S3b, + the TLB's fast path), 61,485 (S3c, + BRIDGE_BRAM) against C4i's
  61,106. The pipe alone is 171 LUTs (out of context); its cost is in what it adds around it - two more TLB lookups,
  the dcache's store merge, wider muxes - about +1,500 in the memory unit, while the removals give back about 900.
  Still 400-600 LUTs over what fits. Decoder cycles and trace unchanged by step 3; lockstep 27/27, BIOS PASS.
- E1 (4 Dec, on the board: LiteDRAM, docs/DDR3.md + step 2b + step 3, NE2000 in): 59,752 LUTs, timing met (+0.027 ns,
  99.64 % of the slices). Windows boots; Winamp plays 48 kHz MP3s without skips (D3: one every ~6 s). CrystalMark the
  same as D3 but Disk SR 62 -> 65, SW 46 -> 42, 3D 72 -> 73; TOPBENCH 181 / 182 against D3's 184. To look at: the SW
  drop (I/O now waits for the pipe to empty - an IDE write is many port writes) and the TOPBENCH point (step 3's
  slow loads - read-modify-write, line crossings - lost the TLB's fast hit).
- Fixes after E1 (4 Dec), from the benchmark ROMs run test by test on both paths (sim/cpu_bench, cpu_bench_mem,
  cpu_bench_pm) and a video-memory ROM: (1) a read-modify-write's load (`rmw`) completes in the pipe on a dirty
  entry it may write (the write check of a store: U/S, R/W, CR0.WP) instead of always going slow - `add [m],r32`
  +33 % -> -14 % against the old path; (2) store-to-load forwarding in the pipe: the last store decided fast, for 8
  cycles; a load of exactly its address and size (and, a read-modify-write, at its CPL) takes its data in the check,
  no dcache re-read - PUSH / POP -12 % (real mode), PUSHF / POPF -11 %; not in the VGA window, dropped on a store's
  fault; (3) a load known slow at accept (the VGA window A0000-BFFFF, line crossings, alignment checks) goes to the
  old read port as it enters S, with no check cycle - a video -> RAM copy +12 % -> +2.9 % (TOPBENCH VidMem). Totals
  on the three ROMs: -8.0 % / -4.0 % / -5.5 % against the old path. Left: protected-mode PUSH / POP +19 % (the old
  path took the store's data from W while it waited there; the pipe's store leaves W at once - forwarding in A
  would match it), `add r32,[m]` +14 % and PUSHF / POPF +10 % in protected mode. The full suite passes with all
  three (lockstep 27/27, mp3dec trace, BIOS, FPU regress, x87irq, VGA latch). E2 (1 and 2, JTAG): TOPBENCH 185.
- Forwarding in A (5 Dec, core 2, `cf_*` / `a_cfwd`): the pipe's store leaves W in its first cycle, so W's own
  forward (a_fwd) no longer saw push -> pop. Core 2 keeps the last store the pipe took as fast (W's own, not x87 /
  system / VGA) for 8 cycles; a plain load in A of exactly its address and size, at its CPL, with no overlapping
  older store in X / W (checked on the registered address: the adder stays off A's readiness), takes its data with
  no read. Protected-mode PUSH / POP -16.5 %, PUSHF / POPF -9 % (benchmark ROM), real mode unchanged (its loads go
  out in the address cycle anyway). No area cost. Same day: a_fwd no longer forwards past a younger store in X
  (docs/KNOWN_ISSUES.md). E4f / E6b (JTAG): TOPBENCH 191 in clean DOS, as E3b (real mode).
- Testbench gap: no code fetches, TLB checks or flushes - where the three arbitration bugs were.
- Step 2a: `hw/rtl/cpu/cpu_mpadapt.v` puts core 2's unchanged read / write ports (held until done, sticky
  faults) on top of the pipe (`MEMPIPE` without `MEMPIPE_PORT`; core 2 has no second port then), so the pipe
  runs under the whole system's tests before core 2 changes. `MEMPIPE_PORT`: the pipe on the mp_* ports
  (step 2b).

## Why

On C4i, Winamp's Huffman decoder (`sim/cpu_bench/gen_mp3dec.py`, 915,981 instructions, checked against
QEMU) runs at CPI 1.72; a 486 is about 1.5. Its per-instruction trace (`+itrace_cyc`):

| kind | share of cycles | average cycles (486: 1) |
|---|---|---|
| load (`mov r,[m]`) | 28.4 % | 2.01 |
| PUSH | 11.2 % | 2.07 |
| store | 9.5 % | 2.03 |
| POP | 7.3 % | 2.56 |
| ALU | | 1.00 |

Memory operations spend 33 % of all cycles above one each. On the board (48 kHz MP3, C4i) the decoder is
80 % of the CPU and the Huffman code 42 %, with no idle time: dense VBR passages skip.

The cause is structural. Every level of the memory unit holds its request until a done comes back
(ao486's protocol): core 2 -> `cpu_memory` (read_do / write_do held) -> the line split -> `cpu_tlb`
(IDLE -> READ_CHECK -> IDLE: a new request every second cycle) -> `cpu_dcache` (dr_held / dw_held, the
write done a cycle late). M1, C13 and M2 were three shortcuts through it, each with its own bookkeeping in
core 2 (rd_hold, rd_orph, rdq_*, rd_accd, a_rdiss, rd2_hold, rd2_out, a_rdiss2, orph2, ...).

It is also the clock's problem: C4i's worst CPU paths include register -> address adder -> TLB ->
read-port choice (M2) -> dcache RAM address, 25 logic levels.

## The pipe

A new unit in `cpu_memory`, `cpu_mpipe`, takes one request per cycle, a load or a store, in program
order, and completes the common case two cycles later. Everything else falls back to the existing TLB
state machine and split logic (unchanged), with the pipe stalled.

```
        P1 (accept)                        P2 (check)
core -> address (linear), op, size  ->  TLB set (4 ways, registered)  -> load: data, done
        dcache set read (index 11:4)    dcache set (4 ways, from RAM)     store: line merged into the RAM
        TLB set read (LUT RAM, 15:12)   tag compare, page compare         (2nd port), write queue, done
```

- **Virtually indexed, physically tagged.** Each dcache way is 4 KB (256 sets x 16 bytes), so the set
  index (address bits 11:4) is inside the page: the set is read with the linear address in P1 while the
  TLB set is read too; P2 compares each way's tag with each of the TLB set's 4 pages (the C4 fast path,
  `m4`), so no serial TLB-then-cache step.
- **The RAM address does not wait for the decision.** In P1 the dcache read port always reads the set of
  the address on the request lines, unless the slow path owns the port (a registered condition). Whether
  the request is accepted (long logic in core 2) only decides whether P2's result is kept. This cuts the
  register -> adder -> ... -> RAM address path down to the adder's low 12 bits and one mux.
- **Fast case** (P2 completes): one line (`addr[3:0] + len <= 16`), not locked, no alignment check
  pending (`cr0_am && AC && CPL 3` and misaligned: slow), TLB hit (and dirty, for a store) with no
  permission fault, cacheable memory type, dcache hit for a load. A store needs no dcache hit (no write
  allocate): on a hit the merged line goes to the RAM's write port in P2; either way the write goes to the
  write queue (not full) and to the icache invalidation queue.
- **Slow case**: P2 hands the request to the old path (`tlbread_do` / `tlbwrite_do` into `cpu_tlb`, with
  the split for line crossings) and the pipe stops accepting until it is done. A request already accepted
  into P1 behind it is kept in P1 and replayed (its set re-read) - the core never re-sends.
- **Same-set hazard**: a store writing set S in P2 while P1 reads set S gives P1 the old line: P1 re-reads
  (one cycle). Different sets: no wait.
- **Order**: loads and stores enter in program order through one port, so a load never passes a store in
  the memory unit; the dcache and write queue see them in order.

### Registers and timing

- **S** (the request being checked) and **K** (a one-entry skid register). A request on the lines in
  cycle t that the pipe accepts goes to S at the end of t (its dcache set is read at that edge); in t+1
  S is checked: TLB set read from S's registered address (LUT RAM), both compares, load data out / store
  line written. So a load issued in t has its data in t+1 - today's fast-hit latency - and the pipe can
  accept again in t+1.
- **`mp_acc` comes from registers only** (`~slow && ~K.v && ~reread && ~yield`): whether S's check goes
  fast is known late in t+1 (RAM output -> compares), too late for core 2's advance logic. A request
  accepted in a cycle whose S check went slow lands in K; K goes to S (its set re-read) once the slow
  request is done. Core 2 never re-sends anything.
- **Stores are decided at accept.** W's address is registered, so in the accept cycle the pipe looks up the
  TLB set of `w_lin` (the C4 fast posted write does this today in the TLB's IDLE) and tells W at once
  whether the store is fast: TLB hit on a dirty entry, no permission fault, one line, not locked, no
  alignment check, write queue not near full. W commits the store in that cycle. In S the line is merged
  and written (on a dcache hit), the write queued, and the icache invalidation queued. A store that is not
  fast goes the slow way and W waits, as today.
- **Same-set hazard**: a store in S writing set X while the request accepted in that cycle pre-reads set X:
  that request is marked to re-read (one cycle; `mp_acc` low for a cycle, from a register).
- **The old state machines** (TLB walks, code translations, TLB checks, flushes, dcache refills, uncached
  reads) run only while the pipe is empty: the pipe yields (`yield`, registered) when the TLB has a code
  translation, check or flush waiting, and the TLB's IDLE accepts nothing while S or K is valid.

## Core 2 side

One request port, used by A (loads) and W (stores, at commit, still precise):

- **Loads issue from A** as soon as the address is known and the pipe accepts (`mp_acc`), and A moves on.
  The data comes back two cycles later (C13's W wait generalized: the destination register is marked
  pending; a younger instruction that needs it waits; forwarding from the pipe's result).
- **Stores issue from W** when they commit, and are posted: the pipe's accept is the store's completion as
  far as W is concerned (the store buffer goes away). A store's address comes from a register (w_lin), so
  the pipe decides it in P1, from the TLB set read there: a hit on a dirty entry with no permission fault,
  one line, no lock, no alignment check = accepted and done (no dcache hit is needed - no write
  allocate). Anything else goes the slow way at once and W waits for its done or fault, as today.
- **A load and an older store**: a load may go ahead of a store still in X or W when their page offsets
  (address bits 11:2, by dword, covering both sizes) differ - two linear addresses that map to the same
  physical address always share bits 11:0, so this catches every alias. Same dword: forward when address
  and size match exactly (C7), otherwise wait for the store. This replaces `ld_st_wait` (any store in X or
  W stops every load).
- **Port arbitration**: W's store (older) first, then A's load.
- **Faults**: a load's fault comes back with its tag and is taken when that instruction reaches W
  (a_pf / w_fault, as now).

What goes away: rd_hold, rd_orph, rdq_*, rd_accd, a_rdiss, rd_gap, the second port (read2_*, rd2_*,
a_rdiss2, orph2, a2_go), M1's write-check pre-read, the store buffer (sb_*), and most of a_ld_go /
a_src_haz / a_ea_haz / w_ready's memory terms.

## Steps

1. `cpu_mpipe` with its own testbench (random request streams against a reference model of memory + TLB:
   order, data, faults, hazards), not yet connected.
2. Connect it in `cpu_memory` beside the old ports; core 2's new load / store issue behind `MEMPIPE`.
   Same suite as every change: lockstep (24), the decoder lockstep with cycles, `sim/fpu/regress.sh`,
   x87irq, `sim/vga_latch`, the BIOS boot test.
3. Remove what `MEMPIPE` replaces once it is the default (done 5 Dec 2026, see the top).

Target: loads, stores, PUSH and POP at one cycle each when they hit - the decoder's 33 % of cycles above
one each; and the register -> RAM address path off the critical list.
