# ao486 memory unit: behavioural specification

> Status (1 Dec 2026): ao486 is no longer in the design (docs/AO486_REMOVAL.md). This file is the contract our
> memory unit was built against: `hw/rtl/cpu/cpu_memory.v`, `cpu_tlb.v`, `cpu_icache.v`, `cpu_dcache.v` keep the
> ports described here and replaced ao486's `memory`, `tlb`, `icache` and `dcache` one at a time; their headers list
> where they differ on purpose (by the bug numbers of section 8). The `m/`, `ag/`, `p/` file references are to
> ao486's sources, which left the tree with it (`third_party/ao486` before commit cbbeff8).

This describes the `memory` module (`third_party/ao486/rtl/ao486/memory/memory.v`) as it
was in this tree, including the local patches (posted writes in the TLB, the 4-entry write
buffer, always write-through, uncached A0000-BFFFF, icache-invalidation overflow flush).
It is written so a replacement can match it at the module's ports. Where a `SCRIPT`
comment and its `autogen/` file disagree, the autogen file is what runs and is what is
described here.

Path abbreviations: `m/` = `rtl/ao486/memory/`, `ag/` = `rtl/ao486/autogen/`,
`p/` = `rtl/ao486/pipeline/`. All under `third_party/ao486/`.

Conventions:
- There is one clock (`clk`) and one asynchronous active-low reset (`rst_n`). "Cycle N"
  means the Nth rising edge window. "Comb." means combinational: the output depends on
  inputs in the same cycle.
- "Registered pulse" means a flop that is high for exactly one cycle.
- `x_do`/`x_done` port pairs inside the unit are joined by `link_*` modules. A link passes
  the request through combinationally, latches it while it is waiting, and returns `done`
  either combinationally (`link_dcacheread`, `link_readline`, `link_readburst`,
  `link_readcode`) or one cycle late (`link_dcachewrite`, `link_writeline`:
  `done_delayed`, m/link_dcachewrite.v:91-97, m/link_writeline.v:79-86). Requesters inside
  the unit raise their `*_do` for only one cycle (the link holds it), except where stated.

---

## 1. Structure

```
 read  port --> memory_read --+
 write port --> memory_write -+--> tlb (+ tlb_regs, tlb_memtype) --> dcache --+--> avalon_mem --> avm_*
 tlbcheck / tlbflush* ------- +        ^                              |       |
 prefetch_control <-tlbcode--- +        |                     dcache_to_icache |
   ^      |                                                   fifo (32)       |
 prefetch | icacheread --> icache ----------------------------------------- readcode
   |                         |
   +---- prefetched <--------+--> prefetch_fifo --> prefetchfifo_accept_*
```

- `tlb` is the only path to the data cache. It serves one request at a time, from a single
  state machine (m/tlb.v:158, 245-262). All data reads, data writes, TLB checks, page walks
  and code translations are serialised through it.
- `dcache` serves one request at a time (m/dcache.v:126-132).
- `avalon_mem` is the only Avalon master and runs one bus transaction at a time
  (m/avalon_mem.v:159-315).
- Code fetch uses `prefetch` (linear pointer + CS limit), `prefetch_control` (holds one
  translation), `icache` and `prefetch_fifo`.

Request priority inside the TLB when it is idle (ag/tlb.v:74-77, m/tlb.v:438-504):
1. `tlbflushsingle_do`
2. `tlbflushall_do` or a deferred flush-all
3. write #AC check, then write
4. `tlbcheck`
5. read #AC check, then read
6. code translation (`tlbcoderequest`)

The idle state only counts as idle when no posted write is outstanding:
`cond_0 = state == STATE_IDLE && ~wpost_busy` (ag/tlb.v:2). Section 2.2 explains this.

Avalon priority when `avalon_mem` is idle (m/avalon_mem.v:176-240): write buffer
(`writeburst`) first, then `writeline` (line write-back), then uncached data read
(`readburst`), then data line fill (`readline`), then code read (`readcode`).

---

## 2. Port groups: handshake protocol

### 2.1 Read (`read_do`, `read_done`, `read_page_fault`, `read_ac_fault`, `read_cpl`, `read_address`, `read_length`, `read_lock`, `read_rmw`, `read_data`)

Implemented by `memory_read` (m/memory_read.v, ag/memory_read.v).

**Start.** A request is taken in IDLE when
`read_do && ~read_done && ~rd_reset && ~read_page_fault && ~read_ac_fault`
(ag/memory_read.v:3). `tlbread_do` goes high in that same cycle (comb.,
ag/memory_read.v:64-68). The state moves to FIRST_WAIT.

**Holding.** In FIRST_WAIT and SECOND, `tlbread_do` stays high every cycle
(ag/memory_read.v:66-67). It does not depend on `read_do`. A request cannot be withdrawn:
dropping `read_do` after acceptance has no effect. The request completes anyway, and it
still produces `read_done`. In FIRST_WAIT `tlbread_address = read_address` and
`tlbread_length = length_1` are taken live from the port (ag/memory_read.v:69-77). The
TLB latches the address at its own acceptance (m/tlb.v:489), but it reads
`tlbread_length` live in later states (ag/tlb.v:328, 334-336). The caller must therefore
hold `read_address`, `read_length`, `read_cpl` and `read_rmw` stable until done.
`read_lock` is passed on but ignored (m/tlb.v:416).

**Splitting.** A read that crosses a 16-byte boundary is split into two TLB requests
(m/memory_read.v:102-108):
- `length_1 = min(read_length, 16 - read_address[3:0])`, `length_2 = read_length - length_1`.
- Part 2 goes to `{read_address[31:4],4'b0} + 16` with `length_2`. Both are latched in IDLE
  (ag/memory_read.v:16-21).

Part 2 is issued after part 1 completes (STATE_SECOND, m/memory_read.v:215-230). A page
crossing is a special case of a line crossing. Each part is translated separately, so a
page fault on part 2 happens after part 1 has been read.

**Done.** `read_done` is a registered pulse, one cycle long. It is set in the cycle after
`tlbread_done` of the last part (ag/memory_read.v:33-37) and cleared in the next IDLE cycle
(ag/memory_read.v:34). `read_data` is registered at the same edge and holds until the next
completed read (ag/memory_read.v:22-25). Back-to-back requests: in the cycle `read_done=1`
the state is IDLE, but `~read_done` blocks a new start (ag/memory_read.v:3). The earliest
next start is therefore the cycle after `read_done`.

**Faults.**
- `read_page_fault` and `read_ac_fault` are registered. They are set in the cycle after
  the TLB's `tlbread_page_fault`/`tlbread_ac_fault`, unless `reset_waiting` is set. They
  stay sticky until `rd_reset` (m/memory_read.v:134-144).
- On a fault the state returns to IDLE without `read_done` (ag/memory_read.v:28, 31).
- `read_done` and `read_page_fault` are never both raised for one request.
- The TLB's own `read_pf` is a one-cycle pulse (cleared in TLB IDLE, ag/tlb.v:58-59).
  `read_ac` in the TLB is sticky until `rd_reset` (m/tlb.v:360-364, ag/tlb.v:188-190).

**`rd_reset` mid-request.**
- `reset_waiting` is set if `rd_reset` arrives while state != IDLE, and cleared in IDLE
  (m/memory_read.v:128-132).
