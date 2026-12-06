/* kernels.c - see kernels.h.  Compile with -ffp-contract=off on every target
 * (and -fno-math-errno where an FPU exists) so results are bit-comparable. */
#include "kernels.h"

#define BIGBSS __attribute__((section(".bigbss"), aligned(64)))

uint32_t fbits(float f) { union { float f; uint32_t u; } v; v.f = f; return v.u; }
static float ffrom(uint32_t u) { union { float f; uint32_t u; } v; v.u = u; return v.f; }
static inline uint32_t mix(uint32_t h, uint32_t v) { return (h ^ v) * 0x01000193u; }

/* ---------------- math helpers (no libm) ---------------- */
#if !defined(FORCE_SOFT_SQRT) && (defined(__riscv_flen) || defined(__ARM_FP) || defined(__x86_64__))
float k_sqrtf(float x) { return __builtin_sqrtf(x); }        /* hardware fsqrt / sqrtss */
#else
/* correctly rounded (round-to-nearest) software sqrt, fdlibm e_sqrtf algorithm */
float k_sqrtf(float x) {
  int32_t ix = (int32_t)fbits(x), s, q, m, t, i;
  uint32_t r;
  if ((ix & 0x7f800000) == 0x7f800000) return x * x + x;
  if (ix <= 0) { if ((ix & 0x7fffffff) == 0) return x; return (x - x) / (x - x); }
  m = ix >> 23;
  if (m == 0) { for (i = 0; (ix & 0x00800000) == 0; i++) ix <<= 1; m -= i - 1; }
  m -= 127;
  ix = (ix & 0x007fffff) | 0x00800000;
  if (m & 1) ix += ix;
  m >>= 1;
  ix += ix;
  q = s = 0; r = 0x01000000;
  while (r != 0) {
    t = s + (int32_t)r;
    if (t <= ix) { s = t + (int32_t)r; ix -= t; q += (int32_t)r; }
    ix += ix; r >>= 1;
  }
  if (ix != 0) q += (q & 1);
  ix = (q >> 1) + 0x3f000000;
  ix += (m << 23);
  return ffrom((uint32_t)ix);
}
#endif

#define K_PI     3.14159265f
#define K_2PI    6.28318531f
#define K_PI_2   1.57079633f
float k_sinf(float x) {
  int n = (int)(x * (1.0f / K_2PI));
  x = x - (float)n * K_2PI;                 /* (-2pi, 2pi) */
  if (x > K_PI) x -= K_2PI;
  if (x < -K_PI) x += K_2PI;                /* [-pi, pi]   */
  if (x > K_PI_2) x = K_PI - x;
  if (x < -K_PI_2) x = -K_PI - x;           /* [-pi/2, pi/2] */
  float x2 = x * x;
  return x * (1.0f + x2 * (-1.6666667e-1f + x2 * (8.3333333e-3f + x2 * (-1.9841270e-4f + x2 * 2.7557319e-6f))));
}
float k_cosf(float x) { return k_sinf(x + K_PI_2); }

/* ================================================================== */
/* ctrl: one 1 kHz flight-control step                                 */
/* ================================================================== */
static const float DT = 0.001f;

void ctrl_init(ctrl_t *c) {
  for (int i = 0; i < 4; i++) c->q[i] = 0.0f, c->motor[i] = 0.0f;
  c->q[0] = 1.0f;
  for (int i = 0; i < CTRL_NX; i++) c->x[i] = 0.0f;
  for (int i = 0; i < CTRL_NX * CTRL_NX; i++) c->P[i] = 0.0f;
  for (int i = 0; i < CTRL_NX; i++) c->P[i * CTRL_NX + i] = 0.1f;
  for (int i = 0; i < 3; i++) c->integ[i] = 0.0f, c->prev_err[i] = 0.0f, c->u[i] = 0.0f;
  c->hash = 0x811c9dc5u; c->k = 0;
}

/* generic dense helpers, the way a small Kalman library would write them */
static void mm(const float *A, const float *B, float *C, int n, int k, int m) {        /* C[n][m] = A[n][k] B[k][m] */
  for (int i = 0; i < n; i++)
    for (int j = 0; j < m; j++) { float s = 0.0f; for (int t = 0; t < k; t++) s += A[i * k + t] * B[t * m + j]; C[i * m + j] = s; }
}
static void mmT(const float *A, const float *B, float *C, int n, int k, int m) {       /* C[n][m] = A[n][k] B[m][k]^T */
  for (int i = 0; i < n; i++)
    for (int j = 0; j < m; j++) { float s = 0.0f; for (int t = 0; t < k; t++) s += A[i * k + t] * B[j * k + t]; C[i * m + j] = s; }
}

