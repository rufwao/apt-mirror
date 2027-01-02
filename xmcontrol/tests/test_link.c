#include "../core/xm_link.h"
#include <assert.h>
#include <string.h>
#include <stdio.h>
static xm_frame frame(uint8_t type,uint8_t seq,const uint8_t *data,size_t n){
    xm_frame f={.type=type,.seq=seq,.length=n};if(n)memcpy(f.data,data,n);return f;
}
static unsigned reply(xm_link *l,uint8_t seq,const uint8_t *p,size_t n){xm_frame f=frame(XM_DATA1,seq,p,n);return xm_link_frame(l,&f);}
static unsigned ack(xm_link *l,uint8_t seq){xm_frame f=frame(XM_ACK,seq,0,0);return xm_link_frame(l,&f);}
int main(void){
    xm_link l;xm_link_init(&l);uint8_t out[XM_MAX_FRAME];
    const uint8_t init[]={1,0,3,0,0,0,0,0},lr[]={0x23,9,92,0,90,1},cas[]={0x23,10,80,0},mode[]={0x67,0x15,1,1,0,2,0,20};
    assert(l.left==-1&&l.case_battery==-1&&xm_link_query(&l,out,sizeof out));
    assert(ack(&l,0)==0&&l.ack==false); // wrong sequence
    assert(reply(&l,1,init,sizeof init)&XM_LINK_ACK);
    assert(ack(&l,1)&XM_LINK_SEND&&l.index==1&&l.seq==1);
    assert(reply(&l,1,init,sizeof init)&XM_LINK_DUP&&l.index==1);
    assert(ack(&l,0)==0);
    assert(reply(&l,0,lr,sizeof lr)&XM_LINK_SEND&&l.left==92&&l.right==90);
    assert(ack(&l,1)==0);assert(reply(&l,1,cas,sizeof cas)&XM_LINK_SEND&&l.case_battery==80);
    assert(reply(&l,0,mode,sizeof mode)&XM_LINK_UPDATE);
    assert(ack(&l,0)&XM_LINK_DONE&&l.mode==XM_NC&&l.wind==2&&l.ambient==20&&!l.failed);
    xm_link_init(&l);assert(xm_link_timeout(&l)&XM_LINK_SEND);assert(xm_link_timeout(&l)&XM_LINK_ERROR);
    xm_link_init(&l);assert(ack(&l,1)==0);assert(xm_link_timeout(&l)&XM_LINK_ERROR);
    xm_link_init(&l);const uint8_t v1[]={1,0,0x40,0x10};assert(reply(&l,0,v1,sizeof v1)&XM_LINK_ERROR);
    xm_link_init(&l);ack(&l,1);reply(&l,1,init,sizeof init);ack(&l,0);reply(&l,0,lr,sizeof lr);
    ack(&l,1);assert(xm_link_timeout(&l)&XM_LINK_SEND&&l.left==92&&l.case_battery==-1&&l.index==3);
    ack(&l,0); // keep an acknowledged timeout independent of prior results
    assert(xm_link_timeout(&l)&XM_LINK_DONE&&l.mode==-1&&l.left==92);
    xm_link_init(&l);ack(&l,1);reply(&l,1,init,sizeof init);ack(&l,0);
    const uint8_t wrong[]={0x25,9,99,0,99,0};assert(!(reply(&l,0,wrong,sizeof wrong)&XM_LINK_SEND));
    const uint8_t invalid[]={0x23,9,101,0,90,0};assert(reply(&l,1,invalid,sizeof invalid)&XM_LINK_SEND&&l.unknown_layouts==1&&l.left==-1);
    puts("XM4 read-only link transaction tests passed");
}