- With `reset_waiting` set, the request still runs to completion in the TLB and dcache
  (including part 2 of a split read; ag/memory_read.v:29 does not look at
  `reset_waiting`). `read_done` and `read_data` are then suppressed
  (ag/memory_read.v:8, 11).
- Faults that arrive while `reset_waiting` is set are not latched.
- A `tlbread_retry` while `reset_waiting` is set ends the request (ag/memory_read.v:5, 10).
- `rd_reset` itself clears `read_page_fault`/`read_ac_fault`, and the TLB's `read_pf` and
  `read_ac` (m/tlb.v:356, 362). It blocks TLB acceptance of a new read for that cycle
  (ag/tlb.v:10, 13).

**Retry.** `tlbread_retry` without `reset_waiting` is ignored by `memory_read`. It stays
in FIRST_WAIT/SECOND with `tlbread_do` high, and the TLB re-accepts the request from
scratch (section 4.6).

**Pipeline use.** p/read.v:568-575 raises `read_do` only while `~read_done`,
`~read_page_fault`, `~read_ac_fault` and `~rd_one_mem_read`. `read_cpl` is forced to 0 for
system (descriptor/TSS) reads (p/read.v:545).

### 2.2 Write (`write_do`, `write_done`, `write_page_fault`, `write_ac_fault`, `write_cpl`, `write_address`, `write_length`, `write_lock`, `write_rmw`, `write_data`)

Implemented by `memory_write` (m/memory_write.v, ag/memory_write.v).

**Start.** A request is taken in IDLE when
`write_do && ~wr_reset && ~write_page_fault && ~write_ac_fault` (ag/memory_write.v:5).
`tlbwrite_do` goes high comb. in that cycle. FIRST_WAIT and SECOND hold `tlbwrite_do`
high regardless of `write_do`, so a write cannot be withdrawn.
- `tlbwrite_address`, `tlbwrite_length` and `tlbwrite_data` are live from the port in
  FIRST_WAIT (ag/memory_write.v:60-74).
- The TLB uses `tlbwrite_data` and `tlbwrite_length` live in WRITE_CHECK, LOAD_PTE_END and
  WRITE_WAIT_START (ag/tlb.v:342-347, 380-385).
- The caller must hold `write_*` stable until `write_done`.

**Splitting** is the same as for reads (m/memory_write.v:102-108).
- Part 2 data is `{8'd0, buffer}`. `buffer` is latched in IDLE (ag/memory_write.v:15-19):
  `write_data[31:8]` if `length_1==1`, `{8'd0,write_data[31:16]}` if 2, and
  `{16'd0,write_data[31:24]}` otherwise. For `length_1==3` the selection is correct,
  because `length_2` is then 1. `length_1 == 4` cannot split.
- A page-crossing write is first checked on both pages by the TLB (WRITE_DOUBLE,
  section 4.7).

**Done.** `write_done` is **combinational**: it is high in the same cycle as the TLB's
`tlbwrite_done` for the last part (ag/memory_write.v:51-54). The pipeline drops
`write_do` comb. on `write_done` (p/write.v:603). The state returns to IDLE at the next
edge.

**Posted writes (local patch).** The TLB reports done one cycle after it hands an ordinary
write to the dcache, without waiting for the dcache.
- `wpost_now = WRITE_CHECK && translation ok && no fault && not WRITE_DOUBLE && ~tlbwrite_lock`
  (m/tlb.v:1090).
- On `wpost_now` the TLB goes straight to IDLE (ag/tlb.v:87), `wpost` and `wpost_done` are
  set, and `tlbwrite_done = wpost_done` in the next cycle (ag/tlb.v:355-358).
- Until the dcache's (one-cycle-delayed) `dcachewrite_done` arrives, `wpost_busy` keeps the
  TLB from starting anything (m/tlb.v:398-411, ag/tlb.v:2). `wpost_busy` is
  `(wpost && ~dcachewrite_done) || wpost_done`.
- Writes that need a page walk, the WRITE_DOUBLE path, and locked writes are not posted.
  They complete through STATE_WRITE_WAIT: `tlbwrite_done` is raised when the delayed
  `dcachewrite_done` arrives (ag/tlb.v:357).

**Faults.**
- `write_page_fault = tlbwrite_page_fault || page_fault` and
  `write_ac_fault = tlbwrite_ac_fault || ac_fault` are combinational ORs with sticky
  latches (m/memory_write.v:98-100, 123-133). They rise in the cycle the TLB's registered
  `write_pf`/`write_ac` rises, which is one cycle earlier than the read-side equivalents.
- The latches clear on `wr_reset`.
- TLB `write_pf` is a one-cycle pulse (ag/tlb.v:67-68). TLB `write_ac` is sticky until
  `wr_reset` (m/tlb.v:372-376).

**`wr_reset` mid-request.**
- `reset_waiting` suppresses `write_done` (ag/memory_write.v:8, 13) and fault latching.
- The write is not cancelled. A write already in FIRST_WAIT or SECOND is still performed,
  including part 2 of a split write. Its data, length and part-1 address are whatever
  the port presents at that time (live, see above).
- There is no retry for writes.
- `wr_reset` blocks TLB acceptance of a new write in that cycle (ag/tlb.v:5, 8).
- `wr_reset` comes only from `exc_wr_reset` (p/pipeline.v:374).

**Pipeline use.** `write_cpl` is 0 for system writes and the new-stack DPL for
inter-level pushes (p/write.v:565-568). `write_rmw` and `write_lock` are passed on.
`tlbwrite_rmw` is unused (m/tlb.v:416). `write_lock` only disables posting.

### 2.3 TLB check (`tlbcheck_do`, `tlbcheck_done`, `tlbcheck_page_fault`, `tlbcheck_address`, `tlbcheck_rw`)

This is a translation-plus-protection probe with no data access. The execute stage uses
it in task switches (ag/execute_commands.v:436-443, 1000-1018):
- with `rw=0` on the new TSS base and base+limit;
- with `rw=1` on the GDT descriptor bytes and the old TSS fields.

**Behaviour.**
- Accepted in TLB IDLE when `~exe_reset && tlbcheck_do && ~tlbcheck_done && ~check_pf`
  (ag/tlb.v:9).
- It always runs as supervisor: `su=0` (m/tlb.v:467). `rw = tlbcheck_rw`, and `wp` is
  latched from `cr0_wp`.
- On a TLB hit (or PG=0) it finishes in CHECK_CHECK (m/tlb.v:655-689).
- On a miss it does a full walk, *including* writing A (and D if `rw`) bits and installing
  the TLB entry (section 4).

**Done.** `tlbcheck_done` is a registered pulse: set at the end of CHECK_CHECK
(ag/tlb.v:181) and cleared in the next idle cycle (ag/tlb.v:180).
- After a walk, the walk returns to IDLE without setting `tlbcheck_done`
  (LOAD_PTE_END: ag/tlb.v:106). The execute stage keeps `tlbcheck_do` high, so the TLB
  re-accepts it, hits, and only then pulses done.

**Fault.** `tlbcheck_page_fault = check_pf` is registered and sticky until `exe_reset`
(m/tlb.v:348-352).

**`exe_reset` mid-request.** There is no `reset_waiting` for checks. An in-flight check
runs to completion and can still:
- pulse `tlbcheck_done`;
- set `check_pf` after `exe_reset` has gone low (see bug list B5).

### 2.4 `tlbflushsingle_do` / `tlbflushsingle_done` / `tlbflushsingle_address`

