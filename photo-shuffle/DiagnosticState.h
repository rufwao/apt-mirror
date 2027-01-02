#ifndef PSF_DIAGNOSTIC_STATE_H
#define PSF_DIAGNOSTIC_STATE_H
#include <stdint.h>
#define PSF_DIAG_NAME "com.rufwao.photoshufflefix.diagnostic.v2"
enum {
    PSF_D_LOADED = 1u << 0, PSF_D_HOOKED = 1u << 1,
    PSF_D_ACTIVE = 1u << 2, PSF_D_ENABLED = 1u << 3,
    PSF_D_LOG_OK = 1u << 4, PSF_D_LOG_FAILED = 1u << 5,
    PSF_D_EVENT = 1u << 6, PSF_D_ELIGIBLE = 1u << 7
};
static inline uint64_t psf_diag_pack(uint32_t seconds, uint32_t flags) {
    return ((uint64_t)seconds << 32) | flags;
}
static inline uint32_t psf_diag_flags(uint64_t state) { return (uint32_t)state; }
static inline uint32_t psf_diag_seconds(uint64_t state) { return (uint32_t)(state >> 32); }
#define PSF_PREF_NAME "com.rufwao.photoshufflefix.settings.v2"
enum { PSF_P_ACTIVE=1u, PSF_P_DIAG=2u, PSF_P_VALID=4u };
static inline uint64_t psf_pref_pack(uint64_t generation, uint32_t flags) { return (generation<<3)|(flags&7u); }
static inline uint64_t psf_pref_generation(uint64_t state) { return state>>3; }
static inline uint32_t psf_pref_flags(uint64_t state) { return (uint32_t)(state&7u); }
#endif
