#include "../core/xm_diag.h"
#include <assert.h>
int main(void){
  for(int flags=0;flags<16;flags++){
    bool expected=(flags==3);
    assert(xm_diag_precheck(flags&1,flags&2,flags&4,flags&8,15.0)==expected);
  }
  assert(!xm_diag_precheck(true,true,false,false,14.999));
  assert(!xm_diag_precheck(true,true,false,false,300.1));
  assert(xm_diag_precheck(true,true,false,false,300.0));
  for(int i=0;i<8;i++)assert(xm_diag_runtime_gate(i&1,i&2,i&4)==(i==7));
}