INVLPG (execute stage, ag/execute_commands.v:642-646).
- `tlbflushsingle_done` is **combinational** and high in any TLB idle cycle (`cond_0`)
  while `tlbflushsingle_do` is high (ag/tlb.v:402-404).
- Every entry whose tag equals `tlbflushsingle_address[31:12]` is cleared at that edge.
  The tag compare ignores the valid bit (m/tlb_regs.v:413).
- The caller holds `do` until `done` (ag/execute_commands.v:760).
- An in-flight TLB operation is never interrupted: the flush waits for idle.
- `prefetch_control`'s latched code translation is not affected (section 4.9).

### 2.5 `tlbflushall_do`

Has no `done`. It comes from the write stage on MOV CR3, MOV CR0/LMSW changing
PE/WP/PG, and a task switch that changes CR3 (ag/write_commands.v:1410-1414).
- If the TLB is idle and no flush-single is requested, all 32 entries and the PLRU are
  cleared at that edge (ag/tlb.v:338-340, m/tlb_regs.v:561, 597-628).
- If the TLB is busy (`~cond_0`), `tlbflushall_do_waiting` is set and the flush happens at
  the next idle cycle with top-but-one priority (m/tlb.v:384-388).
- An in-flight walk completes and installs its entry first; the deferred flush then
  removes it.
- See bug B6: a flush-all that coincides with a flush-single in an idle cycle is dropped.

### 2.6 `invdcode_do` / `invdcode_done`

Clears the icache. `icache_flush_do = invdcode_do || icache_inv_overflow`, and
`invdcode_done = icache_flush_done && invdcode_do` (m/memory.v:671-674).
- The icache, when IDLE with `icache_flush_do`, starts nothing else (m/icache.v:305).
- The control RAM runs STATE_INVD for 256 cycles (counter 0..255) when the icache is IDLE
  (m/icache.v gating at the `icache_control_ram` instance, m/icache_control_ram.v:126-146).
- `done` is comb. in the cycle the counter is 255. The next cycle, `after_invalidate`
  forces the control output to 0 (m/icache_control_ram.v:72).
- The execute stage holds `do` until a registered copy of `done` is set
  (ag/execute_commands.v:6, 981-984). Used by INVD and WBINVD.

### 2.7 `invddata_do` / `invddata_done`

Clears all dcache valid/dirty bits **without write-back**.
- Taken when the dcache is IDLE (m/dcache.v:292). The dcache does nothing else while it is
  IDLE with `invddata_do` (m/dcache.v:383-385).
- 256 cycles. `done` is comb. at counter 255 (m/dcache_control_ram.v:211-219).
- Queued write-buffer entries are not touched; they still reach memory.

### 2.8 `wbinvddata_do` / `wbinvddata_done`

Walks the 1024 way-slots (256 sets x 4 ways, `wbinvd_counter`).
- Every line with control bits `11` (valid and dirty) is written back as a 4-beat
  `writeline` and waits for its delayed done.
- After way 3 of each set, that set's control word is cleared.
- `done` is comb. on the last slot (m/dcache_control_ram.v:191-203, 224-264). It takes at
  least 1024 cycles.
- Because every written line is marked dirty even though writes are always write-through
  (section 5.3), WBINVD rewrites every line that was ever written since its fill.

### 2.9 Prefetch and fetch side (`prefetch_cpl`, `prefetch_eip`, `cs_cache`, `prefetchfifo_accept_do`, `prefetchfifo_accept_data`, `prefetchfifo_accept_empty`)

**Inputs.** `prefetch_eip` and `cs_cache` are sampled **only on `pr_reset`**:
- `linear <= cs_base + prefetch_eip`;
- `limit <= (cs_limit >= eip) ? cs_limit - eip + 1 : 0` (m/prefetch.v:82-90).

`cs_base = {cs_cache[63:56], cs_cache[39:16]}`. `cs_limit` is
`{cs_cache[51:48],cs_cache[15:0]}`, scaled by 4K (`...,12'hFFF`) when the G bit
(`cs_cache[55]`) is set (m/prefetch.v:65-66).

Reset values are `linear = FFFFFFF0h` and `limit = 16` (startup_default.v:121-122).

`prefetch_cpl` is used live, only to form `su = (cpl==3)` for the next code translation
(m/prefetch.v:69). There is no operand/address-size handling in the prefetcher:
- `linear` is a plain 32-bit pointer that only advances.
- 16-bit IP wrap is not modelled. A 16-bit segment with limit FFFFh produces a limit fault
  at offset 10000h.
- The pipeline supplies a masked `br_target` for 16-bit branches (p/pipeline.v:590).

**Pointer advance.** On every `prefetched_do` from the icache:
- `length = min(limit, prefetched_length)`;
- `linear += length` and `limit -= length` (m/prefetch.v:75, 84, 90).

`prefetch_length = min(limit, 16)` (m/prefetch.v:73). When `limit` reaches 0,
`prefetchfifo_signal_limit_do` writes one limit-fault entry; it is written once per
`pr_reset` (m/prefetch.v:77, 92-96).

**Accept interface.** The FIFO is 16 entries of 136 bits (m/prefetch_fifo.v:92-108).
- `prefetchfifo_accept_data` is the low 68 bits of the head entry, or, after the low half
  was accepted and the high half's length is non-zero, the latched high half
  (`second_processing`) (m/prefetch_fifo.v:59-87).
- `prefetchfifo_accept_empty = fifo empty && ~second_processing`.
- `prefetchfifo_accept_do` pops the low half (or the whole entry when its high length is 0)
  or consumes the latched high half. It is comb. on the head (the LUT FIFO's `q` is
  asynchronous, common/simple_fifo.v).
- The fetch stage never accepts a fault entry (p/fetch.v:83). A fault entry stays at the
  head until `pr_reset`.
- `pr_reset` clears the FIFO (`sclr`) and `second_processing` at that edge. A write
  presented in the same cycle is lost.

### 2.10 Page-fault outputs (`tlb_{code,check,write,read}_pf_cr2`, `tlb_*_pf_error_code`)

Four independent registered pairs. Each is written only when a fault of its kind is
detected, and keeps its value otherwise (ag/tlb.v:119-128, 140-149, 164-168, 183-203).
CR2 is always the latched `linear` of the faulting TLB request (section 4.5). The error
code is `{13'b0, U/S, W/R, P}` (section 4.5).

### 2.11 Stage resets (`pr_reset`, `rd_reset`, `exe_reset`, `wr_reset`)

Sources: `pr_reset = wr_req_reset_pr | br_redir`, where `br_redir` is the decode-stage
static branch prediction; `rd_reset = exc_rd_reset | wr_req_reset_rd`;
`exe_reset = exc_exe_reset | wr_req_reset_exe`; `wr_reset = exc_wr_reset`
(p/pipeline.v:369-374). `pr_reset` is therefore frequent (every predicted-taken branch).