uint32_t ctrl_step(ctrl_t *c) {
  enum { N = CTRL_NX, Z = CTRL_NZ };
  float t = (float)c->k * DT;
  c->k++;
  /* --- synthetic IMU: 3 gyro rates + 3 accelerometer-derived angles --- */
  float g[3], z[Z];
  for (int i = 0; i < 3; i++) {
    float w = 1.3f + 0.7f * (float)i;
    g[i] = 0.5f * k_sinf(t * w) + 0.05f * k_cosf(t * 37.0f + (float)i) + 4.0f * c->u[i];   /* disturbance + actuator */
    z[i] = 0.2f * k_sinf(t * w * 0.5f + 0.3f) + 0.01f * k_sinf(t * 91.0f * (float)(i + 1));
  }
  /* --- quaternion AHRS integration + renormalisation --- */
  float *q = c->q;
  float dq0 = 0.5f * (-q[1] * g[0] - q[2] * g[1] - q[3] * g[2]);
  float dq1 = 0.5f * ( q[0] * g[0] + q[2] * g[2] - q[3] * g[1]);
  float dq2 = 0.5f * ( q[0] * g[1] - q[1] * g[2] + q[3] * g[0]);
  float dq3 = 0.5f * ( q[0] * g[2] + q[1] * g[1] - q[2] * g[0]);
  q[0] += dq0 * DT; q[1] += dq1 * DT; q[2] += dq2 * DT; q[3] += dq3 * DT;
  float inv = 1.0f / k_sqrtf(q[0] * q[0] + q[1] * q[1] + q[2] * q[2] + q[3] * q[3]);
  for (int i = 0; i < 4; i++) q[i] *= inv;
  z[0] += 2.0f * (q[0] * q[1] + q[2] * q[3]);
  z[1] += 2.0f * (q[0] * q[2] - q[3] * q[1]);
  z[2] += 2.0f * (q[0] * q[3] + q[1] * q[2]);

  /* --- 6-state Kalman filter: angles + gyro biases --- */
  float F[N * N], H[Z * N], tmp[N * N], tmp2[N * N];
  for (int i = 0; i < N * N; i++) F[i] = 0.0f;
  for (int i = 0; i < N; i++) F[i * N + i] = 1.0f;
  for (int i = 0; i < 3; i++) F[i * N + 3 + i] = -DT;
  for (int i = 0; i < Z * N; i++) H[i] = 0.0f;
  for (int i = 0; i < 3; i++) H[i * N + i] = 1.0f;
  H[0 * N + 1] = 0.02f; H[1 * N + 0] = -0.02f;                   /* small cross-coupling */
  /* predict */
  float xp[N];
  for (int i = 0; i < N; i++) { float s = 0.0f; for (int j = 0; j < N; j++) s += F[i * N + j] * c->x[j]; xp[i] = s; }
  for (int i = 0; i < 3; i++) xp[i] += g[i] * DT;
  mm(F, c->P, tmp, N, N, N);
  mmT(tmp, F, c->P, N, N, N);
  for (int i = 0; i < N; i++) c->P[i * N + i] += (i < 3) ? 1e-5f : 1e-7f;
  /* innovation covariance S = H P H^T + R and its inverse */
  float HP[Z * N], S[Z * Z], Si[Z * Z], K[N * Z];
  mm(H, c->P, HP, Z, N, N);
  mmT(HP, H, S, Z, N, Z);
  for (int i = 0; i < Z; i++) S[i * Z + i] += 4e-4f;
  float det = S[0] * (S[4] * S[8] - S[5] * S[7]) - S[1] * (S[3] * S[8] - S[5] * S[6]) + S[2] * (S[3] * S[7] - S[4] * S[6]);
  float id = 1.0f / det;
  Si[0] =  (S[4] * S[8] - S[5] * S[7]) * id; Si[1] = -(S[1] * S[8] - S[2] * S[7]) * id; Si[2] =  (S[1] * S[5] - S[2] * S[4]) * id;
  Si[3] = -(S[3] * S[8] - S[5] * S[6]) * id; Si[4] =  (S[0] * S[8] - S[2] * S[6]) * id; Si[5] = -(S[0] * S[5] - S[2] * S[3]) * id;
  Si[6] =  (S[3] * S[7] - S[4] * S[6]) * id; Si[7] = -(S[0] * S[7] - S[1] * S[6]) * id; Si[8] =  (S[0] * S[4] - S[1] * S[3]) * id;
  /* gain K = P H^T S^-1 */
  mmT(c->P, H, tmp, N, N, Z);
  mm(tmp, Si, K, N, Z, Z);
  /* update */
  float y[Z];
  for (int i = 0; i < Z; i++) { float s = 0.0f; for (int j = 0; j < N; j++) s += H[i * N + j] * xp[j]; y[i] = z[i] - s; }
  for (int i = 0; i < N; i++) { float s = 0.0f; for (int j = 0; j < Z; j++) s += K[i * Z + j] * y[j]; c->x[i] = xp[i] + s; }
  float IKH[N * N];
  mm(K, H, IKH, N, Z, N);
  for (int i = 0; i < N * N; i++) IKH[i] = -IKH[i];
  for (int i = 0; i < N; i++) IKH[i * N + i] += 1.0f;
  mm(IKH, c->P, tmp2, N, N, N);
  for (int i = 0; i < N; i++)
    for (int j = 0; j < N; j++) c->P[i * N + j] = 0.5f * (tmp2[i * N + j] + tmp2[j * N + i]);

  /* --- 3-axis PID + quad-X mixer --- */
  static const float kp = 1.2f, ki = 0.4f, kd = 0.02f;
  float u[3];
  for (int i = 0; i < 3; i++) {
    float sp = 0.1f * k_sinf(t * 0.25f * (float)(i + 1));
    float e = sp - c->x[i];
    c->integ[i] += e * DT;
    if (c->integ[i] > 0.5f) c->integ[i] = 0.5f;
    if (c->integ[i] < -0.5f) c->integ[i] = -0.5f;
    float d = (e - c->prev_err[i]) * 1000.0f;
    c->prev_err[i] = e;
    u[i] = kp * e + ki * c->integ[i] + kd * d;
    c->u[i] = u[i];
  }
  const float thr = 0.5f;
  float m[4] = { thr + u[0] - u[1] + u[2], thr - u[0] - u[1] - u[2],
                 thr - u[0] + u[1] + u[2], thr + u[0] + u[1] - u[2] };
  uint32_t h = c->hash;
  for (int i = 0; i < 4; i++) {
    if (m[i] < 0.0f) m[i] = 0.0f;
    if (m[i] > 1.0f) m[i] = 1.0f;
    c->motor[i] = m[i];
    h = mix(h, fbits(m[i]));
  }
  for (int i = 0; i < N; i++) h = mix(h, fbits(c->x[i]));
  c->hash = h;
  return h;
}

