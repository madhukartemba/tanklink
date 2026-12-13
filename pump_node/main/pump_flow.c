#include "pump_flow.h"

#include <string.h>

#include "esp_log.h"
#include "esp_timer.h"
#include "freertos/FreeRTOS.h"
#include "nvs.h"

#include "gatt_svr.h"
#include "lora_link.h"
#include "pump_alert.h"
#include "pump_config.h"
#include "pump_control.h"
#include "pump_errors.h"
#include "pump_tanks.h"
#include "relay_control.h"

#define TAG "FLOW"
#define NVS_NS "tl_flow"
#define NVS_KEY "cfg"
#define FLOW_MAGIC 0x464C5731u /* 'FLW1' */

typedef struct {
    uint32_t magic;
    uint8_t flags;
    uint8_t reserved;
    uint16_t prime_sec;
} flow_cfg_t;

static flow_cfg_t s_cfg;
static portMUX_TYPE s_mux = portMUX_INITIALIZER_UNLOCKED;

/* The running fill, touched only with the pump_control lock held. */
static uint8_t s_target = 0xFF; /* the selected tank when it started */
static volatile bool s_manual;  /* started from the app or the button */
static bool s_check;            /* dry-run protection applies to this fill */
static bool s_always;           /* ... whatever the setting (flow detect) */
static volatile bool s_past_full; /* a manual start went past a full selected tank */
static bool s_seen;             /* water reached a tank since the start */
static int64_t s_lost_since_us;
static int64_t s_wrong_since_us;
static uint16_t s_last_arrival = PUMP_FLOW_ARRIVAL_NONE;

/* With the pump off. A restart counts as a stop: the pump sends Stop at
 * boot, and water that keeps coming after it means that didn't work. */
static int64_t s_stop_us;
static int64_t s_off_since_us;
static bool s_off_after_stop;
static bool s_off_done;

static void load_defaults(flow_cfg_t *c)
{
    memset(c, 0, sizeof(*c));
    c->magic = FLOW_MAGIC;
    c->flags = PUMP_FLOW_FLAGS_DEFAULT;
    c->prime_sec = PUMP_FLOW_PRIME_DEFAULT_SEC;
}

static bool cfg_valid(const flow_cfg_t *c)
{
    return (c->flags & ~PUMP_FLOW_F_ALL) == 0 && c->prime_sec >= PUMP_FLOW_PRIME_MIN_SEC &&
           c->prime_sec <= PUMP_FLOW_PRIME_MAX_SEC;
}

static esp_err_t save(const flow_cfg_t *c)
{
    nvs_handle_t h;
    esp_err_t err = nvs_open(NVS_NS, NVS_READWRITE, &h);
    if (err != ESP_OK) {
        return err;
    }
    err = nvs_set_blob(h, NVS_KEY, c, sizeof(*c));
    if (err == ESP_OK) {
        err = nvs_commit(h);
    }
    nvs_close(h);
    return err;
}

esp_err_t pump_flow_init(void)
{
    load_defaults(&s_cfg);
    nvs_handle_t h;
    esp_err_t err = nvs_open(NVS_NS, NVS_READONLY, &h);
    if (err == ESP_OK) {
        flow_cfg_t c;
        size_t len = sizeof(c);
        err = nvs_get_blob(h, NVS_KEY, &c, &len);
        nvs_close(h);
        if (err == ESP_OK && (len != sizeof(c) || c.magic != FLOW_MAGIC || !cfg_valid(&c))) {
            err = ESP_ERR_NVS_INVALID_LENGTH;
        }
        if (err == ESP_OK) {
            s_cfg = c;
        }
    }
    if (err == ESP_ERR_NVS_NOT_FOUND || err == ESP_ERR_NVS_INVALID_LENGTH) {
        load_defaults(&s_cfg);
        err = save(&s_cfg);
    } else if (err != ESP_OK) {
        ESP_LOGE(TAG, "flow settings read failed: %s", esp_err_to_name(err));
        load_defaults(&s_cfg);
    }
    ESP_LOGI(TAG, "flags=0x%02x prime=%us", s_cfg.flags, s_cfg.prime_sec);
    return err;
}