| reset | effect inside `memory` |
|---|---|
| `pr_reset` | `prefetch`: reload linear/limit, clear `limit_signaled`. `prefetch_fifo`: clear. `prefetch_control`: go back to TLB_REQUEST, no new code request in that cycle (ag/prefetch_control.v:3-4). `icache`: `reset_waiting` if busy; a hit in CHECK, or partial data in READ, is not pushed and `prefetched_do` is not raised (m/icache.v:389, 428). A line fill already on the bus still completes **and is installed** (ag/icache.v:115-117, 144-148: the write enables are not gated by the reset, unlike the SCRIPT). `tlb`: clear `code_pf`; set `pr_reset_waiting` if the TLB is not idle (m/tlb.v:378-382). A code translation in CODE_CHECK is dropped (m/tlb.v:700-702). A code page walk still completes but raises no fault and no `tlbcode_do`. It installs the TLB entry if no A-bit write is needed; otherwise it retries (section 4.6). |
| `rd_reset` | see 2.1 |
| `exe_reset` | clears `check_pf`; blocks a new check in that cycle (2.3) |
| `wr_reset` | see 2.2 |

### 2.12 `pipeline_after_read_empty`, `pipeline_after_prefetch_empty`

Used only by the page-walk retry rule (section 4.6, ag/tlb.v:40-41).
- `pipeline_after_read_empty = rd_is_front`: the read-stage instruction is the oldest in
  the machine.
- `pipeline_after_prefetch_empty` = decode idle and prefetch FIFO empty for at least 3
  cycles (p/pipeline.v:287-299).

### 2.13 `dcache_busy`

`dcache_busy = (dcache state != IDLE) || (write buffer not empty) || wpost`
(m/memory.v:665, m/dcache.v:149).

`avalon_io` only starts an I/O read or write while `dcache_busy == 0` (ag/avalon_io.v:3-4).

It does **not** cover:
- the TLB state machine (lookups or walks in progress);
- `avalon_mem` still transmitting the last write burst after it popped the write buffer
  (the pop happens when the burst is *accepted*, m/avalon_mem.v:176-190,
  ag/avalon_mem.v:204-206);
- code fetches.

### 2.14 Avalon master (`avm_*`)

See section 6. All `avm_*` outputs are registered. Only one transaction is outstanding at
a time.

---

## 3. Data formats

### 3.1 `read_data` (64 bits)

Byte *i* of the result is at `read_data[8i+7:8i]` and corresponds to `read_address + i`
(little-endian, right-aligned).
- `read_length` is 1..8.
- The pipeline uses `read_data[31:0]` (`read_4`) or all 64 bits (`read_8`)
  (p/read.v:577-578), with width taken from the instruction.
- Bytes at and above `read_length` are **not masked**. A replacement that wants
  bit-identical upper bytes must reproduce them as follows.

Single-part read (no 16-byte crossing), value of `tlbread_data = dcacheread_data`
(m/tlb.v:209):
- Cache hit or line fill: `read_from_line` gives line bytes from offset `address[3:0]`
  upward, zero-filled past the end of the 16-byte line (m/dcache_read.v:45-61). For
  example, a 1-byte read at offset 0 returns the 8 bytes `line[63:0]`.
- Uncached read (cache disabled and miss): `read_from_burst` gives the bytes of the
  `{bus_2,bus_1,bus_0}` registers starting at `address[1:0]` (m/dcache_read.v:76-79).
  Only the first `readburst_dword_length` dwords are fresh. The rest hold whatever
  `avalon_mem` last left there: older read data, or write staging data, because `bus_0`
  is shared with write bursts (m/avalon_mem.v:186, 200).

Two-part read: `read_data = merged` (m/memory_read.v:117-124).
- The low `length_1` bytes come from part 1. `buffer` holds part 1's `tlbread_data[55:0]`.
- Part 1 is at most 7 bytes when a split happens.
- The bytes above come from part 2's `tlbread_data`, which starts at offset 0 of the next
  line.
- With cached data, all 8 result bytes are therefore real memory bytes.

### 3.2 `write_data` / `write_length`

`write_length` is 1..4 bytes. Byte *i* = `write_data[8i+7:8i]` goes to `write_address + i`.
Bytes above `write_length` are ignored, because the byte enables are generated from the
length (m/dcache_write.v:45-75). Values 0 and 5..7 are not used by the pipeline, and their
behaviour is undefined (the line-merge default case is "offset 12, length 4",
m/dcache_write.v:77-140).

### 3.3 `prefetchfifo_accept_data` (68 bits)

`[67:64]` = byte count or fault code; `[63:0]` = bytes, first byte in `[7:0]`.
- Count 1..8: that many valid code bytes at the current fetch position.
- `4'd15` = `PREFETCH_GP_FAULT`: CS limit reached. The data field is 0.
- `4'd14` = `PREFETCH_PF_FAULT`: code page fault. The data field is 0. CR2 and the error
  code are in `tlb_code_pf_*`.
- The fetch stage treats any value >= 9 (`PREFETCH_MIN_FAULT`) as a fault
  (defines.v:57-59, p/fetch.v:65-68).

How entries are made (m/icache_read.v):
- **icache hit**: one 136-bit FIFO entry `{len_hi, data_hi, len_lo, data_lo}`
  (m/icache_read.v:71-87). `data_lo` = line bytes from `address[3:0]` (up to 8).
  `data_hi` = the following up to 8 bytes. `len_lo = min(8, 16-offset, length)` and
  `len_hi = min(remaining, length - 8)`, where `length = icacheread_length`.
  `prefetched_length = 16 - address[3:0]` (m/icache.v:397). The prefetcher clips it with
  the limit (m/prefetch.v:75).
- **line fill or uncached fetch**: one entry per arriving dword with useful bytes, low
  half only (`prefetch_partial`, m/icache_read.v:89-93). `len = min(bytes of this dword
  at or after the fetch address, remaining length)`, data right-aligned
  (`read_data[31:24]` for 1 byte, and so on). Up to 4 entries per fill.
  `prefetched_length` = the same count (m/icache.v:439).
- **limit fault**: `{68'b0, 4'd15, 64'b0}`, written when `limit == 0` and not yet
  signalled (m/prefetch_fifo.v:103). It is always after the last valid byte, because
  `limit` only reaches 0 after those bytes were pushed.
- **page fault**: `{68'b0, 4'd14, 64'b0}` (m/prefetch_fifo.v:104), written once. The TLB
  then refuses further code requests while `code_pf` is set (ag/tlb.v:14), until
  `pr_reset`.

Because the limit is checked before translation, a limit that ends exactly at a page end
yields the GP entry and no translation of the next page. A limit that runs into an
unmapped page yields the PF entry. Bug B1 covers the limit arithmetic.

---

## 4. Paging

### 4.1 TLB organisation

- 32 entries, fully associative (m/tlb_regs.v:89-120).
- Entry layout: `[19:0]` linear page, `[39:20]` physical page, `[40]` PWT, `[41]` PCD,
  `[42]` valid, `[43]` combined R/W (`pde[1] & pte[1]`), `[44]` combined U/S
  (`pde[2] & pte[2]`), `[45]` "dirty" (m/tlb_regs.v:69-81, 446).
- `[45]` is set to the `rw` of the access that caused the walk (m/tlb_regs.v:446). It is
  not the PTE's D bit.
- Lookup (`translate_do`) is combinational on the latched `linear` (m/tlb_regs.v:276-342).
- `translate_valid = valid && (~rw || entry_dirty)` (m/tlb_regs.v:269). A write-intent
  lookup (`rw=1`) that hits an entry with `[45]=0` is a miss, **and that entry is flushed**
  in the same cycle (m/tlb_regs.v:266, 413). The walk then sets the PTE's D bit.
