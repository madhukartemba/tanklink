#pragma once

#include <stdbool.h>
#include "esp_err.h"

#ifdef __cplusplus
extern "C" {
#endif

typedef void (*board_button_cb_t)(void);
typedef void (*board_long_press_cb_t)(void);

esp_err_t board_init(void);
void board_set_pump_on(bool on);

void board_set_start_callback(board_button_cb_t cb); /* pump off: hold ~1 s + release */
void board_set_stop_callback(board_button_cb_t cb);  /* pump running: press */
/** Pump off, held past the start threshold: show whether release would start it. */
void board_set_start_armed_callback(board_button_cb_t cb);
/** Pump off, a short tap: show the selected tank. */
void board_set_tap_callback(board_button_cb_t cb);
/** Pump off, two short taps: select the next tank. */
void board_set_double_tap_callback(board_button_cb_t cb);
void board_set_long_press_callback(board_long_press_cb_t cb); /* hold ~5 s → BLE pair */
/** Keep holding after BLE-pair threshold → factory reset. */
void board_set_factory_reset_callback(board_long_press_cb_t cb);

#ifdef __cplusplus
}
#endif
