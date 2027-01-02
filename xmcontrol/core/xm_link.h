#ifndef XM_LINK_H
#define XM_LINK_H
#include "xm_core.h"
// One physical session, many bounded request batches; packet sequence and
// duplicate detection belong to the physical session, not each transaction.
enum { XM_LINK_SEND=1, XM_LINK_ACK=2, XM_LINK_DONE=4, XM_LINK_UPDATE=8, XM_LINK_DUP=16, XM_LINK_ERROR=32 };
typedef enum {XM_LINK_INITIAL, XM_LINK_READ, XM_LINK_MODE} xm_link_op;
typedef struct {
    unsigned index,retries,timeouts;
    uint8_t seq,ack_seq,last_rx,next_seq;
    bool ack,reply,have_rx,done,failed;
    xm_link_op op;
    int left,right,case_battery,mode,nc_value,ambient;
    int left_threshold,right_threshold,case_threshold;
    unsigned left_serial,right_serial,case_serial,mode_serial,event_serial;
    unsigned unknown_layouts;
    uint8_t mode_payload[8];
    bool payload_valid,mode_change_confirmed,partial,iap_resync;
    xm_mode requested_mode;
} xm_link;
void xm_link_init(xm_link *l);
void xm_link_start_iap(xm_link *l);
unsigned xm_link_drain_frame(xm_link *l,const xm_frame *f);
bool xm_link_begin_read(xm_link *l);
bool xm_link_begin_mode(xm_link *l,xm_mode target);
size_t xm_link_query(const xm_link *l,uint8_t *out,size_t cap);
unsigned xm_link_frame(xm_link *l,const xm_frame *f);
unsigned xm_link_timeout(xm_link *l);
#endif
