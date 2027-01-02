#include "xm_link.h"
#include <string.h>
static const uint8_t queries[][2]={{0x00,0x00},{0x22,0x09},{0x22,0x0a},{0x66,0x15}};
void xm_link_init(xm_link *l){memset(l,0,sizeof *l);l->left=l->right=l->case_battery=l->mode=l->wind=l->ambient=-1;}
size_t xm_link_query(const xm_link *l,uint8_t *out,size_t cap){
    if(!l||l->done||l->index>=4)return 0;
    return xm_encode(XM_DATA1,l->seq,queries[l->index],2,out,cap);
}
static unsigned fail(xm_link *l){l->done=l->failed=true;return XM_LINK_DONE|XM_LINK_ERROR;}
static unsigned advance(xm_link *l){
    l->seq=l->next_seq;l->ack=l->reply=false;l->retries=0;
    if(++l->index==4){l->done=true;return XM_LINK_DONE;}
    return XM_LINK_SEND;
}
static bool matching(const xm_link *l,const xm_frame *f){
    if(f->type!=XM_DATA1||f->length<2||l->index>=4)return false;
    uint8_t q=queries[l->index][0],t=queries[l->index][1];
    return f->data[0]==(uint8_t)(q+1)&&f->data[1]==t;
}
static unsigned parse(xm_link *l,const xm_frame *f){
    if(l->index==0){
        // Real v2 responses have eight bytes. Never continue on a v1 reply.
        if(f->length!=8)return fail(l);
    }else if(l->index==1){
        // 23 09 L Lcharging R Rcharging. Unknown longer layouts are logged
        // separately and deliberately not interpreted before a packet capture.
        if(f->length==6&&f->data[2]<=100&&f->data[4]<=100){
            l->left=f->data[2]?f->data[2]:-1;l->right=f->data[4]?f->data[4]:-1;
        }else l->unknown_layouts++;
    }else if(l->index==2){
        if(f->length==4&&f->data[2]<=100)l->case_battery=f->data[2];
        else l->unknown_layouts++;
    }else if(l->index==3){
        if(f->length==8&&f->data[3]<=1&&f->data[4]<=1&&f->data[7]<=20){
            l->mode=!f->data[3]?XM_OFF:f->data[4]?XM_TRANSPARENCY:XM_NC;
            l->wind=f->data[5];l->ambient=f->data[7]; // raw wind field, not a confirmed mode
        }else l->unknown_layouts++;
    }
    return XM_LINK_UPDATE;
}
unsigned xm_link_frame(xm_link *l,const xm_frame *f){
    if(!l||!f||l->done)return 0;
    unsigned e=0;
    if(f->type==XM_ACK){
        if(f->length==0&&f->seq==(uint8_t)(l->seq^1)){l->ack=true;l->next_seq=f->seq;}
    }else if(f->type==XM_DATA1||f->type==XM_DATA2){
        l->ack_seq=f->seq^1;e|=XM_LINK_ACK;
        if(l->have_rx&&l->last_rx==f->seq)return e|XM_LINK_DUP;
        l->have_rx=true;l->last_rx=f->seq;
        if(matching(l,f)&&!l->reply){
            e|=parse(l,f);
            if(l->done)return e;
            l->reply=true;
        }
    }
    if(l->ack&&l->reply)e|=advance(l);
    return e;
}
unsigned xm_link_timeout(xm_link *l){
    if(!l||l->done)return 0;
    l->timeouts++;
    if(!l->ack){
        if(l->retries++==0)return XM_LINK_SEND;
        return fail(l);
    }
    // No protocol acknowledgement of a response: never guess a table.
    if(l->index==0)return fail(l);
    // For a missing optional battery/mode reply, keep confirmed values and
    // progress only because the request was already acknowledged.
    return advance(l)|XM_LINK_UPDATE;
}
