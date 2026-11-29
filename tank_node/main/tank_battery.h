#pragma once

#include <stdint.h>
#include "esp_err.h"

#ifdef __cplusplus
extern "C" {
#endif

esp_err_t tank_battery_init(void);
/** State of charge 0-100 from the LiPo divider on the BAT ADC GPIO (0 = no reading). */
uint8_t tank_battery_percent(void);

#ifdef __cplusplus
}
#endif
