# TLB area (cpu_tlb, `TLB_LEAN`)

21 Nov 2026. hw/rtl/cpu/cpu_tlb.v: our TLB and page walker (its ports follow ao486's `tlb`, which it replaced:
docs/MEMORY_UNIT_SPEC.md sections 2 and 4). The aim: fewer slices in the board build (99.8 % of the slices used)
without slowing the hit path and without any change in behaviour.

## What the TLB already is

The TLB is **not** fully associative any more. ao486's `tlb` was (32 entries, a comparator per entry: 2,438
LUTs in build/ooc_ao486); cpu_tlb replaced it at checkpoint F with:

- 64 entries, **16 sets x 4 ways**, set = linear[15:12], tag = linear[31:16];
- tags and data in **LUT RAM** (asynchronous read, 4 x 41 bits x 16 = 112 LUTRAMs), so a lookup is four
  16-bit compares on the set's ways (no per-entry comparators);
- valid bits in flops (64), a round-robin pointer per set (16 x 2 flops), an invalid way first;
- an entry: physical page, PWT, PCD, R/W and U/S of PDE & PTE combined, "dirty" (the walk was for a write; a
  write hitting a clean entry drops it and walks, so the PTE's D bit gets set);
- no CR4: no 4 MB pages (PSE) and no global pages; every CR3 write is a flush-all (486). Nothing here changes that.

The lookup is combinational in the same cycle as the request (`look_a` = the incoming write address in IDLE,
for the fast posted write; else the latched `linear`), and its 4 candidate physical pages go straight to the
dcache's fast-hit compare (`dcache_fast_pages`). A block RAM (registered read) would fit the reads (accepted
in IDLE, looked up a cycle later in S_READ_CHECK on the latched `linear`: the index `n_linear[15:12]` is known a
cycle early), but not the fast posted write, which looks up the incoming `tlbwrite_address` (core 2's `w_lin`)
in its accept cycle: it would need the index from the core a cycle earlier (X -> W), or lose that cycle on every
store (store 2.7 -> 3.8 cycles, the fast write's gain). And the arrays are only 112 LUTRAMs: block RAM could save
those 112 LUTs at most, so it is not worth the change. LUT RAM is kept.

Board build C3gL3 (hier4.rpt) reports `tlb_inst` = 2,655 LUTs (2,543 logic + 112 LUTRAM), 384 FFs. Out of
context the same RTL is 1,172 LUTs (1,060 logic) and 430 FFs. The difference is logic of the neighbours that
synthesis (flatten "rebuilt", cross-boundary optimisation) put into tlb_inst: the LUTs inside tlb_inst in
build/ck_C3gL3/post_route.dcp are mostly named after core-2, memory-unit and dcache signals - `a_lin` (the AGU,
309), `x_tgt` (282), dcache `ctl` (217), `dw_addr` / `dw_data` / `dr_addr` (cpu_memory's held dcache requests,
262), `cr2` (105), `x_ar`, `a_ld`, `dr_bad1`, `smc_pend`, `ev_ret`, ... (about 1,500); the TLB's own signals
(`linear`, `val0..3`, `rr`, `tlbcode_physical`, `state`, ...) account for roughly 700. Only that part can be
shrunk here; the neighbours' logic stays wherever the tool puts it.

## TLB_LEAN: the same TLB with less logic

Cycle-for-cycle the same behaviour (same entries, same replacement, same states, same outputs whenever a
request is issued); only the structure differs:

1. **One dcache address for both ports.** At most one of `dcacheread_do` / `dcachewrite_do` is set in a cycle, so
   both get one address and one cache-disable: the lookup's physical address (`wr_phys` / `wr_cd`, already
   shared by the fast and checked write paths, and equal to the read's and the code translation's) or one of the
   three walk addresses (PDE, PTE, final access `{pte, linear[11:0]}`) with one `mt_uc`. The reference has two
   32-bit output muxes with 4-5 inputs each, each gated to 0 when idle, and `mt_uc` on each. The outputs are
   don't-cares while the `do` is low (cpu_memory muxes them with the `do` signals).
2. **`tlbcode_physical` loaded from `wr_phys`** (it is `code_phys` in S_CODE_CHECK).
3. **`dcache_fast_pages` ways 1-3 unmasked** with paging off (their hit bits are already 0 then; only way 0
   carries the linear page).
4. **Valid bits and replacement pointers in LUT RAM** (`vram`, `rr`: 16 x 4 and 16 x 2 bits, read and written
   at `look_set`) plus a 16-bit `stale` vector: a flush-all (and reset) sets every set's stale bit instead of
   clearing 64 valid flops; an entry is valid iff its bit is set and its set is not stale; the first fill of a
   stale set writes the set's valid bits as "only the new way" and clears the stale bit. INVLPG (IDLE), the
   clean-entry drop (a *_CHECK state) and the fill (S_LOAD_PTE_END) are in different states, so one write port
   at one address (`look_set`, which equals linear[15:12] outside IDLE) serves all of them. The fill's set index
   is `look_set` too (the reference decodes `linear[15:12]` a second time).
   Difference: the round-robin pointers are not cleared by `rst_n` (LUT RAM has no reset; they start at 0 at
   configuration). They only choose which valid entry is replaced; not visible to software (a TLB entry whose
   PTE changed without INVLPG / CR3 write is architecturally undefined anyway).

The hit path keeps its structure (and got shorter, see the numbers): tag RAM read and compare, `h0..h3`; the valid bit is now a LUT RAM read in parallel
with the tag read (was a 16:1 flop mux) AND-ed with a 16:1 mux of `stale`.

Not done (possible later):
- 128 entries (32 sets x 4) cost no more LUT RAM (a RAM32M is 32 deep, the 16-deep arrays use half of it); with
  `TLB_LEAN` the valid bits are in LUT RAM too, so it would cost a few LUTs (5-bit index, 15-bit tag) and the
  32-entry `stale` vector. A hit-rate gain for Windows 95; not an area saving.
- The four CR2 / error-code registers (192 FFs): core 2 leaves `tlb_check_pf_cr2` unconnected (pruned in the
  board build); the read / write / code ones are needed separately.

## Numbers (out of context)

cpu_tlb alone, xc7a100tcsg324-1, `synth_design -mode out_of_context`, opt / place / phys_opt / route, 20 ns
clock, input and output delays 0 (each port path gets the whole 20 ns, so the slacks compare the two versions,
not the board). Script: create_clock + report_timing on `tlbwrite_address` -> dcache request outputs (the fast
posted write), -> `dcache_fast_hits` / `dcache_fast_pages` (the fast read), `linear` -> anything (the checked
lookup).

| | reference (default) | `TLB_LEAN` | |
|---|---|---|---|
| LUTs | 1,172 | **706** | -466 (-40 %) |
| of which logic | 1,060 | 588 | |
| of which LUT RAM | 112 | 118 | (+6: `vram`, `rr`) |
| FFs | 430 | **342** | -88 (64 valid + 32 round-robin flops -> 16 stale flops) |
| block RAM | 0 | 0 | |
| WNS (all paths) | +2.43 ns | +5.19 ns | |
| fast write: `tlbwrite_address` -> `dcachewrite_cache_disable` | 13.98 ns, 13 levels | 11.59 ns, 11 levels | |
| fast read: -> `dcache_fast_hits` | 12.41 ns, 10 levels | 10.01 ns, 8 levels | |
| checked lookup: `linear` -> dcache cache-disable | 15.14 ns, 13 levels | 12.86 ns, 11 levels | |
| worst reg -> reg (-> `tlbcode_physical` CE) | 15.08 ns | 13.54 ns | |

A first try with the entry arrays written at `look_set` (the same expression as the read address) made Vivado
map them to single-port RAM (one LUT per bit: 166 LUT RAMs); they are written at `linear[15:12]` (same value
there) to keep simple dual-port RAM32M packing.

In the board build the saving should be about the same ~460 LUTs / ~90 FFs (the neighbours' logic placed in
tlb_inst does not change), i.e. roughly 115-150 slices of the 99.8 %. To be confirmed by a board build.

## Tests (21 Nov 2026)

New directed test `tools/lockstep/directed/c2_tlb_sets.S` (run: `tools/lockstep/run.sh
tools/lockstep/directed/c2_tlb_sets.S real`): 32 pages that all fall into TLB set 0, read / written so the set's
4 ways are replaced all the time (the random modes' paged window is 16 pages in 16 different sets, so they
hardly ever replace an entry),
INVLPG after a PTE change, flush-all (CR3 write) followed by a fill of another page of the same set and then the
remapped page, a full set at a flush-all, writes to clean entries (D-bit walk), A / D bits cleared and set
again, a not-present page and a read-only page with WP = 1 (#PF handler fixes them). It catches two seeded
`TLB_LEAN` bugs (a fill into a stale set keeping the other ways' old valid bits; INVLPG not clearing).

Lockstep against QEMU (`export DEFINES="OWN_CORE OWN_CORE2"`, plus `TLB_LEAN`; the `OWN_*` defines were removed
with ao486 on 1 Dec 2026 - core 2 is now the only core, so today only `TLB_LEAN` is given), the 24 directed tests
(each in `real` mode, the four `c2_x87_*` in `pm32`) and 5 seeds of each random mode (`tools/lockstep/batch.sh MODE
1 5 DIR` for pm32p sys ring3 v86 pm16 smc pm32 real), plus pm32p / sys / ring3 / v86 seeds 6-10 with `TLB_LEAN`:
all MATCH with both TLBs except `c2_x87_pc0` (x87 precision control: diverges identically with both, from the FPU
work in progress in hw/rtl/fpu - not the TLB). One run of pm32p seed 5 with the default TLB diverged once (a REP
OUTSD that page-faults on its second element retired one record early) and matched on two reruns of the same
program with the same RTL (default and lean); not reproduced, noted here in case it comes back.

Whole-system BIOS simulation (`sim/sysbios`, `make run DISK=test DEFINES="L2_CACHE OWN_CORE OWN_CORE2 OWN_IDE"` and
the same with `TLB_LEAN`; today `DEFINES=L2_CACHE`): PASS with both, **the same 279,181,558 cycles** (the lean TLB
is cycle-identical).
