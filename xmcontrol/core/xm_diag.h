#ifndef XM_DIAG_H
#define XM_DIAG_H
#include <stdbool.h>
// Pure gate, exercised on host CI before native build. A missing prerequisite
// denies a mode command; no fallback path may start a new Sony session.
static inline bool xm_diag_precheck(bool known_version,bool verified_target,bool requested,bool checkpoint_or_busy,double elapsed){
    return known_version&&verified_target&&!requested&&!checkpoint_or_busy&&elapsed>=15.0&&elapsed<=300.0;
}
static inline bool xm_diag_runtime_gate(bool current_identity,bool idle,bool known_version){
    return current_identity&&idle&&known_version;
}
#endif