static flow_cfg_t snapshot(void)
{
    portENTER_CRITICAL(&s_mux);
    const flow_cfg_t c = s_cfg;
    portEXIT_CRITICAL(&s_mux);
    return c;
}

uint8_t pump_flow_flags(void)
{
    return snapshot().flags;
}

uint16_t pump_flow_prime_sec(void)
{
    return snapshot().prime_sec;
}

uint16_t pump_flow_last_arrival_sec(void)
{
    return s_last_arrival;
}

esp_err_t pump_flow_set(uint8_t flags, uint16_t prime_sec)
{
    flow_cfg_t c = snapshot();
    c.flags = flags;
    c.prime_sec = prime_sec;
    if (!cfg_valid(&c)) {
        return ESP_ERR_INVALID_ARG;
    }
    const esp_err_t err = save(&c);
    if (err != ESP_OK) {
        return err;
    }
    portENTER_CRITICAL(&s_mux);
    s_cfg = c;
    portEXIT_CRITICAL(&s_mux);
    ESP_LOGI(TAG, "saved flags=0x%02x prime=%us", flags, prime_sec);
    return ESP_OK;
}

/** The first tank (in slot order) whose flow sensor sees water, or -1. */
static int first_flowing(void)
{
    const unsigned count = pump_tanks_count();
    for (unsigned nth = 0; nth < count; nth++) {
        uint8_t slot;
        if (pump_tanks_slot_at(nth, &slot, NULL) && lora_link_slot_flowing(slot)) {
            return slot;
        }
    }
    return -1;
}

/** A tank that sees water and reads full, or -1. */
static int flowing_full(void)
{
    const unsigned count = pump_tanks_count();
    for (unsigned nth = 0; nth < count; nth++) {
        uint8_t slot;
        if (pump_tanks_slot_at(nth, &slot, NULL) && lora_link_slot_flowing(slot) &&
            lora_link_slot_full(slot)) {
            return slot;
        }
    }
    return -1;
}

void pump_flow_on_start(pump_cause_t cause)
{
    s_target = pump_tanks_active();
    s_manual = cause == PUMP_CAUSE_APP || cause == PUMP_CAUSE_BUTTON;
    s_always = pump_tanks_flow_detect();
    s_past_full = s_manual && s_always && lora_link_slot_full(s_target);
    s_check = ((pump_flow_flags() & PUMP_FLOW_F_DRY_RUN) || s_always) &&
              pump_tanks_slot_has_flow(s_target);
    s_seen = false;
    s_lost_since_us = 0;
    s_wrong_since_us = 0;
    s_off_since_us = 0;
    s_off_done = false;
}

void pump_flow_on_stop(void)
{
    s_stop_us = esp_timer_get_time();
    s_off_since_us = 0;
    s_off_done = false;
}

bool pump_flow_active_full_stops(void)
{
    return !(s_past_full && pump_control_is_on() && pump_tanks_active() == s_target);
}

/** Everything the app shows about the selected tank, after the pump moved it. */
static void notify_selected(void)
{
    lora_link_on_active_changed();
    gatt_svr_notify_tanks();
    gatt_svr_notify_tank();
    gatt_svr_notify_nodes();
}

static void follow(uint8_t slot)
{
    if (pump_tanks_follow(slot) == ESP_OK) {
        ESP_LOGI(TAG, "the water goes to slot %u: following it", slot);
        notify_selected();
    }
}

static void stop(pump_cause_t cause, uint8_t error)
{
    pump_control_set(false, cause);
    pump_control_set_error(error);
}

/** An automatic fill's water went to [went]: stop, say so, and select the
 * tank the valve points at. */
static void stop_wrong_tank(uint8_t went)
{
    const uint8_t target = s_target;
    ESP_LOGW(TAG, "water goes to slot %u, not slot %u: stopping", went, target);
    stop(PUMP_CAUSE_WRONG_TANK, PUMP_ERR_WRONG_TANK);
    pump_alert_raise(TL_ALERT_WRONG_TANK, PUMP_ALERT_WRONG_TANK_ARG(target, went));
    (void)pump_control_switch_tank(went);
}

