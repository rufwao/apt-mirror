#include "../ShuffleLogic.h"
#include "../DiagnosticState.h"
#include <assert.h>
#include <stdio.h>
int main(void) {
    uint64_t packed=psf_diag_pack(1800000000u, PSF_D_LOADED|PSF_D_HOOKED|PSF_D_LOG_FAILED);
    assert(psf_diag_seconds(packed)==1800000000u);
    assert(psf_diag_flags(packed)==(PSF_D_LOADED|PSF_D_HOOKED|PSF_D_LOG_FAILED));
    assert(psf_diag_seconds(psf_diag_pack(UINT32_MAX,0))==UINT32_MAX);
    uint64_t prefs=psf_pref_pack(1800000000123ULL,PSF_P_VALID|PSF_P_ACTIVE);
    assert(psf_pref_generation(prefs)==1800000000123ULL);
    assert(psf_pref_flags(prefs)==(PSF_P_VALID|PSF_P_ACTIVE));
    bool seen[PSF_MAX_MEDIA]={0}, reset=false;
    size_t candidates[PSF_MAX_MEDIA];
    assert(psf_candidates(seen,0,PSF_NO_INDEX,candidates,&reset)==0);
    assert(psf_candidates(seen,1,0,candidates,&reset)==0);
    assert(psf_candidates(seen,PSF_MAX_MEDIA+1,0,candidates,&reset)==0);
    assert(psf_candidates(seen,5,PSF_NO_INDEX,candidates,&reset)==5&&!reset);
    assert(psf_candidates(seen,5,2,candidates,&reset)==4&&!reset);
    assert(candidates[0]==0&&candidates[1]==1&&candidates[2]==3&&candidates[3]==4);
    psf_commit(seen,5,2,false);
    assert(seen[2]&&!seen[0]);
    size_t previous=2;
    for(size_t i=4;i>0;i--) {
        size_t count=psf_candidates(seen,5,previous,candidates,&reset);
        assert(count==i&&!reset);
        size_t chosen=candidates[count/2];
        assert(!seen[chosen]&&chosen!=previous);
        psf_commit(seen,5,chosen,reset); previous=chosen;
    }
    assert(psf_candidates(seen,5,previous,candidates,&reset)==4&&reset);
    for(size_t i=0;i<4;i++) assert(candidates[i]!=previous);
    size_t selected=candidates[0];
    for(size_t i=0;i<5;i++) assert(seen[i]); // no destructive reset on speculative selection
    psf_commit(seen,5,selected,reset);
    for(size_t i=0;i<5;i++) assert(seen[i]==(i==selected));
    // 2-photo cycles must alternate and never return the current picture.
    seen[0]=true; seen[1]=true;
    assert(psf_candidates(seen,2,0,candidates,&reset)==1&&reset&&candidates[0]==1);
    assert(psf_candidates(seen,2,1,candidates,&reset)==1&&reset&&candidates[0]==0);
    // Newly added candidate (unvisited) remains eligible.
    seen[2]=false;
    assert(psf_candidates(seen,3,0,candidates,&reset)==1&&!reset&&candidates[0]==2);
    puts("PhotoShuffleFix logic tests passed (invalid size, candidate filtering, full cycle, no immediate repeats, speculative decision, two-image case, additions).");
}
