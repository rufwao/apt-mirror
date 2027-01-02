#ifndef XM_CORE_H
#define XM_CORE_H
#include <stdint.h>
#include <stddef.h>
#include <stdbool.h>
#define XM_MAX_PAYLOAD 256u
#define XM_MAX_FRAME (2u * (XM_MAX_PAYLOAD + 7u) + 2u)
enum { XM_START=0x3e, XM_END=0x3c, XM_ESC=0x3d, XM_DATA1=0x0c, XM_DATA2=0x0e, XM_ACK=0x01 };
typedef struct {uint8_t type, seq; size_t length; uint8_t data[XM_MAX_PAYLOAD];} xm_frame;
typedef struct {uint8_t bytes[XM_MAX_PAYLOAD+7]; size_t used; bool in_frame, escaping;} xm_decoder;
typedef enum {XM_MORE, XM_FRAME, XM_INVALID} xm_decode_result;
size_t xm_encode(uint8_t type,uint8_t seq,const uint8_t *payload,size_t len,uint8_t *out,size_t cap);
xm_decode_result xm_decode_byte(xm_decoder *d,uint8_t b,xm_frame *out);
typedef enum {XM_BAT_UNKNOWN=0,XM_BAT_VALUE=1} xm_bat_status;
typedef struct {xm_bat_status status; uint8_t level,charging_raw;} xm_battery;
typedef struct {xm_battery left,right,case_battery; uint8_t mask;} xm_bat_result;
enum {XM_LEFT=1, XM_RIGHT=2, XM_CASE=4};
bool xm_parse_battery(const xm_frame *f, unsigned set, xm_bat_result *result);
typedef enum {XM_DISCONNECTED,XM_CONNECTING,XM_MODE_UNKNOWN,XM_OFF,XM_NC,XM_TRANSPARENCY,XM_WIND,XM_PENDING} xm_mode;
typedef enum {XM_ACT_NONE,XM_ACT_CONNECT,XM_ACT_READ,XM_ACT_NC,XM_ACT_TRANSPARENCY,XM_ACT_WIND} xm_action;
xm_action xm_short_press(xm_mode mode,bool preferred_wind,bool wind_supported);
#endif
