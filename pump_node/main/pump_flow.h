#pragma once

/*
 * Flow sensors: a paddle on a tank's inlet (sensor float mode
 * PUMP_SENSOR_MODE_FLOW) says whether water is arriving there. The pump uses
 * them to find where a fill goes and to stop when something is wrong.
 *
 * While the pump runs (only readings sent since this boot count):
 *  - Find the tank: a manual fill (app, button) whose selected tank has a
 *    flow sensor but no water, while another tank's flow sensor sees water,
 *    selects that tank. Its full float then stops the fill, its auto-off
 *    applies and the history names it.
 *  - Wrong tank: a schedule or auto-fill is for one tank. If its flow sensor
 *    sees nothing while another tank's sees water for PUMP_FLOW_WRONG_TANK_SEC,
 *    the pump stops (PUMP_CAUSE_WRONG_TANK) and selects the tank the water
 *    went to, since that is where the valve points.
 *  - Overflow: any tank that sees water and reads full stops the fill, not
 *    only the selected one (both valves open, say).
 *  - No water (dry-run protection, a setting): when the fill's tank has a flow
 *    sensor and no tank sees water within prime_sec of the start, the pump
 *    stops (PUMP_CAUSE_NO_FLOW). The source may be empty, the pump may have
 *    lost its prime, or the valve points at a tank without a flow sensor.
 *  - Water stopped (the same setting): water was seen, then no tank sees
 *    any for PUMP_FLOW_LOST_SEC: the pump stops (PUMP_CAUSE_FLOW_STOPPED).
 *  - With a flow sensor on every tank both checks are always on, whatever
 *    the setting: the pump finds the tank by its water, so a fill it can't
 *    see (a paddle that doesn't close) must not go on unwatched.
 *
 * While the pump is off (only with a starter wired, so the pump drives the
 * motor): water still arriving PUMP_FLOW_OFF_GRACE_SEC after a stop (or a
 * restart) means the Stop may not have reached the motor, so the pump sends
 * Stop again and raises an alert. Water that starts with the pump off raises
 * the alert too (started at the panel, another supply, or a stuck paddle),
 * and the pump sends Stop only if that tank is full. Once per episode: it
 * ends when no tank sees water.
 *
 * With a flow sensor on every tank (pump_tanks_flow_detect), a manual start
 * isn't refused or stopped because the selected tank is full: it goes
 * wherever the valve points, and stops at once if that tank is full.
 *
 * The setting is saved in NVS (tl_flow/cfg), read in the Settings
 * characteristic and written with Cmd 0xB2.
 */

#include <stdbool.h>
#include <stdint.h>
#include "esp_err.h"
#include "pump_history.h"

#ifdef __cplusplus
extern "C" {
#endif

#define PUMP_FLOW_F_DRY_RUN (1u << 0) /* stop when no water arrives, or it stops */
#define PUMP_FLOW_F_ALL PUMP_FLOW_F_DRY_RUN
#define PUMP_FLOW_FLAGS_DEFAULT PUMP_FLOW_F_DRY_RUN

/* How long water may take to reach the tank after a start. With a flow
 * sensor on every tank it is also the longest a fill can run unseen. */
#define PUMP_FLOW_PRIME_MIN_SEC 20
#define PUMP_FLOW_PRIME_MAX_SEC 900
#define PUMP_FLOW_PRIME_DEFAULT_SEC 120

/* No water at any tank this long, after it was arriving: "water stopped". A
 * paddle in a weak jet can swing back for a moment. */
#define PUMP_FLOW_LOST_SEC 20
/* An automatic fill's water seen only at another tank this long: "wrong
 * tank". Gives a tank whose pipe is longer time to see it too. */
#define PUMP_FLOW_WRONG_TANK_SEC 15
/* Water still arriving this long after a stop (the pipe draining is over in
 * seconds), or this long after it started with the pump off. */
#define PUMP_FLOW_OFF_GRACE_SEC 60

#define PUMP_FLOW_ARRIVAL_NONE 0xFFFF

esp_err_t pump_flow_init(void);

uint8_t pump_flow_flags(void);
uint16_t pump_flow_prime_sec(void);
/** Seconds from the start to the water arriving in the last fill that saw it
 * since boot, PUMP_FLOW_ARRIVAL_NONE if none. Helps pick prime_sec. */
uint16_t pump_flow_last_arrival_sec(void);

/** Cmd 0xB2: flags(1) prime_sec(u16). Refused for unknown flags or a time
 * outside PUMP_FLOW_PRIME_MIN_SEC-MAX_SEC. */
esp_err_t pump_flow_set(uint8_t flags, uint16_t prime_sec);

/* pump_control, with its lock held. */
void pump_flow_on_start(pump_cause_t cause);
void pump_flow_on_stop(void);
/** Every half second: may stop the pump, select a tank or send Stop. */
void pump_flow_poll(void);

/** A full reading from the selected tank stops the running fill (lora_link).
 * False only for the full tank a manual start went past (a flow sensor on
 * every tank): the water may be going elsewhere. pump_flow_poll stops the
 * fill if the water reaches it, and if no water shows up anywhere. Once the
 * pump follows the water to another tank, that tank's float stops it. */
bool pump_flow_active_full_stops(void);

#ifdef __cplusplus
}
#endif
