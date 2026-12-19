/* Bit-exact Eyeriss-PE convolution kernel.
 *
 * Mirrors the Lab 5 PE arithmetic exactly:
 *   product   : 32-bit
 *   per term  : keep bits [shift+15 : shift]  (a bit slice, so it can wrap)
 *   accumulate: into `acc_width` bits, wrapping or saturating
 *
 * Build:  gcc -O3 -march=native -shared -fPIC -o libconv.so conv_kernel.c
 */

#include <stdint.h>
#include <stddef.h>

static inline int32_t trunc16(int32_t prod, int shift) {
    uint32_t bits = ((uint32_t)(prod >> shift)) & 0xFFFFu;
    return (bits >= 0x8000u) ? (int32_t)bits - 0x10000 : (int32_t)bits;
}

/* patches : P x K   (int16 values stored as int16)
 * weights : M x K
 * out     : M x P   (int32)
 * mode    : 0 = wrap, 1 = saturate, 2 = exact (no width reduction)
 */
void conv_bitexact(const int16_t *patches, const int16_t *weights,
                   int32_t *out, int P, int K, int M,
                   int shift, int acc_width, int mode,
                   const int32_t *bias, int64_t *n_out_of_range)
{
    const int64_t lo = -(1LL << (acc_width - 1));
    const int64_t hi =  (1LL << (acc_width - 1)) - 1;
    const uint64_t mask = (acc_width >= 64) ? ~0ULL : ((1ULL << acc_width) - 1ULL);
    int64_t oor = 0;

    for (int m = 0; m < M; ++m) {
        const int16_t *w = weights + (size_t)m * K;
        for (int p = 0; p < P; ++p) {
            const int16_t *x = patches + (size_t)p * K;
            int64_t acc = 0;
            for (int k = 0; k < K; ++k) {
                int32_t prod = (int32_t)w[k] * (int32_t)x[k];
                acc += trunc16(prod, shift);
            }
            if (bias) acc += bias[m];

            if (acc < lo || acc > hi) oor++;

            int64_t res;
            if (mode == 0) {                       /* wrap */
                uint64_t v = ((uint64_t)acc) & mask;
                res = (v > (uint64_t)hi) ? (int64_t)v - (1LL << acc_width) : (int64_t)v;
            } else if (mode == 1) {                /* saturate */
                res = acc < lo ? lo : (acc > hi ? hi : acc);
            } else {                               /* exact */
                res = acc;
            }
            out[(size_t)m * P + p] = (int32_t)res;
        }
    }
    if (n_out_of_range) *n_out_of_range = oor;
}

/* Hardware-ordered convolution (Day 2).
 *
 * Adds products up in the SAME grouping the PE array does:
 *   1. one PE sums the taps of one ROW UNIT into its 16-bit wrapping psum spad
 *      - stride 1          : unit = (c, r), taps s = 0..S-1
 *      - stride U, polyphase: unit = (c, r, phi), taps s = phi, phi+U, ...
 *      - stride U, direct  : unit = (c, r), all S taps (needs a stride-U PE)
 *   2. the column accumulator adds the wrapped 16-bit psums, plus the bias,
 *      modulo 2^acc_width (wrap, so the order of the units cannot matter).
 *
 * xpad : C x Hp x Wp, already zero padded
 * w    : M x C x R x S
 * out  : M x E x E
 * stats[0] = number of PE psums that wrapped at 16 bits
 * stats[1] = largest |PE psum| before wrapping
 * stats[2] = number of outputs whose exact sum left acc_width bits
 */
void conv_hw(const int16_t *xpad, const int16_t *w, int32_t *out,
             int C, int Hp, int Wp, int M, int R, int S, int E,
             int stride, int polyphase, int shift, int acc_width,
             const int32_t *bias, int64_t *stats)
{
    const int64_t lo = -(1LL << (acc_width - 1));
    const int64_t hi =  (1LL << (acc_width - 1)) - 1;
    const uint64_t mask = (1ULL << acc_width) - 1ULL;
    const int nph = (stride > 1 && polyphase) ? stride : 1;
    const int step = (nph > 1) ? stride : 1;
    int64_t n_wrap = 0, max_abs = 0, n_oor = 0;

    for (int m = 0; m < M; ++m)
    for (int ey = 0; ey < E; ++ey)
    for (int ex = 0; ex < E; ++ex) {
        int64_t acc = bias ? bias[m] : 0;     /* exact, for the overflow count */
        uint64_t accw = (uint64_t)acc;        /* what the hardware holds       */
        for (int c = 0; c < C; ++c)
        for (int r = 0; r < R; ++r) {
            const int16_t *xrow = xpad + ((size_t)c * Hp + (size_t)ey * stride + r) * Wp
                                       + (size_t)ex * stride;
            const int16_t *wrow = w + (((size_t)m * C + c) * R + r) * S;
            for (int ph = 0; ph < nph; ++ph) {
                int64_t part = 0;
                for (int s = ph; s < S; s += step)
                    part += trunc16((int32_t)wrow[s] * (int32_t)xrow[s], shift);
                int64_t a = part < 0 ? -part : part;
                if (a > max_abs) max_abs = a;
                if (part < -32768 || part > 32767) n_wrap++;
                int32_t p16 = trunc16((int32_t)part, 0);   /* 16-bit wrap */
                acc  += p16;
                accw += (uint64_t)(int64_t)p16;
            }
        }
        if (acc < lo || acc > hi) n_oor++;
        uint64_t v = accw & mask;
        out[((size_t)m * E + ey) * E + ex] =
            (int32_t)((v > (uint64_t)hi) ? (int64_t)v - (1LL << acc_width) : (int64_t)v);
    }
    stats[0] = n_wrap; stats[1] = max_abs; stats[2] = n_oor;
}