/* ================================================================== */
/* dsp: 1024-pt complex FFT + power spectrum, 64x64 matmul             */
/* ================================================================== */
static float sig_re[FFT_N], sig_im[FFT_N], tw_re[FFT_N / 2], tw_im[FFT_N / 2];
static float w_re[FFT_N], w_im[FFT_N], pwr[FFT_N / 2];
static float MA[MM_N * MM_N] BIGBSS, MB[MM_N * MM_N] BIGBSS, MC[MM_N * MM_N] BIGBSS;
static uint16_t brev[FFT_N];

void dsp_init(void) {
  uint32_t s = 12345u;
  for (int i = 0; i < FFT_N; i++) {
    float t = (float)i;
    s = s * 1103515245u + 12345u;
    float noise = (float)((int32_t)(s >> 16) & 0x3ff) * (1.0f / 1024.0f) - 0.5f;
    sig_re[i] = k_sinf(t * 0.0981748f) + 0.5f * k_sinf(t * 0.6135923f) + 0.25f * k_cosf(t * 1.9634954f) + 0.1f * noise;
    sig_im[i] = 0.0f;
  }
  for (int i = 0; i < FFT_N / 2; i++) {
    float a = -K_2PI * (float)i / (float)FFT_N;
    tw_re[i] = k_cosf(a); tw_im[i] = k_sinf(a);
  }
  for (int i = 0; i < FFT_N; i++) {
    int r = 0; for (int b = 0; b < 10; b++) if (i & (1 << b)) r |= 1 << (9 - b);
    brev[i] = (uint16_t)r;
  }
  for (int i = 0; i < MM_N; i++)
    for (int j = 0; j < MM_N; j++) {
      MA[i * MM_N + j] = (float)((i * 7 + j * 3) % 17) * 0.125f - 1.0f;
      MB[i * MM_N + j] = (float)((i * 5 + j * 11) % 13) * 0.0625f - 0.375f;
    }
}

