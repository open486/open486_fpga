// Copyright 2026 Vayner Systems - Apache License 2.0 (see LICENSE / NOTICE)
// Differential record / replay (sim/pc_soc, docs: tools/diff/README in the header of tools/diff/diffrun.sh).
//
// RECORD (core 2, DIFF_REC): every retired instruction's architectural state (EIP CS EFLAGS EAX ECX EDX EBX ESP EBP
// ESI EDI DS ES SS FS GS, delta-coded against the previous record) and every external event with the retire count
// it happened at: hardware interrupts taken (vector), I/O reads (port, byte enables, value) and writes, CPU reads of
// device memory (VGA window, blitter registers), DMA writes into memory, and (diagnostics) the exceptions delivered.
// The stream goes through `zstd` into one file.
//
// REPLAY (core 3, DIFF_REP + C3_REPLAY): the same SoC; I/O reads return the recorded values in order, interrupts are
// forced at the recorded retire count (c3_commit's rp_n / rp_vec), and every retire is compared with the record.
// The first divergence stops the run with a report (the last RING records of both cores, the events around it).
#include <cstdio>
#include <cstdint>
#include <cstdlib>
#include <cstdarg>
#include <ctime>
#include <cstring>
#include <deque>
#include <string>
#include <vector>
#include "svdpi.h"

