/* kernels.h - portable workload kernels for the RTOS comparison
 *   ctrl : 1 kHz flight-control step (sensor synth, quaternion AHRS, 6-state Kalman, 3x PID, mixer)
 *   dsp  : 1024-pt complex FFT + power spectrum + 64x64 float matmul (48 KB working set)
 *   mem  : 256 KB memcpy + CRC32 + compare over a 1 MB DDR buffer pool
 * All kernels are pure C, single precision, no libm. Results are hashed (bit patterns)
 * so every platform can be checked against the IEEE-754 reference computed on the host. */
#ifndef KERNELS_H
#define KERNELS_H
#include <stdint.h>
#include <stddef.h>

#define CTRL_NX   6
#define CTRL_NZ   3
#define FFT_N     1024
#define MM_N      64
#define MEM_BYTES (256 * 1024)

typedef struct {
  float q[4];                       /* attitude quaternion           */
  float x[CTRL_NX];                 /* Kalman state                  */
  float P[CTRL_NX * CTRL_NX];       /* covariance                    */
  float integ[3], prev_err[3];      /* PID state                     */
  float motor[4];                   /* mixer output                  */
  float u[3];                       /* last PID output (fed back into the simulated plant) */
  uint32_t hash;                    /* running hash of the outputs   */
  uint32_t k;                       /* step counter                  */
} ctrl_t;

void     ctrl_init(ctrl_t *c);
uint32_t ctrl_step(ctrl_t *c);      /* one 1 ms control step; returns running hash */

void     dsp_init(void);
uint32_t dsp_job(void);             /* FFT + spectrum + matmul; returns result hash */

void     mem_init(void);
uint32_t mem_job(uint32_t seed);    /* memcpy + crc + compare; returns crc (or 0 on mismatch) */
uint32_t mem_expected(uint32_t seed);

float    k_sqrtf(float x);
float    k_sinf(float x);
float    k_cosf(float x);
uint32_t fbits(float f);

#endif
