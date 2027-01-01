#include "../Logic.h"
#include <assert.h>
#include <stdio.h>
int main(void) {
 PFRect a={10,10,50,50},b={70,70,50,50},native={0,70,150,65};
 PFRect both=pf_union(a,b);
 assert(pf_equal(both,(PFRect){10,10,110,110}));
 assert(pf_equal(pf_fit(both,native,false,8,10,0,0,0,0),(PFRect){2,0,126,130}));
 assert(pf_equal(pf_fit(both,native,true,0,0,180,120,5,-5),(PFRect){-10,37.5,180,120}));
 assert(pf_equal(pf_fit((PFRect){0},native,false,5,5,0,0,0,0),native));
 assert(pf_equal(pf_fit(both,native,true,0,0,-2,30,0,0),native));
 assert(pf_bottom_pan(830,844,10,-90));
 assert(!pf_bottom_pan(780,844,0,-90));
 assert(!pf_bottom_pan(830,844,80,-90));
 assert(!pf_bottom_pan(830,844,0,-20));
 assert(!pf_bottom_pan(830,844,0,80));
 puts("DockFit geometry + CCExit gesture: 10 assertions passed");
}
