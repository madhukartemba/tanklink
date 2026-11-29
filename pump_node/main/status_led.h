#pragma once

#include <stdbool.h>
#include <stdint.h>
#include "esp_err.h"

#ifdef __cplusplus
extern "C" {
#endif

typedef enum {
    STATUS_LED_BOOT = 0,
    STATUS_LED_UNPAIRED,
    STATUS_LED_PAIRING,       /* BLE phone pair — blue ping-pong */
    STATUS_LED_TANK_PAIRING,  /* LoRa tank search — blue ping-pong */
    STATUS_LED_IDLE,          /* standby — color reflects tank full */
    STATUS_LED_PUMP_ON,
    STATUS_LED_HOLD_PROGRESS, /* both-button hold feedback 0..100% */
    STATUS_LED_UPDATING,      /* BLE OTA in progress */
    STATUS_LED_UPDATE_OK,     /* OTA verified — solid green */
    STATUS_LED_UPDATE_ERR,    /* OTA failed — solid red */
    STATUS_LED_ERROR,         /* numbered hard blinks (NeoPixel) */
    STATUS_LED_TANK_SELECT,   /* selected tank: zones, counted pulses; back to standby */
} status_led_mode_t;

esp_err_t status_led_init(void);
void status_led_set_mode(status_led_mode_t mode);
typedef enum {
    STATUS_LED_HOLD_BLUE = 0, /* filling toward start / phone pairing */
    STATUS_LED_HOLD_GREEN,    /* held 1 s: release starts the pump */
    STATUS_LED_HOLD_RED,      /* held 1 s but the pump can't start; factory-reset fill */
    STATUS_LED_HOLD_AMBER,    /* held 1 s: the tank was full when last heard; hold again to start */
} status_led_hold_color_t;

/** Hold bloom: grow from empty to full over duration_ms, timed on the LED task. */
void status_led_hold_fill(uint32_t duration_ms);
/** Hold bloom colour; changes blend over about 150 ms. */
void status_led_set_hold_color(status_led_hold_color_t color);
void status_led_set_update_progress(uint8_t percent); /* 0-100 OTA bar */
void status_led_set_brightness(uint8_t percent); /* 1-100 global master */
uint8_t status_led_get_brightness(void);
status_led_mode_t status_led_get_mode(void);

/** The selected tank, as the standby glow shows it. */
typedef enum {
    STATUS_LED_TANK_UNKNOWN = 0, /* white: offline, not heard since boot, or no sensor */
    STATUS_LED_TANK_READY,       /* green: not full, the sensor reported */
    STATUS_LED_TANK_FULL,        /* blue: full, a start is refused */
    STATUS_LED_TANK_LOW,         /* yellow: ready, and the almost-empty float is down */
} status_led_tank_t;

void status_led_set_tank_state(status_led_tank_t state);

/** Short center accent pulse on standby when a phone links, then back to glow. */
void status_led_notify_ble_connect(void);
/** One soft standby pulse: something happened (tank packet, command, button). */
void status_led_notify_activity(void);

/**
 * Show tank [nth] (0-based, of [count]): tanks 1-4 in white, 5-8 in violet,
 * the strip split into one zone per tank of that group. The selected zone
 * pulses once per its place in the group (tank 6 = second violet zone, two
 * pulses), then stays lit about a second. Only from standby or a button
 * hold; then standby.
 */
void status_led_show_tank(uint8_t count, uint8_t nth);

/**
 * Show pump error code as long hard red blinks (N, pause, N), then restore
 * previous mode. Non-blocking — runs on the LED task.
 */
void status_led_show_error(uint8_t code);

#ifdef __cplusplus
}
#endif
