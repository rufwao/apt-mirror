#include "../core/xm_core.h"
#include <assert.h>
#include <stdio.h>
#include <string.h>
static xm_decode_result feed(xm_decoder *d,const uint8_t *a,size_t n,xm_frame *f){
    xm_decode_result r=XM_MORE;for(size_t i=0;i<n;i++)r=xm_decode_byte(d,a[i],f);return r;
}
int main(void){
    uint8_t bytes[XM_MAX_FRAME],payload[]={0x3c,0x3d,0x3e,17,0};
    xm_decoder d={0};xm_frame f={0};
    const uint8_t ack[]={0x3e,1,1,0,0,0,0,2,0x3c};
    size_t n=xm_encode(XM_ACK,1,0,0,bytes,sizeof bytes);
    assert(n==sizeof ack&&!memcmp(bytes,ack,n));assert(feed(&d,bytes,n,&f)==XM_FRAME&&f.type==XM_ACK&&f.seq==1);
    n=xm_encode(XM_DATA1,0,payload,sizeof payload,bytes,sizeof bytes);assert(n>sizeof payload+9);
    assert(feed(&d,bytes,n/2,&f)==XM_MORE);assert(feed(&d,bytes+n/2,n-n/2,&f)==XM_FRAME);
    assert(f.length==sizeof payload&&!memcmp(payload,f.data,sizeof payload));
    assert(feed(&d,bytes,n,&f)==XM_FRAME);bytes[n-2]^=1;assert(feed(&d,bytes,n,&f)==XM_INVALID);
    assert(!xm_encode(XM_ACK,0,payload,1,bytes,sizeof bytes));assert(!xm_encode(XM_DATA1,2,payload,1,bytes,sizeof bytes));
    assert(!xm_encode(XM_DATA1,0,payload,1,bytes,2));assert(!xm_encode(XM_DATA1,0,0,1,bytes,sizeof bytes));
    uint8_t max[XM_MAX_PAYLOAD];memset(max,0x3e,sizeof max);n=xm_encode(XM_DATA2,1,max,sizeof max,bytes,sizeof bytes);
    assert(n&&feed(&d,bytes,n,&f)==XM_FRAME&&f.length==sizeof max&&!memcmp(f.data,max,sizeof max));
    const uint8_t too_big[]={0x3e,0xc,0,0,0,1,1};assert(feed(&d,too_big,sizeof too_big,&f)==XM_INVALID);
    const uint8_t bad_escape[]={0x3e,0x3d,0x00};assert(feed(&d,bad_escape,sizeof bad_escape,&f)==XM_INVALID);
    assert(feed(&d,ack,sizeof ack,&f)==XM_FRAME);
    const uint8_t lr[]={0x23,1,84,0,91,1};
    n=xm_encode(XM_DATA1,0,lr,sizeof lr,bytes,sizeof bytes);assert(feed(&d,bytes,n,&f)==XM_FRAME);
    xm_bat_result r={0};assert(xm_parse_battery(&f,2,&r)&&r.mask==(XM_LEFT|XM_RIGHT)&&r.left.level==84&&r.right.level==91);
    assert(!xm_parse_battery(&f,1,&r));f.data[2]=0;assert(xm_parse_battery(&f,2,&r)&&r.left.status==XM_BAT_UNKNOWN);
    f.data[2]=101;assert(!xm_parse_battery(&f,2,&r));f.data[2]=55;f.data[1]=9;assert(!xm_parse_battery(&f,2,&r));
    const uint8_t ca[]={0x11,2,0,0};n=xm_encode(XM_DATA1,1,ca,sizeof ca,bytes,sizeof bytes);
    assert(feed(&d,bytes,n,&f)==XM_FRAME);assert(xm_parse_battery(&f,1,&r)&&r.mask==XM_CASE&&r.case_battery.status==XM_BAT_VALUE&&r.case_battery.level==0);
    f.length=5;assert(!xm_parse_battery(&f,1,&r));
    assert(xm_short_press(XM_DISCONNECTED,0,0)==XM_ACT_CONNECT);
    assert(xm_short_press(XM_CONNECTING,0,0)==XM_ACT_NONE);
    assert(xm_short_press(XM_PENDING,0,0)==XM_ACT_NONE);
    assert(xm_short_press(XM_MODE_UNKNOWN,0,0)==XM_ACT_READ);
    assert(xm_short_press(XM_NC,0,0)==XM_ACT_TRANSPARENCY);
    assert(xm_short_press(XM_WIND,1,1)==XM_ACT_TRANSPARENCY);
    assert(xm_short_press(XM_OFF,1,1)==XM_ACT_WIND);
    assert(xm_short_press(XM_TRANSPARENCY,1,0)==XM_ACT_NC);
    assert(xm_short_press(XM_TRANSPARENCY,0,1)==XM_ACT_NC);
    puts("XMControl core tests passed");return 0;
}
