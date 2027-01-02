#include "xm_link.h"
#include <string.h>
static const uint8_t initial[][2]={{0x00,0x00},{0x22,0x09},{0x22,0x0a},{0x66,0x15}};
static const uint8_t reading[][2]={{0x22,0x09},{0x22,0x0a},{0x66,0x15}};
static unsigned count(const xm_link *l){return l->op==XM_LINK_INITIAL?4:3;}
void xm_link_init(xm_link *l){memset(l,0,sizeof *l);l->left=l->right=l->case_battery=l->mode=l->nc_value=l->ambient=l->left_threshold=l->right_threshold=l->case_threshold=-1;}
static bool begin(xm_link *l,xm_link_op op){
    if(!l||!l->done||l->failed)return false;
    l->op=op;l->partial=false;l->index=l->retries=0;l->ack=l->reply=l->done=l->mode_change_confirmed=false;
    return true;
}
void xm_link_start_iap(xm_link *l){if(l&&l->op==XM_LINK_INITIAL&&l->index==0&&!l->ack&&!l->reply){l->seq=1;l->iap_resync=true;}}
bool xm_link_begin_read(xm_link *l){return begin(l,XM_LINK_READ);}
bool xm_link_begin_mode(xm_link *l,xm_mode mode){
    if(mode!=XM_NC&&mode!=XM_TRANSPARENCY&&mode!=XM_OFF)return false;
    if(!begin(l,XM_LINK_MODE))return false;
    l->requested_mode=mode;l->payload_valid=false; // always query fresh mode before mutation
    return true;
}
static bool writing(const xm_link *l){return l->op==XM_LINK_MODE&&l->index==1;}
static bool command(const xm_link *l,uint8_t *p,size_t *n){
    if(!l||l->done||l->index>=count(l))return false;
    if(l->op==XM_LINK_MODE){
        if(writing(l)){
            if(!l->payload_valid)return false;
            memcpy(p,l->mode_payload,8);
            p[0]=0x68;p[2]=1;p[3]=l->requested_mode==XM_OFF?0:1;
            if(l->requested_mode!=XM_OFF)p[4]=l->requested_mode==XM_TRANSPARENCY?1:0;
            // Preserve voice, ambient level, NC value; restore standard NC
            // dual value only for a confirmed 0 on an NC transition.
            if(l->requested_mode==XM_NC&&p[5]==0)p[5]=2;
            *n=8;return true;
        }
        p[0]=0x66;p[1]=0x15;*n=2;return true;
    }
    memcpy(p,l->op==XM_LINK_INITIAL?initial[l->index]:reading[l->index],2);*n=2;return true;
}
size_t xm_link_query(const xm_link *l,uint8_t *out,size_t cap){
    uint8_t p[8];size_t n=0;if(!command(l,p,&n))return 0;
    return xm_encode(XM_DATA1,l->seq,p,n,out,cap);
}
static unsigned fail(xm_link *l){l->done=l->failed=true;l->mode_change_confirmed=false;return XM_LINK_DONE|XM_LINK_ERROR;}
static unsigned advance(xm_link *l){
    l->seq=l->next_seq;l->ack=l->reply=false;l->retries=0;
    if(++l->index==count(l)){l->done=true;return XM_LINK_DONE;}
    return XM_LINK_SEND;
}
static bool matching(const xm_link *l,const xm_frame *f){
    uint8_t q[8];size_t n=0;
    return !writing(l)&&f->type==XM_DATA1&&f->length>=2&&command(l,q,&n)&&f->data[0]==(uint8_t)(q[0]+1)&&f->data[1]==q[1];
}
static bool parse_battery(xm_link *l,const xm_frame *f){
    const uint8_t *p=f->data;
    // Exact WF-1000XM4 on-device confirmed threshold payload lengths, as well
    // as documented non-threshold standard types. Never extrapolate.
    bool lr=(p[1]==9&&f->length==8)||(p[1]==1&&f->length==6);
    bool cas=(p[1]==10&&f->length==5)||(p[1]==2&&f->length==4);
    if(lr&&p[2]<=100&&p[4]<=100){
        l->left=p[2]?p[2]:-1;l->right=p[4]?p[4]:-1;
        l->left_threshold=p[1]==9?p[6]:-1;l->right_threshold=p[1]==9?p[7]:-1;
        l->left_serial=l->right_serial=++l->event_serial;return true;
    }
    if(cas&&p[2]<=100){
        l->case_battery=p[2];l->case_threshold=p[1]==10?p[4]:-1;
        l->case_serial=++l->event_serial;return true;
    }
    return false;
}
static bool parse_mode(xm_link *l,const xm_frame *f,bool solicited){
    const uint8_t *p=f->data;
    if(f->length!=8||p[1]!=0x15||p[2]!=1||p[3]>1||p[4]>1||p[5]>2||p[6]>1||p[7]>20)return false;
    l->mode=!p[3]?XM_OFF:p[4]?XM_TRANSPARENCY:XM_NC;
    l->nc_value=p[5];l->ambient=p[7];l->mode_serial=++l->event_serial;
    // Keep mutation payload separate from unsolicited UI notifications.
    if(solicited){memcpy(l->mode_payload,p,8);l->payload_valid=true;}
    return true;
}
static unsigned parse(xm_link *l,const xm_frame *f){
    if(l->op==XM_LINK_INITIAL&&l->index==0){
        if(f->length!=8)return fail(l);
        return XM_LINK_UPDATE;
    }
    bool ok=false;
    if(f->data[0]==0x23)ok=parse_battery(l,f);
    else if(f->data[0]==0x67)ok=parse_mode(l,f,true);
    if(!ok){
        l->unknown_layouts++;l->partial=true;
        if(f->data[0]==0x67)l->mode=-1;
        if(l->op==XM_LINK_MODE)return fail(l);
    }
    if(l->op==XM_LINK_MODE&&l->index==2)l->mode_change_confirmed=ok&&l->mode==(int)l->requested_mode;
    return XM_LINK_UPDATE;
}
// Drain pre-existing iAP packets before the first GET. ACK only data;
// never allow an old ACK or response to complete a new transaction.
unsigned xm_link_drain_frame(xm_link *l,const xm_frame *f){
    if(!l||!f||(f->type!=XM_DATA1&&f->type!=XM_DATA2))return 0;
    unsigned e=XM_LINK_ACK;l->ack_seq=f->seq^1;
    l->have_rx=true;l->last_rx=f->seq;
    // Buffered RETs may predate this session; never publish them as fresh readings.
    (void)f;
    return e;
}
unsigned xm_link_frame(xm_link *l,const xm_frame *f){
    if(!l||!f)return 0;
    unsigned e=0;
    if(f->type==XM_ACK){
        if(!l->done&&f->length==0&&f->seq==(uint8_t)(l->seq^1)){
            l->ack=true;l->next_seq=f->seq;
            if(writing(l))l->reply=true; // ACK accepts SET, next command verifies physically reported mode
        }
    }else if(f->type==XM_DATA1||f->type==XM_DATA2){
        l->ack_seq=f->seq^1;e|=XM_LINK_ACK;
        if(l->have_rx&&l->last_rx==f->seq){
            // During first protocol GET only, a stale queued DATA followed by
            // a fresh differently typed protocol reply can reuse its bit.
            // Never relax duplicate handling during a setting write.
            if(!(l->op==XM_LINK_INITIAL&&l->index==0&&!l->reply&&matching(l,f)&&f->length==8))return e|XM_LINK_DUP;
        }
        l->have_rx=true;l->last_rx=f->seq;
        if(f->type==XM_DATA1&&f->length>=2){
            if(!l->done&&matching(l,f)&&!l->reply){
                e|=parse(l,f);if(l->done)return e;l->reply=true;
            }else if(f->data[0]==0x25||f->data[0]==0x69){
                bool ok=f->data[0]==0x25?parse_battery(l,f):parse_mode(l,f,false);
                if(ok)e|=XM_LINK_UPDATE;else l->unknown_layouts++;
            }
        }
    }
    if(!l->done&&l->ack&&l->reply)e|=advance(l);
    return e;
}
unsigned xm_link_timeout(xm_link *l){
    if(!l||l->done)return 0;
    l->timeouts++;
    // Do not retry a mode mutation blindly when ACK is lost. Release the
    // physical session, mark unknown, and require a fresh read on reconnect.
    if(writing(l)||l->op==XM_LINK_MODE)return fail(l);
    if(l->op==XM_LINK_INITIAL&&l->index==0){
        // EASession may retain the peer's previous alternating-bit state.
        // A fresh iAP session starts with 1 in Sonitus; try the other bit
        // exactly once for a harmless read, never for a mutation.
        if(l->iap_resync){if(l->ack||l->reply)return fail(l);if(l->retries++==0){l->seq^=1;l->ack=l->reply=false;return XM_LINK_SEND;}}
        else if(!l->ack&&l->retries++==0)return XM_LINK_SEND;
        return fail(l);
    }
    if(!l->ack){
        if(l->retries++==0)return XM_LINK_SEND;
        return fail(l);
    }
    // Acked optional query timed out, keep last known values and move forward.
    l->partial=true;if((l->op==XM_LINK_INITIAL&&l->index==3)||(l->op==XM_LINK_READ&&l->index==2))l->mode=-1;
    return advance(l)|XM_LINK_UPDATE;
}
