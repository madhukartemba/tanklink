#pragma once

/*
 * Pump on/off state and the rules around it: start checks (tank full,
 * update running), run time, the last error shown on the LED and in the
 * app, daily schedules and per-tank auto-off.
 *
 * Changes are published to connected phones through gatt_svr.
 */

#include <stdbool.h>
#include <stdint.h>

#include "pump_history.h"

#ifdef __cplusplus
extern "C" {
#endif

/** Call once in app_main, before any task can switch the pump. */
void pump_control_init(void);

bool pump_control_is_on(void);

/**
 * Start or stop the pump. Plays the start/stop beep when enabled. [cause]
 * says who asked; it goes into the fill history.
 */
void pump_control_set(bool on, pump_cause_t cause);

/** Same, without the buzzer (the caller already gave feedback). */
void pump_control_set_silent(bool on, pump_cause_t cause);

/**
 * Start although the selected tank was full when last heard and hasn't
 * confirmed since (PUMP_ERR_TANK_UNCONFIRMED): the person was warned and
 * chose to. Every other start check still applies, a fresh "full" too.
 */
void pump_control_start_confirmed(pump_cause_t cause, bool beep);

/** Seconds since the pump started, 0 when off. */
uint32_t pump_control_run_seconds(void);
/** Why the running fill started (pump_cause_t), PUMP_CAUSE_UNKNOWN when off. */
uint8_t pump_control_started_by(void);

/** Why a start from the button would be denied right now (see pump_errors.h),
 * or PUMP_ERR_NONE. */
uint8_t pump_control_start_blocker(void);

/** Make [slot] the selected tank (app, button, or before a schedule or
 * auto-fill start). False while the pump runs or if the slot is missing.
 * Shows the change on the LEDs and notifies the app. */
bool pump_control_switch_tank(uint8_t slot);
/** Select the next present tank, wrapping around (the button's double tap).
 * False with one tank, while the pump runs, or if the switch fails. */
bool pump_control_next_tank(void);
/** Show which tank is selected on the LEDs for a moment. */
void pump_control_show_tank(void);

/** Last LED / start-denied error (see pump_errors.h). */
uint8_t pump_control_last_error(void);
void pump_control_set_error(uint8_t code);
void pump_control_clear_error(void);

/**
 * Put the steady light back after something temporary (tank pairing, an
 * update) ends: the update animation if an update is still running, else the
 * pairing, unpaired, running or idle light. Doesn't touch a light that shows
 * an error code or hold progress.
 */
void pump_control_restore_led(void);

/** Show the idle LED unless a pairing, update or running state owns it. */
void pump_control_refresh_idle_led(void);

/** Call about once a second: starts due schedules and auto-fills, runs the
 * flow sensor checks (pump_flow), enforces auto-off. */
void pump_control_poll(void);

#ifdef __cplusplus
}
#endif
