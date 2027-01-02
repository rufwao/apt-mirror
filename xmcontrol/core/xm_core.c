#include "xm_core.h"
#include <string.h>
static bool known_type(uint8_t type){return type==XM_DATA1||type==XM_DATA2||type==XM_ACK;}
static bool stuff(uint8_t b,uint8_t *o,size_t cap,size_t *n){
    if(b==XM_START||b==XM_END||b==XM_ESC){
        if(cap-*n<2) return false;
        o[(*n)++]=XM_ESC;o[(*n)++]=(uint8_t)(b&~0x10u);
    }else{if(*n>=cap)return false;o[(*n)++]=b;} return true;
}
size_t xm_encode(uint8_t type,uint8_t seq,const uint8_t *p,size_t len,uint8_t *out,size_t cap){
    if(!out||cap<2||!known_type(type)||seq>1||len>XM_MAX_PAYLOAD||(!p&&len)||(type==XM_ACK&&len))return 0;
    uint8_t head[]={type,seq,0,0,(uint8_t)(len>>8),(uint8_t)len};
    size_t n=0; uint8_t sum=0; out[n++]=XM_START;
    for(size_t i=0;i<sizeof head;i++){sum=(uint8_t)(sum+head[i]);if(!stuff(head[i],out,cap,&n))return 0;}
    for(size_t i=0;i<len;i++){sum=(uint8_t)(sum+p[i]);if(!stuff(p[i],out,cap,&n))return 0;}
    if(!stuff(sum,out,cap,&n)||n>=cap)return 0;
    out[n++]=XM_END;return n;
}
static void reset(xm_decoder *d){d->used=0;d->in_frame=false;d->escaping=false;}
xm_decode_result xm_decode_byte(xm_decoder *d,uint8_t b,xm_frame *out){
    if(!d||!out)return XM_INVALID;
    if(b==XM_START){
        bool aborted=d->in_frame && (d->used||d->escaping);
        d->used=0;d->escaping=false;d->in_frame=true;
        return aborted?XM_INVALID:XM_MORE;
    }
    if(!d->in_frame)return XM_MORE;
    if(d->escaping){
        if(b!=0x2c&&b!=0x2d&&b!=0x2e){reset(d);return XM_INVALID;}
        b|=0x10;d->escaping=false;
    }else if(b==XM_ESC){d->escaping=true;return XM_MORE;}
    else if(b==XM_END){
        if(d->used<7){reset(d);return XM_INVALID;}
        uint8_t *p=d->bytes;size_t len=((size_t)p[4]<<8)|p[5];
        if(!known_type(p[0])||p[1]>1||p[2]||p[3]||len>XM_MAX_PAYLOAD||len+7!=d->used||(p[0]==XM_ACK&&len)){
            reset(d);return XM_INVALID;
        }
        uint8_t sum=0;for(size_t i=0;i<d->used-1;i++)sum=(uint8_t)(sum+p[i]);
        if(sum!=p[d->used-1]){reset(d);return XM_INVALID;}
        memset(out,0,sizeof *out);out->type=p[0];out->seq=p[1];out->length=len;memcpy(out->data,p+6,len);reset(d);return XM_FRAME;
    }
    if(d->used>=sizeof d->bytes){reset(d);return XM_INVALID;}
    d->bytes[d->used++]=b;
    if(d->used==6){uint8_t *p=d->bytes;size_t len=((size_t)p[4]<<8)|p[5];if(p[2]||p[3]||len>XM_MAX_PAYLOAD||!known_type(p[0])||p[1]>1||(p[0]==XM_ACK&&len)){reset(d);return XM_INVALID;}}
    return XM_MORE;
}
static xm_battery bat(uint8_t level,uint8_t charging,bool side){
    xm_battery b={XM_BAT_UNKNOWN,0,0};
    /* Side 0 can mean absent. Preserve raw charging byte only for validated level;
       decoding charging semantics is target-protocol validation, not guessed here. */
    if(level<=100&&(!side||level!=0)){b.status=XM_BAT_VALUE;b.level=level;b.charging_raw=charging;}
    return b;
}
bool xm_parse_battery(const xm_frame *f,unsigned set,xm_bat_result *r){
    if(!f||!r||f->type!=XM_DATA1||(set!=1&&set!=2)||f->length<2)return false;
    uint8_t a=f->data[0],t=f->data[1];
    if((set==1&&a!=0x11&&a!=0x13)||(set==2&&a!=0x23&&a!=0x25))return false;
    /* Only documented non-threshold layouts. Reject 09/0A pending captured reply. */
    xm_bat_result v={0};
    if(t==1&&f->length==6){
        if(f->data[2]>100||f->data[4]>100)return false;
        v.left=bat(f->data[2],f->data[3],true);v.right=bat(f->data[4],f->data[5],true);v.mask=XM_LEFT|XM_RIGHT;
    }else if(t==2&&f->length==4){
        if(f->data[2]>100)return false;
        v.case_battery=bat(f->data[2],f->data[3],false);v.mask=XM_CASE;
    }else return false;
    *r=v;return true;
}
xm_action xm_short_press(xm_mode m,bool want,bool support){
    switch(m){
    case XM_DISCONNECTED:return XM_ACT_CONNECT;
    case XM_CONNECTING:case XM_PENDING:return XM_ACT_NONE;
    case XM_MODE_UNKNOWN:return XM_ACT_READ;
    case XM_NC:case XM_WIND:return XM_ACT_TRANSPARENCY;
    case XM_OFF:case XM_TRANSPARENCY:return want&&support?XM_ACT_WIND:XM_ACT_NC;
    default:return XM_ACT_NONE;
    }
}