uint32_t dsp_job(void) {
  for (int i = 0; i < FFT_N; i++) { w_re[brev[i]] = sig_re[i]; w_im[brev[i]] = sig_im[i]; }
  for (int len = 2; len <= FFT_N; len <<= 1) {
    int half = len >> 1, step = FFT_N / len;
    for (int i = 0; i < FFT_N; i += len)
      for (int j = 0; j < half; j++) {
        float wr = tw_re[j * step], wi = tw_im[j * step];
        int a = i + j, b = a + half;
        float xr = w_re[b] * wr - w_im[b] * wi;
        float xi = w_re[b] * wi + w_im[b] * wr;
        w_re[b] = w_re[a] - xr; w_im[b] = w_im[a] - xi;
        w_re[a] = w_re[a] + xr; w_im[a] = w_im[a] + xi;
      }
  }
  uint32_t h = 0x811c9dc5u; int peak = 0; float pmax = 0.0f;
  for (int i = 0; i < FFT_N / 2; i++) {
    pwr[i] = (w_re[i] * w_re[i] + w_im[i] * w_im[i]) * (1.0f / (float)FFT_N);
    if (pwr[i] > pmax) { pmax = pwr[i]; peak = i; }
    h = mix(h, fbits(pwr[i]));
  }
  h = mix(h, (uint32_t)peak);
  for (int i = 0; i < MM_N; i++)
    for (int j = 0; j < MM_N; j++) {
      float s = 0.0f;
      for (int k = 0; k < MM_N; k++) s += MA[i * MM_N + k] * MB[k * MM_N + j];
      MC[i * MM_N + j] = s;
    }
  for (int i = 0; i < MM_N * MM_N; i += 7) h = mix(h, fbits(MC[i]));
  return h;
}

/* ================================================================== */
/* mem: 1 MB pool = 4 slots of 256 KB. Slot 0 holds a fixed pattern;   */
/* each job copies it to slot 1..3, CRCs the copy and compares it.     */
/* ================================================================== */
static uint32_t pool[4 * MEM_BYTES / 4] BIGBSS;
static uint32_t crc_tab[256];
static uint32_t pattern_crc;

static uint32_t crc32_buf(const uint8_t *p, size_t n) {
  uint32_t c = 0xffffffffu;
  while (n--) c = crc_tab[(c ^ *p++) & 0xff] ^ (c >> 8);
  return ~c;
}
static void copy_words(uint32_t *d, const uint32_t *s, size_t words) {
  for (size_t i = 0; i + 8 <= words; i += 8) {
    uint32_t a0 = s[i], a1 = s[i + 1], a2 = s[i + 2], a3 = s[i + 3];
    uint32_t a4 = s[i + 4], a5 = s[i + 5], a6 = s[i + 6], a7 = s[i + 7];
    d[i] = a0; d[i + 1] = a1; d[i + 2] = a2; d[i + 3] = a3;
    d[i + 4] = a4; d[i + 5] = a5; d[i + 6] = a6; d[i + 7] = a7;
  }
}

void mem_init(void) {
  for (uint32_t i = 0; i < 256; i++) {
    uint32_t c = i;
    for (int k = 0; k < 8; k++) c = (c & 1) ? 0xedb88320u ^ (c >> 1) : c >> 1;
    crc_tab[i] = c;
  }
  uint32_t s = 0x2545F491u;
  for (uint32_t i = 0; i < MEM_BYTES / 4; i++) { s ^= s << 13; s ^= s >> 17; s ^= s << 5; pool[i] = s; }
  pattern_crc = crc32_buf((const uint8_t *)pool, MEM_BYTES);
}
uint32_t mem_expected(uint32_t seed) { (void)seed; return pattern_crc; }

uint32_t mem_job(uint32_t seed) {
  uint32_t *src = pool, *dst = pool + (1 + seed % 3) * (MEM_BYTES / 4);
  copy_words(dst, src, MEM_BYTES / 4);
  uint32_t crc = crc32_buf((const uint8_t *)dst, MEM_BYTES);
  for (uint32_t i = 0; i < MEM_BYTES / 4; i += 1) if (dst[i] != src[i]) return 0;
  return crc;
}