- Allocation goes to the lowest-numbered invalid entry (the `ena` chain,
  m/tlb_regs.v:344-379). When all 32 are valid (`full`, m/tlb_regs.v:377), a 31-node tree
  PLRU picks the victim (m/tlb_regs.v:450-459, 554-594).
- The PLRU is updated on every hit (`sel`) and every allocation. It is cleared by
  flush-all (m/tlb_regs.v:561).
- There is no global bit and no 4 MB pages (PDE bit 7 is ignored). Entries are written
  even for PCD pages (m/tlb.v:874).

### 4.2 Request acceptance (TLB IDLE, m/tlb.v:431-505)

Each request latches `linear`, `su`, `rw` and `wp = cr0_wp`:

| type | su | rw | target state |
|---|---|---|---|
| write | `cpl==3` | 1 | WRITE_CHECK |
| check | 0 | `tlbcheck_rw` | CHECK_CHECK |
| read | `cpl==3` | `tlbread_rmw` | READ_CHECK |
| code | `prefetch_cpl==3` | 0 | CODE_CHECK |

`cr0_pg`, `cr0_cd`, `cr0_nw`, `cr3`, `cr0_am` and `acflag` are used **live** in every state.

### 4.3 Alignment check (#AC)

This check runs in IDLE, *before* translation, and also when paging is off
(m/tlb.v:447-451, 475-479). The #AC fault is raised when all of these hold:
- `cr0_am && acflag && cpl == 3`;
- `length_full == 2 && addr[0]`, or `length_full == 4 && addr[1:0] != 0`.

`length_full` is the full (unsplit) length from the port. Lengths 1, 3, 5-8 are never
checked. Part 2 of a split access has an aligned address, so it is never checked. On a
fault, the sticky `read_ac`/`write_ac` is set and the state stays IDLE. Bug B9 covers how
this compares with a 486.

### 4.4 Lookup and walk sequence

The CHECK states (READ_CHECK m/tlb.v:555-597, WRITE_CHECK 602-650, CHECK_CHECK 655-689,
CODE_CHECK 694-739) work as follows:
- **PG=0**: no fault. The physical address is the linear address.
  - Read: one dcache read.
  - Write: one dcache write (posted if not locked).
  - Check: done.
  - Code: `tlbcode_do`.
- **PG=1, hit**: the protection check uses the entry's combined bits (m/tlb.v:218-227).
  Then the same as PG=0 with `physical = {entry.ppage, linear[11:0]}`,
  `cache_disable |= entry.PCD` and `write_through |= entry.PWT`.
- **PG=1, miss**: read the PDE.

Walk (all table accesses go through the dcache, as 4-byte requests):
1. **LOAD_PDE**: read `{cr3[31:12], linear[31:22], 2'b00}`.
   `cache_disable = cr0_cd || cr3.PCD || memtype` (m/tlb.v:585-593). If PDE.P = 0, the
   walk faults with P=0 (m/tlb.v:750-780).
2. **LOAD_PTE_START -> LOAD_PTE**: read `{pde[31:12], linear[21:12], 2'b00}`.
   `cache_disable = cr0_cd || pde.PCD || memtype` (m/tlb.v:792-803).
3. In LOAD_PTE, when the data arrives (m/tlb.v:816-867):
   - If PTE.P = 0, or the combined check fails (`fault_before_pte`, m/tlb.v:229-238), the
     walk faults with P = PTE.P.
   - Otherwise, if the retry rule holds (4.6), go to STATE_RETRY.
   - Otherwise go to LOAD_PTE_END.
4. **LOAD_PTE_END** (m/tlb.v:872-945): the TLB entry is written in this cycle (always).
   Then the A/D updates are made, one at a time, each as a full 4-byte write through the
   dcache:
   - If PDE.A = 0: write `pde | 20h` to the PDE address (`cache_disable` from cr3.PCD,
     `write_through` from cr3.PWT) -> SAVE_PDE. When that is done, continue as below.
   - If PTE.A = 0, or (PTE.D = 0 and `rw`): write
     `pte | 20h | (rw && ~pte.D ? 40h : 0)` to the PTE address (pde.PCD, pde.PWT)
     -> SAVE_PTE (or via SAVE_PTE_START after SAVE_PDE).
   - Then the access itself:
     - write: the dcache write (WRITE_WAIT, not posted), or WRITE_DOUBLE;
     - read: READ_WAIT_START or a direct dcache read (SAVE_PDE/SAVE_PTE branches),
       then READ_WAIT;
     - check and code: back to IDLE. A check re-enters, hits and pulses done. Code
       re-enters and hits to produce `tlbcode_do`.
5. The A/D writes reuse the PDE/PTE values read in steps 1-3. They are ordinary,
   unlocked writes: there is no locked read-modify-write and no re-read (bug B11).

Cacheability of table accesses: table reads and A/D writes are cached unless
`cr0_cd`/PCD/memtype says otherwise. They can allocate dcache lines (write-allocate on
a miss), and they are written through to memory and queue icache invalidations like any
data write.

### 4.5 Permission rule, CR2, error code

Fault rule (m/tlb.v:221-227), with `su = (cpl==3)` and `rw` from 4.2:
```
fault = (su && ~U)                    // user to supervisor page
     || (su && U && ~W && rw)         // user write to read-only page
     || (wp && ~su && ~W && rw)       // supervisor write to read-only page, CR0.WP=1
```
`U = pde.U & pte.U` and `W = pde.W & pte.W`, taken from the TLB entry on a hit, or from
the live PTE in LOAD_PTE.
- CPL 0-2 are all supervisor.
- System accesses (descriptor and TSS reads/writes) arrive with cpl=0 from the pipeline.
- Checks are always supervisor.

On a fault:
- `CR2 = linear` (the latched request address).
- `error_code = {13'b0, su, rw, P}`: P=1 for protection faults (TLB hit, or PTE present);
  P=0 for a non-present PDE or PTE (m/tlb.v:563-567, 756, 828).

Consequences:
- **read**: W/R = `read_rmw`. A RMW read reports W/R=1, which matches a 486
  (docs/CPU_DIFFERENCES.md P1). A RMW read also checks write permission (because `rw=1`),
  so a read-only page faults on the read of `ADD [m],r`.
- **write**: W/R=1.
- **tlbcheck**: U/S=0, W/R=`tlbcheck_rw`.
- **code**: W/R=0, U/S=`prefetch_cpl==3`. CR2 = the prefetch pointer at that time: the
  first unfetched byte, which is the page start on a page crossing, or `cs_base+eip` after
  `pr_reset`.
- **split access**: part 2 has `linear = next line start`, so a fault on the second page
  reports CR2 = page base. This is the first byte of the access in that page, as on a 486.
- **WRITE_DOUBLE check of the second page**: CR2 = the second page's base address.

Which output pair is written depends on the request type (`current_type`,
m/tlb.v:752-777, 824-849).

### 4.6 Retry rule (STATE_RETRY, `tlbread_retry`)

In LOAD_PTE, after a non-faulting PTE read, the TLB goes to STATE_RETRY instead of
completing (ag/tlb.v:40-41, 99; m/tlb.v:854-858) when both of these hold:
- one of:
  - type = READ and `~pipeline_after_read_empty`;
  - type = CODE and (`~pipeline_after_prefetch_empty` or `pr_reset_waiting`);
- and an A/D write is needed: `pde.A == 0`, or `pte.A == 0`, or (`pte.D == 0` and `rw`).