namespace {

const char *FN[16] = {"eip", "cs", "efl", "eax", "ecx", "edx", "ebx", "esp", "ebp", "esi", "edi", "ds", "es", "ss", "fs", "gs"};
struct St { uint32_t f[16]; };

enum : uint8_t { T_R = 'R', T_I = 'I', T_P = 'P', T_O = 'O', T_M = 'M', T_D = 'D', T_E = 'E', T_C = 'C', T_Z = 'Z' };

// ------------------------------------------------------------------------------------------------ record
FILE *wf = nullptr;
St wprev, wpend;
bool wpend_v = false;
uint64_t wcnt = 0;              // retires recorded (the pending one included)
uint64_t wn_i = 0, wn_p = 0, wn_o = 0, wn_m = 0, wn_d = 0, wn_e = 0;

void put(const void *p, size_t n) { fwrite(p, 1, n, wf); }
template <class T> void putv(T v) { put(&v, sizeof v); }

void flush_pend() {
    if (!wpend_v) return;
    uint16_t m = 0;
    for (int k = 0; k < 16; k++) if (wpend.f[k] != wprev.f[k]) m |= 1u << k;
    putv<uint8_t>(T_R); putv(m);
    for (int k = 0; k < 16; k++) if (m >> k & 1) putv(wpend.f[k]);
    wprev = wpend; wpend_v = false;
}

St unpack(const svBitVecVal *s) {
    St r;
    for (int k = 0; k < 16; k++) r.f[k] = s[15 - k];       // field 0 (EIP) in the top 32 bits
    return r;
}

// ------------------------------------------------------------------------------------------------ replay
FILE *rf = nullptr;
St rprev;
bool r_end = false;             // the record's end ('Z' or EOF)
struct RE { St s; uint64_t n; };
struct EV { uint8_t t; uint32_t a, b, c; uint64_t n; };   // I / P / O / M / D / E: fields by type
std::deque<RE> qR;
std::deque<EV> qI, qP, qO;
uint64_t rn_parsed = 0;         // retires parsed from the record
uint64_t c3_cnt = 0;            // core 3 retires compared
uint64_t c2_cyc_mark = 0, c2_cnt_mark = 0;

const size_t RING = 8192;
struct Pair { St a, b; uint64_t n, cyc; uint32_t note; };
std::vector<Pair> ring(RING);
uint64_t ring_n = 0;
std::deque<std::string> hist2, hist3;    // event histories (both cores), newest last
const size_t HIST = 400;
uint64_t flag_warn = 0;
std::deque<std::string> fwarn;
uint32_t carried_fl = 0;                // an accepted arithmetic-flag difference still present
std::string rep_path = "diff_report.txt";
bool diverged = false;
std::string why;
uint64_t n_int = 0, n_ior = 0, n_iow = 0, n_mm3 = 0, n_mm2 = 0, n_dma2 = 0;

void hpush(std::deque<std::string> &h, const std::string &s) { h.push_back(s); if (h.size() > HIST) h.pop_front(); }

std::string fmt(const char *f, ...) __attribute__((format(printf, 1, 2)));
std::string fmt(const char *f, ...) {
    char b[512]; va_list ap; va_start(ap, f); vsnprintf(b, sizeof b, f, ap); va_end(ap); return b;
}

bool get(void *p, size_t n) {
    if (fread(p, 1, n, rf) != n) { r_end = true; return false; }
    return true;
}
template <class T> bool getv(T &v) { return get(&v, sizeof v); }

// one entry of the record into its queue (false at the end)
bool parse_one() {
    if (r_end) return false;
    uint8_t t;
    if (!getv(t)) return false;
    EV e{}; e.t = t;
    switch (t) {
    case T_R: {
        uint16_t m; if (!getv(m)) return false;
        St s = rprev;
        for (int k = 0; k < 16; k++) if (m >> k & 1) { if (!getv(s.f[k])) return false; }
        rprev = s; rn_parsed++;
        qR.push_back({s, rn_parsed});
        return true;
    }
    case T_I: { uint8_t v; getv(v); getv(e.n); e.a = v; qI.push_back(e);
                hpush(hist2, fmt("#%llu INT vec %02x", (unsigned long long)e.n, v)); return !r_end; }
    case T_P: case T_O: { uint16_t p; uint8_t be; getv(p); getv(be); getv(e.c); getv(e.n); e.a = p; e.b = be;
                (t == T_P ? qP : qO).push_back(e); return !r_end; }
    case T_M: { uint8_t be; getv(e.a); getv(be); getv(e.c); getv(e.n); e.b = be; n_mm2++;
                hpush(hist2, fmt("#%llu MMIO rd %08x be %x = %08x", (unsigned long long)e.n, e.a, be, e.c)); return !r_end; }
    case T_D: { uint8_t src, be; getv(src); getv(e.a); getv(be); getv(e.c); getv(e.n); n_dma2++;
                hpush(hist2, fmt("#%llu DMA wr src %u %08x be %x = %08x", (unsigned long long)e.n, src, e.a, be, e.c));
                if (n_dma2 <= 20) printf("[diff] note: the record has a DMA write (src %u, %08x = %08x at #%llu): not replayed\n",
                                         src, e.a, e.c, (unsigned long long)e.n);
                return !r_end; }
    case T_E: { uint8_t v; uint16_t err, cs; getv(v); getv(e.b); getv(err); getv(cs); getv(e.n);
                hpush(hist2, fmt("#%llu EXC vec %02x ret %04x:%08x err %04x", (unsigned long long)e.n, v, cs, e.b, err));
                return !r_end; }
    case T_C: { getv(c2_cnt_mark); getv(c2_cyc_mark); return !r_end; }
    case T_Z: r_end = true; return false;
    default:
        printf("[diff] ERROR: bad record tag %02x after %llu retires\n", t, (unsigned long long)rn_parsed);
        r_end = true; return false;
    }
}

std::string sfmt(const St &s) {
    std::string o;
    for (int k = 0; k < 16; k++) o += fmt("%s=%0*x ", FN[k], (k == 1 || k >= 11) ? 4 : 8, s.f[k]);
    return o;
}

void report() {
    FILE *f = fopen(rep_path.c_str(), "w");
    if (!f) f = stdout;
    fprintf(f, "DIVERGENCE after %llu matching retires: %s\n\n", (unsigned long long)(c3_cnt ? c3_cnt - 1 : 0), why.c_str());
    fprintf(f, "record: retire #%llu was at core-2 cycle ~%llu (mark at #%llu)\n", (unsigned long long)c3_cnt,
            (unsigned long long)c2_cyc_mark, (unsigned long long)c2_cnt_mark);
    fprintf(f, "replay: %llu interrupts forced, %llu I/O reads, %llu I/O writes checked; arithmetic-flag warnings %llu\n\n",
            (unsigned long long)n_int, (unsigned long long)n_ior, (unsigned long long)n_iow, (unsigned long long)flag_warn);
    fprintf(f, "---- last retires (C2 = core 2 record, C3 = core 3; '*' fields differ)\n");
    uint64_t k0 = ring_n > RING ? ring_n - RING : 0;
    for (uint64_t k = k0; k < ring_n; k++) {
        const Pair &p = ring[k % RING];
        std::string d;
        for (int q = 0; q < 16; q++) if (p.a.f[q] != p.b.f[q]) d += std::string(" *") + FN[q];
        fprintf(f, "#%llu cyc %llu%s\n  C2 %s\n  C3 %s\n", (unsigned long long)p.n, (unsigned long long)p.cyc, d.c_str(),
                sfmt(p.a).c_str(), sfmt(p.b).c_str());
    }
    fprintf(f, "\n---- core 2 events (record, as parsed so far: may run ahead of the divergence)\n");
    for (auto &s : hist2) fprintf(f, "%s\n", s.c_str());
    fprintf(f, "\n---- core 3 events\n");
    for (auto &s : hist3) fprintf(f, "%s\n", s.c_str());
    fprintf(f, "\n---- arithmetic-flag differences accepted (latest)\n");
    for (auto &s : fwarn) fprintf(f, "%s\n", s.c_str());
    fprintf(f, "\n---- next records of core 2 (lookahead)\n");
    for (size_t k = 0; k < qR.size() && k < 40; k++) fprintf(f, "#%llu C2 %s\n", (unsigned long long)qR[k].n, sfmt(qR[k].s).c_str());
    if (f != stdout) fclose(f);
}

int diverge(const std::string &w) {
    if (!diverged) {
        diverged = true; why = w;
        printf("[diff] DIVERGENCE: %s\n", w.c_str());
        report();
        printf("[diff] report written to %s\n", rep_path.c_str());
        fflush(stdout);
    }
    return 1;
}

} // namespace

