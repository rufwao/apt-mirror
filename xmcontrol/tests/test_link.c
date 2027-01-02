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
    const uint8_t init[]={1,0,3,0,0,0,0,0},lr[]={0x23,9,92,0,90,1,20,20},cas[]={0x23,10,80,0,30},mode[]={0x67,0x15,1,1,0,2,0,20};
    assert(l.left==-1&&l.case_battery==-1&&xm_link_query(&l,out,sizeof out));
    assert(ack(&l,0)==0&&l.ack==false); // wrong sequence
    assert(reply(&l,1,init,sizeof init)&XM_LINK_ACK);
    assert(ack(&l,1)&XM_LINK_SEND&&l.index==1&&l.seq==1);
    assert(reply(&l,1,init,sizeof init)&XM_LINK_DUP&&l.index==1);
    assert(ack(&l,0)==0);
    assert(reply(&l,0,lr,sizeof lr)&XM_LINK_SEND&&l.left==92&&l.right==90);
    assert(ack(&l,1)==0);assert(reply(&l,1,cas,sizeof cas)&XM_LINK_SEND&&l.case_battery==80);
    assert(reply(&l,0,mode,sizeof mode)&XM_LINK_UPDATE);
    assert(ack(&l,0)&XM_LINK_DONE&&l.mode==XM_NC&&l.nc_value==2&&l.ambient==20&&!l.failed);
    assert(l.left_threshold==20&&l.right_threshold==20&&l.case_threshold==30);
    const uint8_t ntfy[]={0x25,9,89,0,87,0,20,20};
    assert(reply(&l,1,ntfy,sizeof ntfy)&XM_LINK_UPDATE&&l.left==89);
    assert(reply(&l,1,ntfy,sizeof ntfy)&XM_LINK_DUP);
    assert(xm_link_begin_mode(&l,XM_TRANSPARENCY)&&l.seq==0&&!l.payload_valid);
    assert(!xm_link_begin_mode(&l,XM_OFF));
    assert(ack(&l,1)==0);
    assert(reply(&l,0,mode,sizeof mode)&XM_LINK_SEND&&l.index==1&&l.seq==1);
    xm_decoder dec={0};xm_frame sent={0};size_t bytes=xm_link_query(&l,out,sizeof out);
    for(size_t j=0;j<bytes;j++)xm_decode_byte(&dec,out[j],&sent);
    const uint8_t expected[]={0x68,0x15,1,1,1,2,0,20};
    assert(sent.length==8&&!memcmp(sent.data,expected,8));
    assert(ack(&l,0)&XM_LINK_SEND&&l.index==2&&!l.mode_change_confirmed);
    uint8_t ambient[]={0x67,0x15,1,1,1,2,0,20};
    assert(reply(&l,1,ambient,sizeof ambient)&XM_LINK_UPDATE);
    assert(ack(&l,1)&XM_LINK_DONE&&l.mode_change_confirmed&&l.mode==XM_TRANSPARENCY);
    assert(xm_link_begin_read(&l)&&l.seq==1);
    assert(xm_link_timeout(&l)&XM_LINK_SEND);
    assert(xm_link_timeout(&l)&XM_LINK_ERROR);

    xm_link_init(&l);assert(xm_link_timeout(&l)&XM_LINK_SEND);assert(xm_link_timeout(&l)&XM_LINK_ERROR);
    xm_link_init(&l);assert(ack(&l,1)==0);assert(xm_link_timeout(&l)&XM_LINK_ERROR);
    xm_link_init(&l);const uint8_t v1[]={1,0,0x40,0x10};assert(reply(&l,0,v1,sizeof v1)&XM_LINK_ERROR);
    xm_link_init(&l);ack(&l,1);reply(&l,1,init,sizeof init);ack(&l,0);reply(&l,0,lr,sizeof lr);
    ack(&l,1);assert(xm_link_timeout(&l)&XM_LINK_SEND&&l.left==92&&l.case_battery==-1&&l.index==3);
    ack(&l,0); // keep an acknowledged timeout independent of prior results
    assert(xm_link_timeout(&l)&XM_LINK_DONE&&l.mode==-1&&l.left==92);
    xm_link_init(&l);ack(&l,1);reply(&l,1,init,sizeof init);ack(&l,0);
    const uint8_t wrong[]={0x25,9,99,0,99,0};assert(!(reply(&l,0,wrong,sizeof wrong)&XM_LINK_SEND));
    const uint8_t invalid[]={0x23,9,101,0,90,0,20,20};assert(reply(&l,1,invalid,sizeof invalid)&XM_LINK_SEND&&l.unknown_layouts==2&&l.left==-1);
    xm_link_init(&l);ack(&l,1);reply(&l,1,init,sizeof init);ack(&l,0);reply(&l,0,lr,sizeof lr);ack(&l,1);reply(&l,1,cas,sizeof cas);ack(&l,0);reply(&l,0,mode,sizeof mode);
    assert(xm_link_begin_mode(&l,XM_OFF));ack(&l,1);reply(&l,1,mode,sizeof mode);
    assert(l.index==1);assert(xm_link_timeout(&l)&XM_LINK_ERROR&&l.retries==0&&!l.mode_change_confirmed);
    // Fresh iAP: stale case RET precedes first handshake, and stale ACKs
    // cannot acknowledge a GET not yet sent. Start with Sonitus-style bit 1.
    xm_link_init(&l);xm_link_start_iap(&l);assert(l.seq==1&&l.iap_resync);
    xm_frame stale=frame(XM_DATA1,0,cas,sizeof cas);
    assert(xm_link_drain_frame(&l,&stale)==XM_LINK_ACK&&l.case_battery==-1&&!l.reply);
    xm_frame oldAck=frame(XM_ACK,0,0,0);
    assert(xm_link_drain_frame(&l,&oldAck)==0&&!l.ack);
    assert(xm_link_timeout(&l)&XM_LINK_SEND&&l.seq==0&&l.retries==1&&!l.ack&&!l.reply);
    assert(!(ack(&l,0)&XM_LINK_SEND)&&!l.ack);
    assert(reply(&l,0,init,sizeof init)&XM_LINK_UPDATE&&l.reply); // same bit as drained RET, distinct protocol response
    assert(ack(&l,1)&XM_LINK_SEND&&l.index==1);
    assert(!xm_link_begin_mode(&l,XM_NC));
    xm_link_init(&l);xm_link_start_iap(&l);assert(ack(&l,0)==0&&l.ack);
    assert(xm_link_timeout(&l)&XM_LINK_ERROR); // do not resync without reply to an accepted GET
    xm_link_init(&l);xm_link_start_iap(&l);reply(&l,0,init,sizeof init);
    assert(xm_link_timeout(&l)&XM_LINK_ERROR); // missing ACK never authorizes writes
    xm_link_init(&l);xm_link_start_iap(&l);assert(xm_link_timeout(&l)&XM_LINK_SEND);
    assert(xm_link_timeout(&l)&XM_LINK_ERROR&&l.failed);
    puts("XM4 persistent link/verified-mode transaction tests passed");
}
