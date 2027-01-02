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
 assert(pf_dock_safe_top(700,745,720,8)==712);
 assert(pf_dock_safe_top(700,705,720,8)==705);
 assert(pf_dock_safe_top(700,698,720,8)==700);
 assert(pf_cc_early_edge(830,844,2,-15));
 assert(!pf_cc_early_edge(800,844,2,-15));
 assert(!pf_cc_early_edge(830,844,20,-15));
 assert(pf_cc_tap_end(2,2,.12));
 assert(!pf_cc_tap_end(10,10,.12));
 assert(!pf_cc_tap_end(2,2,.6));
 assert(fabs(pf_cc_fade_seconds(160)-.16)<1e-9);
 assert(fabs(pf_cc_fade_seconds(0)-.05)<1e-9);
 assert(fabs(pf_cc_fade_seconds(800)-.5)<1e-9);
 assert(fabs(pf_cc_fade_seconds(NAN)-.16)<1e-9);
 assert(pf_cc_quick_blank(false,false,true,false,false));
 assert(pf_cc_quick_blank(false,false,false,true,false));
 assert(!pf_cc_quick_blank(true,false,true,true,false));
 assert(!pf_cc_quick_blank(false,true,true,true,false));
 assert(!pf_cc_quick_blank(false,false,false,false,false));
 assert(!pf_cc_quick_blank(false,false,true,true,true));
 puts("DockFit geometry + CCExit gesture/animation: 47 assertions passed");
}