extern "C" {

// ---------------------------------------------------------------------------------------------- record side
void dpi_rec_open(const char *path) {
    std::string cmd = std::string("zstd -q -3 -T2 -f -o '") + path + "'";
    wf = popen(cmd.c_str(), "w");
    if (!wf) { printf("[diff] ERROR: cannot start %s\n", cmd.c_str()); exit(1); }
    static char buf[1 << 20];
    setvbuf(wf, buf, _IOFBF, sizeof buf);
    memset(&wprev, 0, sizeof wprev);
    printf("[diff] recording to %s\n", path);
}
void dpi_rec_retire(const svBitVecVal *st, long long cyc) {
    if (!wf) return;
    flush_pend();
    wpend = unpack(st); wpend_v = true; wcnt++;
    if (wcnt % 1000000 == 0) { putv<uint8_t>(T_C); putv<uint64_t>(wcnt); putv<uint64_t>(cyc); }
}
void dpi_rec_drop() {                   // core 2's sb_flt: the last record does not stand
    if (!wf || !wpend_v) return;
    wpend_v = false; wcnt--;
}
void dpi_rec_int(int vec) { if (!wf) return; putv<uint8_t>(T_I); putv<uint8_t>(vec); putv<uint64_t>(wcnt); wn_i++; }
void dpi_rec_io(int wr, int port, int be, int data) {
    if (!wf) return;
    putv<uint8_t>(wr ? T_O : T_P); putv<uint16_t>(port); putv<uint8_t>(be); putv<uint32_t>(data); putv<uint64_t>(wcnt);
    (wr ? wn_o : wn_p)++;
}
void dpi_rec_mm(int addr, int be, int data) {
    if (!wf) return;
    putv<uint8_t>(T_M); putv<uint32_t>(addr); putv<uint8_t>(be); putv<uint32_t>(data); putv<uint64_t>(wcnt); wn_m++;
}
void dpi_rec_dma(int src, int addr, int be, int data) {
    if (!wf) return;
    putv<uint8_t>(T_D); putv<uint8_t>(src); putv<uint32_t>(addr); putv<uint8_t>(be); putv<uint32_t>(data); putv<uint64_t>(wcnt); wn_d++;
}
void dpi_rec_exc(int vec, int ret, int err, int cs) {
    if (!wf) return;
    putv<uint8_t>(T_E); putv<uint8_t>(vec); putv<uint32_t>(ret); putv<uint16_t>(err); putv<uint16_t>(cs); putv<uint64_t>(wcnt); wn_e++;
}
void dpi_rec_close(long long cyc) {
    if (!wf) return;
    flush_pend();
    putv<uint8_t>(T_C); putv<uint64_t>(wcnt); putv<uint64_t>(cyc);
    putv<uint8_t>(T_Z);
    pclose(wf); wf = nullptr;
    printf("[diff] record closed: %llu retires, %llu interrupts, %llu I/O reads, %llu I/O writes, %llu MMIO reads, "
           "%llu DMA writes, %llu exceptions, %llu cycles\n",
           (unsigned long long)wcnt, (unsigned long long)wn_i, (unsigned long long)wn_p, (unsigned long long)wn_o,
           (unsigned long long)wn_m, (unsigned long long)wn_d, (unsigned long long)wn_e, (unsigned long long)cyc);
    fflush(stdout);
}

// ---------------------------------------------------------------------------------------------- replay side
// follow: read a record that is still being written (tail -f)
void dpi_rp_open(const char *path, int follow, const char *report_path) {
    std::string cmd = follow ? std::string("tail -c +1 -f '") + path + "' | zstd -q -dc" : std::string("zstd -q -dc '") + path + "'";
    rf = popen(cmd.c_str(), "r");
    if (!rf) { printf("[diff] ERROR: cannot start %s\n", cmd.c_str()); exit(1); }
    static char buf[1 << 20];
    setvbuf(rf, buf, _IOFBF, sizeof buf);
    memset(&rprev, 0, sizeof rprev);
    rep_path = report_path;
    printf("[diff] replaying %s%s; report -> %s\n", path, follow ? " (following)" : "", report_path);
}

// a core-3 retire: compare with the record. 0 = match, 1 = divergence (stop), 2 = the record ended (stop, all matched)
int dpi_rp_retire(const svBitVecVal *st, long long cyc) {
    if (diverged) return 1;
    St b = unpack(st);
    while (qR.empty() && parse_one()) ;
    c3_cnt++;
    if (qR.empty()) {
        printf("[diff] END OF RECORD: %llu retires matched (%llu interrupts forced, %llu I/O reads, %llu I/O writes, "
               "%llu arithmetic-flag warnings)\n", (unsigned long long)(c3_cnt - 1), (unsigned long long)n_int,
               (unsigned long long)n_ior, (unsigned long long)n_iow, (unsigned long long)flag_warn);
        fflush(stdout);
        return 2;
    }
    RE r = qR.front(); qR.pop_front();
    Pair &p = ring[ring_n % RING]; p.a = r.s; p.b = b; p.n = c3_cnt; p.cyc = cyc; p.note = 0; ring_n++;
    // a forced interrupt that was due before this retire and not taken
    if (!qI.empty() && qI.front().n < c3_cnt)
        return diverge(fmt("the interrupt (vector %02x) after retire #%llu was not taken by core 3",
                           qI.front().a, (unsigned long long)qI.front().n));
    std::string d;
    uint32_t fd = (r.s.f[2] ^ b.f[2]) & ~0x10000u;       // (RF never compared)
    for (int k = 0; k < 16; k++) {
        if (k == 2) continue;
        if (r.s.f[k] != b.f[k]) d += fmt(" %s %08x/%08x", FN[k], r.s.f[k], b.f[k]);
    }
    if (fd) {
        // arithmetic flags only (CF PF AF ZF SF OF): undefined after many instructions (each core its own values) -
        // accepted and carried until the two agree again; anything else in EFLAGS is a divergence
        if ((fd & ~0x8D5u) == 0) {
            if (fd != carried_fl) {
                flag_warn++;
                std::string w = fmt("#%llu eip %08x: EFLAGS C2 %08x C3 %08x (diff %03x)", (unsigned long long)c3_cnt,
                                    r.s.f[0], r.s.f[2], b.f[2], fd);
                fwarn.push_back(w); if (fwarn.size() > 200) fwarn.pop_front();
                if (flag_warn <= 20) printf("[diff] flags (accepted) %s\n", w.c_str());
            }
            carried_fl = fd;
        } else d += fmt(" efl %08x/%08x", r.s.f[2], b.f[2]);
    } else carried_fl = 0;
    if (!d.empty()) return diverge(fmt("retire #%llu differs:%s", (unsigned long long)c3_cnt, d.c_str()));
    if (c3_cnt % 1000000 == 0) {
        static time_t t0 = time(nullptr);
        printf("[diff] %llu retires match (cycle %llu; record cycle ~%llu; %llu interrupts, %llu I/O reads; %ld s)\n",
               (unsigned long long)c3_cnt, (unsigned long long)cyc, (unsigned long long)c2_cyc_mark,
               (unsigned long long)n_int, (unsigned long long)n_ior, (long)(time(nullptr) - t0));
        fflush(stdout);
    }
    return 0;
}

// record i ahead (0: the state after core 3's next retire): its number and EAX..EDI (EAX in the low 32 bits); 0 = not
// parsed yet (C3_REPLAY's PTE A/D fix-up, c3_commit rp_fix)
int dpi_rp_peek_regs(int i, long long *n, svBitVecVal *regs) {
    while (qR.size() <= (size_t)i && parse_one()) ;
    if (qR.size() <= (size_t)i) return 0;
    *n = (long long)qR[i].n;
    for (int k = 0; k < 8; k++) regs[k] = qR[i].s.f[3 + k];
    return 1;
}

// the next interrupt to force: its position (after retire #n) and vector; 0 = none known (yet)
int dpi_rp_next_int(long long *n, int *vec) {
    // read ahead until one is found (bounded: the queue of records parsed ahead)
    while (qI.empty() && qR.size() < 8000000 && parse_one()) ;
    if (qI.empty()) return 0;
    *n = (long long)qI.front().n; *vec = (int)qI.front().a;
    return 1;
}

// core 3 took an interrupt (forced): vector, its retire count then
int dpi_rp_int(int vec, long long cnt) {
    if (diverged) return 1;
    hpush(hist3, fmt("#%llu INT vec %02x", (unsigned long long)cnt, vec));
    while (qI.empty() && qR.size() < 8000000 && parse_one()) ;
    if (qI.empty()) return diverge(fmt("core 3 took an interrupt (vector %02x) at #%lld the record does not have", vec, cnt));
    EV e = qI.front();
    if (e.a != (uint32_t)vec || e.n != (uint64_t)cnt)
        return diverge(fmt("core 3 took interrupt %02x at #%lld, the record has %02x at #%llu", vec, cnt, e.a,
                           (unsigned long long)e.n));
    qI.pop_front(); n_int++;
    return 0;
}

// the value the next I/O read will get (the testbench presents it before the read starts): 1 = known
int dpi_rp_peek_ior(int *data) {
    while (qP.empty() && qR.size() < 8000000 && parse_one()) ;
    if (qP.empty()) { *data = 0; return 0; }
    *data = (int)qP.front().c;
    return 1;
}

// core 3's I/O read was taken (it gets the value peeked before): check it is the record's next one (0 = ok)
int dpi_rp_ior(int port, int be, long long cnt) {
    if (diverged) return 1;
    bool known = !qP.empty();
    while (qP.empty() && parse_one()) ;
    if (qP.empty()) return diverge(fmt("I/O read %04x (be %x) at #%lld: none left in the record", port, be, cnt));
    EV e = qP.front(); qP.pop_front(); n_ior++;
    hpush(hist3, fmt("#%lld IN  %04x be %x = %08x (record #%llu)", cnt, port, be, e.c, (unsigned long long)e.n));
    if (e.a != (uint32_t)port || e.b != (uint32_t)be)
        return diverge(fmt("I/O read %04x be %x at #%lld; the record's is %04x be %x (at #%llu)", port, be, cnt, e.a, e.b,
                           (unsigned long long)e.n));
    if (!known) return diverge(fmt("I/O read %04x at #%lld: its recorded value was not known in time", port, cnt));
    return 0;
}

int dpi_rp_iow(int port, int be, int data, long long cnt) {
    if (diverged) return 1;
    while (qO.empty() && parse_one()) ;
    hpush(hist3, fmt("#%lld OUT %04x be %x = %08x", cnt, port, be, (uint32_t)data));
    if (qO.empty()) return diverge(fmt("I/O write %04x at #%lld: none left in the record", port, cnt));
    EV e = qO.front(); qO.pop_front(); n_iow++;
    uint32_t lm = 0;                    // (only the enabled byte lanes carry data)
    for (int k = 0; k < 4; k++) if (be >> k & 1) lm |= 0xFFu << 8 * k;
    if (e.a != (uint32_t)port || e.b != (uint32_t)be || ((e.c ^ (uint32_t)data) & lm) != 0)
        return diverge(fmt("I/O write %04x be %x = %08x at #%lld; the record's is %04x be %x = %08x (at #%llu)", port, be,
                           (uint32_t)data, cnt, e.a, e.b, e.c, (unsigned long long)e.n));
    return 0;
}

void dpi_rp_note(const char *s, long long cnt) { hpush(hist3, fmt("#%lld %s", cnt, s)); }
void dpi_rp_exc(int vec, int ret, int err, int cs, long long cnt) {
    hpush(hist3, fmt("#%lld EXC vec %02x ret %04x:%08x err %04x", cnt, vec, cs & 0xffff, (uint32_t)ret, err & 0xffff));
}
void dpi_rp_mm(int addr, int be, int data, long long cnt) {
    n_mm3++;
    hpush(hist3, fmt("#%lld MMIO rd %08x be %x = %08x", cnt, (uint32_t)addr, be, (uint32_t)data));
}
int dpi_rp_fail(const char *s) { return diverge(s); }
void dpi_rp_close() {
    printf("[diff] replay: %llu retires compared, %llu interrupts forced, %llu I/O reads, %llu I/O writes, "
           "%llu flag warnings, MMIO reads core 3 %llu / record (parsed) %llu, record DMA writes %llu%s\n",
           (unsigned long long)c3_cnt, (unsigned long long)n_int, (unsigned long long)n_ior, (unsigned long long)n_iow,
           (unsigned long long)flag_warn, (unsigned long long)n_mm3, (unsigned long long)n_mm2,
           (unsigned long long)n_dma2, diverged ? " - DIVERGED" : "");
    fflush(stdout);
}

} // extern "C"
