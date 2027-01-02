#ifndef XM_LINK_H
#define XM_LINK_H
#include "xm_core.h"
// Read-only, fixed XM4 query sequence verified against source and hardware
// report (sony-device-center #56, WF-1000XM4 firmware 2.3.1).
enum { XM_LINK_SEND=1, XM_LINK_ACK=2, XM_LINK_DONE=4, XM_LINK_UPDATE=8, XM_LINK_DUP=16, XM_LINK_ERROR=32 };
typedef struct {
    unsigned index,retries,timeouts;
    uint8_t seq,ack_seq,last_rx,next_seq;
    bool ack,reply,have_rx,done,failed;
    int left,right,case_battery,mode,wind,ambient;
    unsigned unknown_layouts;
} xm_link;
void xm_link_init(xm_link *l);
size_t xm_link_query(const xm_link *l,uint8_t *out,size_t cap);
unsigned xm_link_frame(xm_link *l,const xm_frame *f);
unsigned xm_link_timeout(xm_link *l);
#endif