static void poll_running(int64_t now)
{
    const int full = flowing_full();
    if (full >= 0) {
        if (!s_manual && full != s_target && pump_tanks_slot_has_flow(s_target) &&
            !lora_link_slot_flowing(s_target)) {
            stop_wrong_tank((uint8_t)full);
            return;
        }
        ESP_LOGI(TAG, "slot %u sees water and is full: stopping", full);
        if (full != pump_tanks_active()) {
            follow((uint8_t)full); /* the history and the alert name it */
        }
        pump_control_set(false, PUMP_CAUSE_TANK_FULL);
        return;
    }

    const int flowing = first_flowing();
    if (flowing >= 0 && !s_seen) {
        s_seen = true;
        const uint32_t sec = pump_control_run_seconds();
        s_last_arrival = (uint16_t)(sec < PUMP_FLOW_ARRIVAL_NONE ? sec : PUMP_FLOW_ARRIVAL_NONE - 1);
        ESP_LOGI(TAG, "water reached slot %d after %us", flowing, (unsigned)sec);
        gatt_svr_notify_settings();
    }

    /* The water goes somewhere other than the selected tank. */
    const uint8_t active = pump_tanks_active();
    if (flowing >= 0 && pump_tanks_slot_has_flow(active) && !lora_link_slot_flowing(active)) {
        if (s_manual) {
            follow((uint8_t)flowing);
            s_wrong_since_us = 0;
        } else if (s_wrong_since_us == 0) {
            s_wrong_since_us = now;
        } else if (now - s_wrong_since_us >= (int64_t)PUMP_FLOW_WRONG_TANK_SEC * 1000000) {
            stop_wrong_tank((uint8_t)flowing);
            return;
        }
    } else {
        s_wrong_since_us = 0;
    }

    if (!s_check || !(s_always || (pump_flow_flags() & PUMP_FLOW_F_DRY_RUN))) {
        return;
    }
    if (!s_seen) {
        if (pump_control_run_seconds() >= pump_flow_prime_sec()) {
            ESP_LOGW(TAG, "no water reached a tank in %us: stopping", pump_flow_prime_sec());
            stop(PUMP_CAUSE_NO_FLOW, PUMP_ERR_NO_WATER);
        }
        return;
    }
    if (flowing >= 0) {
        s_lost_since_us = 0;
    } else if (s_lost_since_us == 0) {
        s_lost_since_us = now;
    } else if (now - s_lost_since_us >= (int64_t)PUMP_FLOW_LOST_SEC * 1000000) {
        ESP_LOGW(TAG, "water stopped arriving: stopping");
        stop(PUMP_CAUSE_FLOW_STOPPED, PUMP_ERR_WATER_STOPPED);
    }
}

static void poll_off(int64_t now)
{
    /* Without a starter the pump doesn't drive the motor: running it by
     * hand is how it is used. */
    const int flowing = pump_config_starter_type() == PUMP_STARTER_NONE ? -1 : first_flowing();
    if (flowing < 0) {
        s_off_since_us = 0;
        s_off_done = false;
        return;
    }
    if (s_off_since_us == 0) {
        s_off_since_us = now;
        s_off_after_stop = now - s_stop_us < (int64_t)PUMP_FLOW_OFF_GRACE_SEC * 1000000;
    }
    if (s_off_done || now - s_off_since_us < (int64_t)PUMP_FLOW_OFF_GRACE_SEC * 1000000) {
        return;
    }
    s_off_done = true;
    const bool full = lora_link_slot_full((uint8_t)flowing);
    ESP_LOGW(TAG, "water arriving at slot %d with the pump off (%s)%s", flowing,
             s_off_after_stop ? "after a stop" : "started while off",
             full ? ", tank full" : "");
    if (s_off_after_stop || full) {
        /* Harmless if the motor is already off. */
        relay_control_stop();
    }
    pump_alert_raise(TL_ALERT_WATER_OFF, PUMP_ALERT_WATER_OFF_ARG(flowing, s_off_after_stop));
    pump_control_set_error(PUMP_ERR_WATER_OFF);
}

void pump_flow_poll(void)
{
    const int64_t now = esp_timer_get_time();
    if (pump_control_is_on()) {
        poll_running(now);
    } else {
        poll_off(now);
    }
}
