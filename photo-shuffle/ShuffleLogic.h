#pragma once
#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>
#define PSF_MAX_MEDIA 500
#define PSF_NO_INDEX ((size_t)-1)
// Only decide, never commit a visit until the renderer confirms the selection.
static inline size_t psf_candidates(const bool *seen,size_t n,size_t avoid,
                                    size_t *out,bool *startNewCycle) {
    if(startNewCycle) *startNewCycle=false;
    if(!seen||!out||!startNewCycle||n<2||n>PSF_MAX_MEDIA) return 0;
    size_t count=0;
    for(size_t i=0;i<n;i++) if(i!=avoid&&!seen[i]) out[count++]=i;
    if(count) return count;
    *startNewCycle=true;
    for(size_t i=0;i<n;i++) if(i!=avoid) out[count++]=i;
    return count;
}
static inline void psf_commit(bool *seen,size_t n,size_t selected,bool newCycle) {
    if(!seen||n>PSF_MAX_MEDIA||selected>=n) return;
    if(newCycle) for(size_t i=0;i<n;i++) seen[i]=false;
    seen[selected]=true;
}