STATE_RETRY lasts one cycle and returns to IDLE. `tlbread_retry` is high in that cycle
only for type READ (ag/tlb.v:359-361).
- No TLB entry is written and no A/D bit is written.
- `memory_read` keeps `tlbread_do` high, so the TLB starts over from IDLE on its next idle
  cycle: lookup miss, PDE read, PTE read, retry. This repeats until the read-stage
  instruction is the oldest. Older writes and checks win TLB IDLE arbitration in the
  meantime, so they are not blocked.
- Code requests are re-issued by `prefetch_control` in the same way.
- WRITE and CHECK walks never retry. Writes are non-speculative (write stage). Checks are
  execute-stage, and still speculative (bug B5).
- A read walk that needs no A/D write completes speculatively. Data reads of an
  instruction that is later killed can therefore happen, including uncached and MMIO
  reads (section 7).

### 4.7 Page-crossing writes (WRITE_DOUBLE)

At write acceptance, `write_double_state = CHECK` if all of these hold (m/tlb.v:459):
- `cr0_pg`;
- `tlbwrite_length != tlbwrite_length_full` (this is part 1 of a split);
- `addr[11:0] + length_full >= 1000h`.

The sequence (m/tlb.v:510-524, 618-620, 914-916, 1030-1032):
1. When part 1's page translates without fault (hit, or walk including its A/D writes), go
   to WRITE_DOUBLE instead of writing. WRITE_DOUBLE saves `linear`, sets
   `linear = next page base`, and returns to WRITE_CHECK with state RESTART.
2. The second page is translated with `rw=1` (walk, A and D bits written, TLB entry
   installed, or fault with CR2 = page base).
3. If that succeeds, WRITE_DOUBLE restores `linear` and returns to WRITE_CHECK with state
   NONE, which performs part 1's write.
4. `memory_write` then sends part 2 as a separate request, which normally hits.

So **both pages are checked before any byte is written**, as on a 486. Part 2's request
has `addr[11:0] = 0`, so it never starts another WRITE_DOUBLE. A read that crosses a page
has no such pre-check: part 1 is read (and its A bit set) before part 2 can fault.

### 4.8 Flushes and in-flight requests

- Flushes act only in TLB idle cycles (4.1, 2.4, 2.5), so a lookup or walk in progress is
  never interrupted.
- An entry being installed by a walk that started before a flush-all is removed by the
  deferred flush.
- After flush-single, the walk installs whatever it read. The pipeline orders INVLPG
  after older page-table writes.

### 4.9 Code translation caching in `prefetch_control`

`prefetch_control` keeps the last code translation (`linear`, `physical`,
`cache_disable`). It keeps issuing icache reads to `{physical[31:12], prefetch_address[11:0]}`
without asking the TLB again until one of these happens (m/prefetch_control.v:107-149):
- a page crossing (`prefetch_address[31:12] != linear[31:12]`);
- `pr_reset`;
- `prefetchfifo_used >= 8`.

A new TLB request is made only when `prefetchfifo_used < 3` and `prefetch_length > 0`.
TLB flushes and CPL changes therefore take effect for code only at the next page crossing
or `pr_reset`. MOV CRx causes `pr_reset` (ag/write_commands.v:1042-1055).

`tlbcode_do` is a registered one-cycle pulse (ag/tlb.v:169-172). `prefetch_control` holds
`tlbcoderequest_do` high and takes the first `tlbcode_do`. The TLB does not re-accept a
code request in the cycle `tlbcode_do` is high (ag/tlb.v:14).

---

## 5. Caches

### 5.1 Geometry

Both caches have the same shape:
- 4-way set associative, 256 sets (index `addr[11:4]`), 16-byte lines, so 16 KB each.
- Physically indexed and physically tagged. The tag `addr[31:12]` is stored with the data
  in a 148-bit RAM word (m/cache_data_ram.v:60-74).
- Data RAM reads are registered: the read is issued in IDLE and the result is used next
  cycle.

**dcache control word**, 11 bits per set (m/dcache_control_ram.v:146):
- `{plru[2:0], d3 v3 d2 v2 d1 v1 d0 v0}`, where v = valid and d = dirty.
- Write-back is needed for a victim with `v && d` (m/dcache_matched.v:123-125).

**icache control word**, 7 bits: `{plru[2:0], v3 v2 v1 v0}`.

Replacement (both caches): the first invalid way; else the tree PLRU
(m/dcache_matched.v:107-114, m/icache_matched.v:92-99).
- PLRU bit 8 (icache bit 4) chooses ways 0/1 vs 2/3. Bit 9 (5) chooses within 0/1, and
  bit 10 (6) within 2/3.
- An access to a way sets the bits to point away from it (m/dcache_matched.v:68-105).
- The PLRU is updated on read hits, write hits, fills and (icache) invalidations.

After `rst_n`, each control RAM clears itself for 256 cycles. During that time it reports
all-invalid (m/dcache_control_ram.v:111, 178-188; m/icache_control_ram.v:72, 113-121).

### 5.2 dcache read

The dcache takes a request in IDLE. Priority is invd (wait) > wbinvd > write > read
(m/dcache.v:381-455). In READ_CHECK (m/dcache.v:460-498, ag/dcache.v:256-260):
- **hit**: data and `dcacheread_done` comb. in READ_CHECK, and the PLRU is updated. This
  applies even when `cache_disable` is set: a resident line is always used.
- **miss, `cache_disable`**: uncached read (`readburst`) of `dword_length` dwords
  (m/dcache_read.v:63-72); done in the cycle `readburst_done` arrives. No allocation.
- **miss, cacheable, victim dirty**: `writeline` of the victim, then `readline`.
- **miss, cacheable**: `readline` (16 bytes, 4 beats). The line is installed and done
  comes with `readline_done`.

### 5.3 dcache write (always write-through, write-allocate)

`dcachewrite_write_through` is always 1 (`memtype_write_transparent = 1`,
m/tlb_memtype.v:43). CR0.NW and PWT have no effect. The write-back paths in dcache.v
(`~write_through`) and STATE_WRITE_THROUGH are unreachable in practice: every
write-through either posts to the buffer or holds (ag/dcache.v:30-50).

In WRITE_CHECK (m/dcache.v:503-583, ag/dcache.v:30-50):
- **hit**: merge into the line, mark the line **dirty** (`control_after_write_to_existing`
  sets d, m/dcache_matched.v:91-95), and queue the write in the write buffer.
  `dcachewrite_done` and `dcachetoicache_write_do` are raised in the same cycle.
  - If the buffer is full, the dcache stays in WRITE_CHECK and repeats the idempotent line
    update until there is room (`wb_hold`).
- **miss, `cache_disable`**: queue the write only (no allocation). Done when queued, with
  the same full-buffer hold.
- **miss, cacheable**: **write-allocate**. Write back a dirty victim if needed, read the
  line (`readline`), install the merged line (marked dirty), queue the write, and give
  done (`wb_post_fill`).
  - The buffer is empty at that point, because `readline` is only served after the buffer
    drained.

`dcachewrite_done` reaches the TLB one cycle later through `link_dcachewrite`.

### 5.4 Write buffer (`link_writeburst`, local patch)

- 4 entries (m/link_writeburst.v:63-88). `push` happens when `req_writeburst_do` and the
  buffer is not full; `pop` happens when `avalon_mem` accepts the burst.
