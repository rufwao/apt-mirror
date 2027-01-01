#include "../Logic.h"
#include <assert.h>
#include <stdio.h>
int main(void) {
 PFRect a={10,10,50,50},b={70,70,50,50},native={0,70,150,65};
 PFRect both=pf_union(a,b);
 assert(pf_equal(both,(PFRect){10,10,110,110}));
 assert(pf_equal(pf_fit(both,native,false,8,10,0,0,0,0),(PFRect){2,0,126,130}));
 assert(pf_equal(pf_fit(both,native,false,20,18,0,0,0,0),(PFRect){-10,-8,150,146}));
 assert(pf_equal(pf_fit(both,native,true,0,0,180,120,5,-5),(PFRect){-10,37.5,180,120}));
 assert(pf_equal(pf_fit((PFRect){0},native,false,5,5,0,0,0,0),native));
 assert(pf_equal(pf_fit(both,native,true,0,0,-2,30,0,0),native));
 assert(pf_bottom_pan(830,844,10,-90));
 assert(!pf_bottom_pan(780,844,0,-90));
 assert(!pf_bottom_pan(830,844,80,-90));
 assert(!pf_bottom_pan(830,844,0,-20));
 assert(!pf_bottom_pan(830,844,0,80));
 assert(pf_cc_background_gesture(true,true,true,false));
 assert(!pf_cc_background_gesture(true,false,true,false));
 assert(!pf_cc_background_gesture(true,true,false,false));
 assert(!pf_cc_background_gesture(true,true,true,true));
 assert(!pf_cc_background_gesture(false,true,true,false));
 assert(pf_equal(pf_intersect((PFRect){-5,700,400,160},(PFRect){6,6,378,832}),(PFRect){6,700,378,138}));
 assert(!pf_valid(pf_intersect((PFRect){0,0,10,10},(PFRect){20,20,10,10})));
 assert(pf_equal(pf_intersect(both,(PFRect){0,0,200,200}),both));
 assert(pf_bottom_pan_fast(830,844,8,-36));
 assert(!pf_bottom_pan_fast(830,844,40,-36));
 assert(!pf_bottom_pan_fast(780,844,0,-90));
 assert(!pf_bottom_pan_fast(830,844,0,-20));
 assert(fabs(pf_animation_factor(0.7,1,10)-10)<1e-6);
 assert(fabs(pf_animation_factor(0.35,1,10)-5)<1e-6);
 assert(pf_animation_factor(0.03,1,10)==1);
 assert(pf_animation_factor(0,1,10)==1);
 assert(pf_animation_factor(1,0,10)==1);
 puts("DockFit geometry + CCExit gesture/animation: 28 assertions passed");
}