- `resp_writeburst_do = !empty`.
- In-order.
- `fifo_full` and `fifo_empty` go to the dcache. `fifo_empty` also feeds `dcache_busy`.

### 5.5 Uncached regions and cache disable

`cache_disable` for an access is the OR of:
- `cr0_cd`;
- the relevant PCD bit (CR3 for the PDE, PDE for the PTE, PTE or TLB for the page);
- `memtype_cache_disable`, which is `A0000h <= physical < C0000h`
  (m/tlb_memtype.v:38, on `physical[31:4]`).

It applies to data, table accesses and code. "Disable" only stops allocation. Hits are
still served and updated, as on a 486 with CD=1.

### 5.6 icache

Request: `icacheread_do`, address, length (<= 16, clipped to the page end and CS limit by
`prefetch_control`), and `cache_disable`.

In IDLE, the priority is (m/icache.v:300-370):
1. flush (wait);
2. a pending dcache-to-icache invalidation: read the set, then in INVALIDATE_WRITE clear
   the matching way's valid bit;
3. a fetch, if `~pr_reset && length > 0`.

In CHECK (m/icache.v:385-422):
- **hit**: push one FIFO entry, `prefetched_do`, PLRU update (all suppressed by
  `pr_reset`/`reset_waiting`). A line is used even when `cache_disable` is set.
- **miss, cacheable**: `readcode` at the line-aligned address (4 beats).
- **miss, uncached**: `readcode` at the **dword-aligned** fetch address, also 4 beats. It
  can run past the 16-byte line, and past the page; the extra bytes are discarded.

In READ (m/icache.v:426-480), data is pushed as it arrives (section 3.3). On
`readcode_done` a cacheable line is installed, even after `pr_reset` (2.11). Uncached
code is never installed.

### 5.7 Self-modifying code: dcache to icache invalidation

Every dcache write queues its physical line address in `dcache_to_icache_fifo` at the
moment it reports done: hits, uncached writes, write-allocates, and page-table A/D
writes (ag/dcache.v:186-191).
- FIFO: 32 entries of `addr[31:4]` (m/dcache_to_icache_fifo.v:52-70).
- The icache drains one entry per 2 cycles, only while it is IDLE.
- If a write arrives with the FIFO full (and no pop that cycle), the entry is dropped and
  `overflow` is set (m/dcache_to_icache_fifo.v:79-83). This triggers a full icache flush
  through the INVD machinery; `overflow` clears at the flush's done (m/memory.v:669-674).
- An invalidation with no matching way clears way 3 anyway (bug B13).

The write stage additionally flushes the prefetcher after a store within 64 bytes after
the current instruction (p/write.v:376-405). The memory unit itself never clears the
prefetch FIFO.

Race safety: a fill already on the bus when a write to the same line is queued is
installed with old data, then invalidated, because the icache processes invalidations
only in IDLE, after the fill. A fill not yet on the bus waits behind the write, because
`avalon_mem` serves the write buffer first.

### 5.8 INVD / WBINVD summary

- INVD: `invdcode` + `invddata` in parallel (ag/execute_commands.v:883-884, 981-982).
  Dirty data is discarded, which is harmless because memory is always up to date.
- WBINVD: `wbinvddata` + `invdcode`. Every dirty line is written back.
- Neither touches the TLB or the prefetch FIFO.

---

## 6. Avalon bus behaviour (`avalon_mem`, m/avalon_mem.v, ag/avalon_mem.v)

There is one transaction at a time. It is started in IDLE with registered outputs, so
signals appear on the bus the next cycle.

| source | `avm_address` | `burstcount` | `byteenable` | notes |
|---|---|---|---|---|
| write buffer | `{addr[31:2],2'b0}` | 1 or 2 | beat 1: `byteenable_0`, beat 2: `byteenable_1` (m/dcache_write.v:51-69) | data beat 1 = `data[31:0]`, beat 2 = `{8'b0, data[55:32]}`, where `data = write_data << 8*addr[1:0]` (m/dcache_write.v:71-75). `dword_length` = 2 if the access crosses a dword. |
| writeline (dirty victim, WBINVD) | line-aligned | 4 | F for all beats | |
| readburst (uncached data) | `{addr[31:2],2'b0}` | 1..3 (m/dcache_read.v:63-72) | **one value for every beat**: exact for a single-dword access of 1-3 bytes, otherwise `1111` (m/avalon_mem.v:139-150) | |
| readline (data fill) | line-aligned | 4 | F | |
| readcode | line-aligned (cached) or dword-aligned (uncached) | 4 | F | |

Protocol details:
- Writes hold `avm_write` and `avm_address` for the whole burst and advance the data and
  byte enables on each `~avm_waitrequest` (m/avalon_mem.v:243-260).
- Reads assert `avm_read` until `~avm_waitrequest` (one command), then count
  `avm_readdatavalid` beats (m/avalon_mem.v:264-315).
- `readburst_done`/`readline_done`/`readcode_done` are raised in the IDLE cycle after the
  last data beat (`*_done_trigger`, ag/avalon_mem.v:207-218).
- `writeburst_done`/`writeline_done` are raised in the accepting IDLE cycle, before the
  data is on the bus (ag/avalon_mem.v:204-215).
- During `readcode`, `readcode_partial_done` pulses on beats 2, 3 and 4 with the
  *previous* beat's data in `readcode_partial`. The 4th beat's data is delivered as
  `readcode_partial` together with `readcode_done` (m/avalon_mem.v:292-315).
- A line fill or code fill is not critical-word-first and does not wrap: beats are in
  ascending address order.
- There is no LOCK output. `read_lock`/`write_lock` never reach the bus.

---

## 7. Ordering guarantees

1. **Data accesses in program order.** The TLB serialises everything. The pipeline does
   not issue a read while an older instruction holds the memory mutex
   (p/read_mutex.v:145, ag/read_commands.v). A posted write blocks the TLB until the
   dcache has taken it, so a later read, page walk, check or code translation is processed
   after it in the dcache. The dcache applies writes to resident lines immediately, so a
   following cached read sees them.
2. **Reads vs queued writes on the bus.** `avalon_mem` serves the write buffer before any
   read (m/avalon_mem.v:176). Every uncached read, line fill, code fetch and table read
   reaches the bus after all writes queued before it. Writes stay in order among
   themselves.
3. **Code vs data.** Code fetch shares the TLB and the bus. The dcache-to-icache FIFO is
   drained before new icache lookups (icache IDLE priority). Code already in the prefetch
   FIFO is not invalidated (5.7).
4. **I/O.** `avalon_io` starts only when `dcache_busy == 0`: the dcache is idle, the write
   buffer is empty, and no posted write is outstanding. Window: the last write burst can
   still be in `avalon_mem` STATE_WRITE (already popped) while the I/O starts on the other
   master (2.13, bug B7). I/O is not ordered against TLB page walks or code fetches, and
   needs no such ordering.
5. **Speculation.**
   - Data reads (including uncached/MMIO) are issued from the read stage. They can belong
     to instructions that are later killed: by a mispredicted branch (`br_redir` and
     write-stage resets) or by an older fault.
   - Killed reads are not cancelled on the bus.
   - A/D writes for reads and code are made only when the request is the oldest (4.6).
     For checks, A/D writes are always made.
   - Writes happen only from the write stage.
   - Code fetch is speculative (predicted branches) and can read uncached regions.

---

## 8. Bugs and differences from a real 486

| # | finding | where |
|---|---|---|
| B1 | **CS limit overflow:** `limit = cs_limit - eip + 1` wraps to 0 when `cs_limit = FFFFFFFFh` and `eip = 0`. A flat 4 GB code segment entered at EIP 0 gets an immediate `PREFETCH_GP_FAULT`. | m/prefetch.v:83 |
| B2 | 16-bit IP wrap is not modelled. The prefetcher runs linearly past offset FFFFh and signals a limit fault there, where a real CPU wraps IP. Execution past FFFFh in real mode differs. | m/prefetch.v:89-90 |
| B3 | **Write-allocate:** a cacheable write miss reads the whole line first. A 486 does not allocate on writes. This costs a line fill before every write miss, and evicts useful lines for write-only data. | m/dcache.v:575-581, 621-670 |
| B4 | **Lines marked dirty despite write-through.** Evicting a written line triggers a redundant 16-byte `writeline`, and WBINVD writes all of them back. If another bus master (DMA) changed memory after the CPU's write, the write-back overwrites the newer data. There is no snooping of other masters at all (both caches). | m/dcache_matched.v:91-105, 123; m/dcache.v:482-488, 567-573 |
| B5 | **TLB check not cancelled by `exe_reset`.** An in-flight check that faults *after* the reset cycle leaves `check_pf` set (sticky). The next task-switch check then sees an immediate page fault. A stale `tlbcheck_done` pulse can also arrive. Checks (task switch) also write A/D bits while still speculative (execute stage, no retry rule). | m/tlb.v:348-352, ag/tlb.v:129-133, 179-182, ag/tlb.v:40-41 |
| B6 | **Flush-all lost on collision:** in an idle cycle with both `tlbflushsingle_do` and a one-cycle `tlbflushall_do`, the single flush wins. `tlbflushall_do_waiting` is only set when the TLB is *not* idle, so the flush-all never happens. | m/tlb.v:384-388, ag/tlb.v:338-340 |
| B7 | **`dcache_busy` gap:** `avalon_mem` pops the write buffer when it accepts the burst, so `dcache_busy` can drop while the last write's data beats are still being transferred. An OUT right after a memory write, for example VGA MMIO then VGA port, can reach its slave first. | m/avalon_mem.v:176-190, m/link_writeburst.v:68, m/dcache.v:149 |
| B8 | Live port inputs after a reset: the TLB uses `tlbread_length`, `tlbwrite_length` and `tlbwrite_data` live, and `memory_*` passes the port values through. After `rd_reset`/`wr_reset` mid-request, the in-flight access completes with the *new* stage contents' length and data. For writes this is a real write of possibly wrong bytes, if `wr_reset` can ever coincide with a write in flight. | ag/memory_read.v:69-77, ag/memory_write.v:60-74, ag/tlb.v:328-347, 380-385 |
| B9 | #AC is only checked for length 2 and 4. It is checked before translation, so it takes priority over #PF; on a 486, #PF has priority. An 8-byte (FPU) access is never #AC-checked. | m/tlb.v:447-451, 475-479 |
| B10 | Speculative effects: a killed read (`rd_reset`) still completes on the bus. A read walk that is killed and then finds the pipeline empty can still set A/D bits for an access that never happened architecturally. Speculative MMIO reads of the VGA region load VGA latches. | m/memory_read.v:186-230, ag/tlb.v:40-41 |
| B11 | A/D updates are plain unlocked writes of the PDE/PTE values read earlier, and the PDE and PTE are written separately. A real 486 uses locked cycles. Only DMA could observe the difference. LOCK prefixes have no bus effect at all (`read_lock` unused; `write_lock` only disables posting). | m/tlb.v:872-910, 416 |
| B12 | A PTE D bit is set by a RMW *read* (`tlbread_rmw`) and by `tlbcheck` with `rw=1`, before the write happens. A 486 sets D on the write. The write always follows here, so there is no visible difference except on a fault in between. | m/tlb.v:899-908 |
| B13 | An icache invalidation that matches no way still clears way 3's valid bit and updates the PLRU. This costs performance only. | m/icache_matched.v:70-74 |
| B14 | Uncached code fetch always reads 4 dwords from the dword-aligned fetch address. It can cross into the next line or page (wrong physical page, data discarded). This reads MMIO bytes that were never requested. Uncached data reads longer than one dword use byte enables `1111` on all beats. | m/icache.v:416-418, m/avalon_mem.v:139-150 |
| B15 | Code translation is cached in `prefetch_control` across TLB flushes until a page crossing or `pr_reset` (4.9). INVLPG of the current code page does not affect fetching until then. Safe as long as the pipeline resets the prefetcher after INVLPG; MOV CRx does reset it. | m/prefetch_control.v:133-149 |
| B16 | `cr3`, `cr0_pg`, `cr0_cd` and `cr0_nw` are read live during a walk. A change mid-walk would mix values (for example, the PDE A-bit write address is recomputed from the live CR3 in LOAD_PTE_END). The pipeline makes such changes only from the write stage, with flushes. | m/tlb.v:585, 887 |
| B17 | `CR0.NW` and `PWT` have no effect (always write-through). `CR0.CD=1` stops fills but not hits, as on a 486. Neither CD nor NW is reflected in a flush. | m/tlb_memtype.v:43 |
| B18 | WP semantics: with CR0.WP=1, a supervisor write faults on any page whose *combined* R/W is 0, including supervisor pages. This matches the SDM rule. | m/tlb.v:227 |
| B19 | The icache line fill is installed even after `pr_reset` (the autogen differs from the SCRIPT here). This is harmless, and arguably good. | ag/icache.v:115-148 vs m/icache.v:428-470 |

---

## 9. Reference latencies (TLB idle, hits, buffer not full)

| operation | cycle 0 | result |
|---|---|---|
| read, TLB hit, dcache hit, no split | `read_do` seen, TLB IDLE accepts | `read_done`/`read_data` registered high in **cycle 3** (TLB READ_CHECK c1 -> dcache READ_CHECK c2 -> `memory_read` saves at end of c2). Next request can start in c4. |
| read with page fault on TLB hit | as above | TLB `read_pf` in c2, `read_page_fault` from c3 (sticky), CR2/error code valid from c2 |
| read #AC | as above | TLB `read_ac` in c1, `read_ac_fault` from c2 |
| write, posted (hit) | `write_do`, TLB accepts | dcache takes it in c1. `write_done` (comb.) in **c2**. TLB free again in c3, when the delayed `dcachewrite_done` clears `wpost_busy`. Bus write starts in c3 (avalon IDLE sees the buffer), `avm_write` in c4. |
| write, locked (not posted) | same | `write_done` in c3 |
| write page fault (TLB hit) | same | `write_page_fault` comb. from c2 |
| write #AC | same | `write_ac_fault` comb. from c1 |
| tlbcheck hit | accept | `tlbcheck_done` pulse in c2 |
| tlbflushsingle | TLB idle | `tlbflushsingle_done` comb. in the same cycle |
| icache hit | `icacheread_do` accepted in icache IDLE | push + `prefetched_do` next cycle (CHECK). One 16-byte line per 2 cycles at best. |
| invd code/data | accepted | `done` 256 cycles later (counter 0..255) |

Page walks add, per table level, one TLB state for the request plus the dcache read time
(2 cycles on a hit, a 4-beat line fill on a miss), and one more for each A/D write.
