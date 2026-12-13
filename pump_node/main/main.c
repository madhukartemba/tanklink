/*
 * TankLink pump controller (ESP32-C3): boot order, the NimBLE host and GAP
 * events, advertising. One button: press while running = off, hold 1 s and
 * release = on, hold 5 s = phone pairing, keep holding = factory reset.
 * Advertised name TankLink-XXXX from the MAC.
 */

#include <stdlib.h>
#include <string.h>

#include "esp_log.h"
#include "esp_timer.h"
#include "esp_task_wdt.h"
#include "nvs_flash.h"
#include "freertos/FreeRTOS.h"
#include "freertos/task.h"

#include "nimble/nimble_port.h"
#include "nimble/nimble_port_freertos.h"
#include "host/ble_att.h"
#include "host/ble_hs.h"
#include "host/util/util.h"
#include "services/gap/ble_svc_gap.h"

#include "board.h"
#include "buzzer.h"
#include "pump_autofill.h"
#include "pump_flow.h"
#include "pump_buzz.h"
#include "gatt_svr.h"
#include "pump_control.h"
#include "pump_diag.h"
#include "lora_link.h"
#include "pump_alert.h"
#include "pump_clock.h"
#include "pump_config.h"
#include "pump_sched.h"
#include "pump_tanks.h"
#include "pump_battery_log.h"
#include "pump_history.h"
#include "pump_errors.h"
#include "pump_factory.h"
#include "pump_ota.h"
#include "pump_pair.h"
#include "pump_runlog.h"
#include "pump_update.h"
#include "pump_wifi.h"
#include "relay_control.h"
#include "status_led.h"
#include "tanklink_uuid.h"

#define TAG "PUMP"

static uint8_t s_own_addr_type;
static const ble_uuid128_t s_svc_uuid = TANKLINK_SVC_UUID_INIT;

static void advertise(void);
static int gap_event(struct ble_gap_event *event, void *arg);

static void on_ble_pair_hold(void)
{
    if (pump_update_in_progress()) {
        return; /* not in the middle of an update */
    }
    pump_pair_enter_pairing_mode();
}

static void on_factory_reset_hold(void)
{
    if (pump_update_in_progress()) {
        return;
    }
    pump_factory_reset();
}

static void maybe_exit_ble_pairing(void)
{
    if (!pump_pair_pairing_active()) {
        return;
    }
    pump_buzz(PUMP_BUZZ_BUTTON);
    pump_pair_exit_pairing_mode();
}

/*
 * The selected tank was full when last heard and nothing confirms it now
 * (pump_control: PUMP_ERR_TANK_UNCONFIRMED). The first hold warns (amber,
 * "refused" sound) and doesn't start; a second hold within this window
 * starts anyway.
 */
#define START_CONFIRM_WINDOW_US (10LL * 1000000)
static int64_t s_confirm_until_us;
static bool s_warned_this_hold;

static bool confirm_window_open(void)
{
    return esp_timer_get_time() < s_confirm_until_us;
}

static void on_start(void)
{
    status_led_notify_activity();
    if (pump_update_in_progress()) {
        return; /* an update is running: the pump doesn't start meanwhile */
    }
    if (pump_pair_pairing_active()) {
        maybe_exit_ble_pairing();
        return;
    }
    if (!pump_pair_is_paired()) {
        pump_control_set_error(PUMP_ERR_NOT_PAIRED);
        status_led_show_error(PUMP_ERR_NOT_PAIRED);
        return;
    }
    if (s_warned_this_hold) {
        s_warned_this_hold = false;
        s_confirm_until_us = esp_timer_get_time() + START_CONFIRM_WINDOW_US;
        ESP_LOGI(TAG, "Tank was full when last heard: hold again within 10 s to start");
        return;
    }
    /* The beep came at the 1 s mark (on_start_armed). */
    if (confirm_window_open()) {
        s_confirm_until_us = 0;
        pump_control_start_confirmed(PUMP_CAUSE_BUTTON, false);
    } else {
        pump_control_set_silent(true, PUMP_CAUSE_BUTTON);
    }
}

/* Held 1 s with the pump off: green and the button sound if releasing would
 * start it, red and the "start refused" sound if not. Amber and the refused
 * sound if the tank was full when last heard: releasing doesn't start, a
 * second hold within 10 s does (green). During phone pairing release only
 * ends pairing, so the bloom stays blue and that beep comes on release. */
static void on_start_armed(void)
{
    s_warned_this_hold = false;
    if (pump_pair_pairing_active()) {
        return;
    }
    const uint8_t blocker = pump_control_start_blocker();
    if (pump_pair_is_paired() && blocker == PUMP_ERR_TANK_UNCONFIRMED && !confirm_window_open()) {
        s_warned_this_hold = true;
        status_led_set_hold_color(STATUS_LED_HOLD_AMBER);
        pump_buzz(PUMP_BUZZ_DENIED);
        return;
    }
    const bool ok = pump_pair_is_paired() &&
                    (blocker == PUMP_ERR_NONE || blocker == PUMP_ERR_TANK_UNCONFIRMED);
    status_led_set_hold_color(ok ? STATUS_LED_HOLD_GREEN : STATUS_LED_HOLD_RED);
    pump_buzz(ok ? PUMP_BUZZ_BUTTON : PUMP_BUZZ_DENIED);
}

static void on_stop(void)
{
    status_led_notify_activity();
    if (pump_ota_is_active()) {
        /* Still allow stop for safety during OTA. */
        pump_control_set_silent(false, PUMP_CAUSE_BUTTON);
        return;
    }
    if (pump_pair_pairing_active()) {
        maybe_exit_ble_pairing();
        return;
    }
    pump_buzz(PUMP_BUZZ_BUTTON);
    pump_control_set_silent(false, PUMP_CAUSE_BUTTON);
}

/* Pump off, one short tap: show which tank is selected (with two or more). */
static void on_tap(void)
{
    if (pump_update_in_progress() || pump_pair_pairing_active() || pump_tanks_count() < 2) {
        return;
    }
    pump_control_show_tank();
}

/* Pump off, double tap: select the next tank. Refused with one tank or once
 * the pump runs (a schedule may have started it between the taps). */
static void on_double_tap(void)
{
    status_led_notify_activity();
    if (pump_update_in_progress() || pump_pair_pairing_active()) {
        return;
    }
    s_confirm_until_us = 0; /* a second hold confirms this tank only */
    pump_buzz(pump_control_next_tank() ? PUMP_BUZZ_TANK_SWITCH : PUMP_BUZZ_DENIED);
}

/* Runs schedules, auto-fill and auto-off: watched, so a hang here restarts
 * the pump (relays idle, Stop pulsed) instead of leaving a motor unattended. */
static void pair_poll_task(void *arg)
{
    (void)arg;
    ESP_ERROR_CHECK(esp_task_wdt_add(NULL));
    while (1) {
        pump_pair_poll();
        pump_clock_poll();
        pump_alert_poll();
        pump_wifi_poll();
        pump_update_poll();
        pump_control_poll();
        pump_ota_poll();
        pump_diag_poll();
        esp_task_wdt_reset();
        vTaskDelay(pdMS_TO_TICKS(500));
    }
}

/** A module whose saved data could not be read: it runs on its defaults (and
 * does not save over the data), and the log says so. Restarting would only
 * meet the same flash again. Core pieces (NVS, the poll task, BLE) abort. */
static void soft(esp_err_t err, const char *what)
{
    if (err != ESP_OK) {
        ESP_LOGE(TAG, "%s init failed: %s — running on defaults", what, esp_err_to_name(err));
    }
}

/** True once NimBLE has synced and the first advertising has started. */
static bool s_adv_ready;

static void advertise(void)
{
    const char *name = pump_pair_adv_name(); /* set by pump_pair_init */

    /* Advertising (31 bytes max): flags (3) + name (2 + 13) + manufacturer
     * data (2 + 2 + 1): company ID, then the state byte the app reads to
     * show whether this pump can be added. Service UUID (18) goes in the
     * scan response: it doesn't fit next to the name. */
    uint8_t state = 0;
    if (pump_pair_is_claimable()) {
        state |= TANKLINK_ADV_STATE_CLAIMABLE;
    }
    if (pump_pair_is_paired()) {
        state |= TANKLINK_ADV_STATE_PAIRED;
    }
    /* Always state + 7 alert bytes (zeros without an alert): the length never
     * changes, so the advertisement always fits (3 + 15 + 12 = 30 of 31). */
    uint8_t mfg[2 + TANKLINK_ADV_MFG_LEN] = {
        TANKLINK_ADV_COMPANY_ID & 0xFF, TANKLINK_ADV_COMPANY_ID >> 8, state,
    };
    if (pump_alert_adv_bytes(&mfg[3])) {
        mfg[2] |= TANKLINK_ADV_STATE_ALERT;
    }
    _Static_assert(3 + (2 + 13) + (2 + 2 + TANKLINK_ADV_MFG_LEN) <= 31,
                   "advertisement must fit 31 bytes");

    struct ble_hs_adv_fields fields;
    memset(&fields, 0, sizeof(fields));
    fields.flags = BLE_HS_ADV_F_DISC_GEN | BLE_HS_ADV_F_BREDR_UNSUP;
    fields.name = (uint8_t *)name;
    fields.name_len = strlen(name);
    fields.name_is_complete = 1;
    fields.mfg_data = mfg;
    fields.mfg_data_len = sizeof(mfg);
    int rc = ble_gap_adv_set_fields(&fields);
    if (rc != 0) {
        ESP_LOGE(TAG, "adv set fields failed rc=%d", rc);
        return;
    }

    struct ble_hs_adv_fields rsp;
    memset(&rsp, 0, sizeof(rsp));
    rsp.uuids128 = (ble_uuid128_t *)&s_svc_uuid;
    rsp.num_uuids128 = 1;
    rsp.uuids128_is_complete = 1;
    rc = ble_gap_adv_rsp_set_fields(&rsp);
    if (rc != 0) {
        ESP_LOGW(TAG, "scan rsp set failed rc=%d", rc);
    }

    struct ble_gap_adv_params adv;
    memset(&adv, 0, sizeof(adv));
    adv.conn_mode = BLE_GAP_CONN_MODE_UND;
    adv.disc_mode = BLE_GAP_DISC_MODE_GEN;
    rc = ble_gap_adv_start(s_own_addr_type, NULL, BLE_HS_FOREVER, &adv, gap_event, NULL);
    if (rc == BLE_HS_EALREADY) {
        return;
    }
    if (rc != 0) {
        ESP_LOGE(TAG, "adv start failed rc=%d", rc);
        return;
    }
    s_adv_ready = true;

    if (pump_pair_pairing_active()) {
        ESP_LOGI(TAG, "PAIRING — advertising as %s", name);
    } else if (pump_pair_is_paired()) {
        ESP_LOGI(TAG, "PAIRED — advertising as %s", name);
    } else {
        ESP_LOGI(TAG, "UNPAIRED — advertising as %s", name);
    }
}

/** Pairing state changed: restart advertising so its state byte is current. */
static void on_pair_state_changed(void)
{
    if (!s_adv_ready) {
        return;
    }
    if (ble_gap_adv_active()) {
        ble_gap_adv_stop();
    }
    if (gatt_svr_conn_count() < TANKLINK_MAX_BLE_CONN) {
        advertise();
    }
}

static int gap_event(struct ble_gap_event *event, void *arg)
{
    (void)arg;
    switch (event->type) {
    case BLE_GAP_EVENT_CONNECT:
        ESP_LOGI(TAG, "connect %s status=%d",
                 event->connect.status == 0 ? "ok" : "fail",
                 event->connect.status);
        if (event->connect.status != 0) {
            advertise();
        } else {
            gatt_svr_on_connect(event->connect.conn_handle);
            /* Prefer large ATT MTU for OTA throughput (central may also request). */
            ble_att_set_preferred_mtu(512);
            ble_gattc_exchange_mtu(event->connect.conn_handle, NULL, NULL);
            /* NimBLE stops advertising on connect — reopen while slots remain. */
            if (gatt_svr_conn_count() < TANKLINK_MAX_BLE_CONN) {
                advertise();
            }
        }
        break;

    case BLE_GAP_EVENT_DISCONNECT:
        ESP_LOGI(TAG, "disconnect reason=%d", event->disconnect.reason);
        gatt_svr_on_disconnect(event->disconnect.conn.conn_handle);
        advertise();
        break;

    case BLE_GAP_EVENT_ADV_COMPLETE:
        if (gatt_svr_conn_count() < TANKLINK_MAX_BLE_CONN) {
            advertise();
        }
        break;

    case BLE_GAP_EVENT_SUBSCRIBE:
        ESP_LOGI(TAG, "subscribe conn=%d attr=%d notify=%d",
                 event->subscribe.conn_handle,
                 event->subscribe.attr_handle, event->subscribe.cur_notify);
        gatt_svr_on_subscribe(event->subscribe.conn_handle,
                              event->subscribe.attr_handle,
                              event->subscribe.cur_notify != 0);
        break;

    case BLE_GAP_EVENT_MTU:
        ESP_LOGI(TAG, "mtu=%d", event->mtu.value);
        break;

    default:
        break;
    }
    return 0;
}

static void on_sync(void)
{
    int rc = ble_hs_id_infer_auto(0, &s_own_addr_type);
    if (rc != 0) {
        ESP_LOGE(TAG, "infer addr rc=%d", rc);
        return;
    }
    uint8_t addr[6] = {0};
    ble_hs_id_copy_addr(s_own_addr_type, addr, NULL);
    /* NimBLE returns little-endian; store network/human order for serial. */
    uint8_t mac[6] = {addr[5], addr[4], addr[3], addr[2], addr[1], addr[0]};
    ESP_LOGI(TAG, "addr %02x:%02x:%02x:%02x:%02x:%02x",
             mac[0], mac[1], mac[2], mac[3], mac[4], mac[5]);
    pump_pair_set_mac_identity(mac);
    ble_svc_gap_device_name_set(pump_pair_adv_name());
    advertise();
}

static void on_reset(int reason)
{
    ESP_LOGE(TAG, "nimble reset reason=%d", reason);
}

static void host_task(void *param)
{
    (void)param;
    nimble_port_run();
    nimble_port_freertos_deinit();
}

void app_main(void)
{
    /* Relays idle before anything else (pins float from reset until here). */
    relay_control_early_safe();
    ESP_LOGI(TAG, "TankLink pump fw=%s hw_rev=%d proto=%d.%d", TANKLINK_FW_VERSION,
             TANKLINK_HW_REV, TANKLINK_PROTO_MAJOR, TANKLINK_PROTO_MINOR);

    pump_control_init();

    esp_err_t err = nvs_flash_init();
    if (err == ESP_ERR_NVS_NO_FREE_PAGES || err == ESP_ERR_NVS_NEW_VERSION_FOUND) {
        /* Full or written by a newer NVS format: start over (as a factory reset). */
        ESP_LOGW(TAG, "NVS unusable (%s): erasing", esp_err_to_name(err));
        ESP_ERROR_CHECK(nvs_flash_erase());
        err = nvs_flash_init();
    }
    ESP_ERROR_CHECK(err);
    /* Early: anything below may raise an alert. */
    pump_alert_init();

    /* A buzzer that is not wired is not fatal. */
    if (buzzer_init() != ESP_OK) {
        ESP_LOGW(TAG, "buzzer init failed — continuing");
    }
    soft(pump_buzz_init(), "buzzer settings");
    soft(pump_config_init(), "config");
    /* Clock before schedules and LoRa: both need the time from the RTC. */
    pump_clock_init();
    /* Before anything can start the pump: spot a fill cut short by a power cut. */
    pump_runlog_init();
    soft(pump_sched_init(), "schedules");
    {
        pump_civil_time_t now;
        if (pump_clock_now(&now)) {
            pump_sched_skip_minute(&now);
        }
    }
    soft(pump_tanks_init(), "tanks");
    soft(pump_autofill_init(), "auto-fill");
    soft(pump_flow_init(), "flow");
    soft(pump_history_init(), "history");
    soft(pump_battery_log_init(), "battery log");
    if (pump_runlog_interrupted_this_boot()) {
        /* The selected tank cannot change while running, so it is the one. */
        const pump_runlog_event_t *ev = pump_runlog_event();
        const pump_fill_t fill = {
            .started_local = ev->started_local,
            .ran_sec = ev->ran_sec,
            .slot = pump_tanks_active(),
            .started_by = PUMP_CAUSE_UNKNOWN,
            .stopped_by = PUMP_CAUSE_POWER,
        };
        pump_history_add(&fill);
    }
    ESP_ERROR_CHECK(relay_control_init());
    if (board_init() != ESP_OK) {
        ESP_LOGW(TAG, "board/LED/button init failed — continuing");
    }
    pump_config_apply_led();
    soft(pump_pair_init(), "pairing");
    pump_pair_set_change_callback(on_pair_state_changed);
    pump_alert_set_change_callback(on_pair_state_changed); /* restarts advertising */
    if (pump_runlog_interrupted_this_boot()) {
        pump_alert_raise(TL_ALERT_POWER_CUT,
                         PUMP_ALERT_FILL_ARG(pump_tanks_active(), pump_runlog_event()->ran_sec));
    }
    board_set_long_press_callback(on_ble_pair_hold);
    board_set_factory_reset_callback(on_factory_reset_hold);
    board_set_start_callback(on_start);
    board_set_start_armed_callback(on_start_armed);
    board_set_stop_callback(on_stop);
    board_set_tap_callback(on_tap);
    board_set_double_tap_callback(on_double_tap);
    if (lora_link_init() != ESP_OK) {
        ESP_LOGW(TAG, "LoRa init failed — tank link offline");
        pump_control_set_error(PUMP_ERR_LORA_MISSING);
        status_led_show_error(PUMP_ERR_LORA_MISSING);
    }
    /* Clock-chip faults were recorded at boot, before the LED existed. */
    pump_clock_arm_faults();
    ESP_ERROR_CHECK(pump_ota_init());
    pump_update_init();

    pump_buzz(PUMP_BUZZ_POWER_UP);

    /* Schedules, auto-fill and auto-off: without it a running pump would never
     * stop by itself, so no task means no boot. 5 KB: room for a fill stopping
     * here (the 2.4 KB history save and a notify). */
    if (xTaskCreate(pair_poll_task, "pair_poll", 5120, NULL, 3, NULL) != pdPASS) {
        ESP_LOGE(TAG, "no memory for the poll task");
        abort();
    }

    ESP_ERROR_CHECK(nimble_port_init());

    ble_hs_cfg.sync_cb = on_sync;
    ble_hs_cfg.reset_cb = on_reset;
    ble_hs_cfg.gatts_register_cb = gatt_svr_register_cb;

    int rc = gatt_svr_init();
    if (rc != 0) {
        ESP_LOGE(TAG, "gatt_svr_init rc=%d", rc);
        abort();
    }
    rc = ble_svc_gap_device_name_set(pump_pair_adv_name());
    if (rc != 0) {
        ESP_LOGE(TAG, "device_name_set rc=%d", rc);
        abort();
    }

    nimble_port_freertos_init(host_task);

    /* Optional Wi-Fi, after BLE: off (and free) until the app sets a network. */
    pump_wifi_set_change_callback(gatt_svr_notify_wifi);
    soft(pump_wifi_init(), "Wi-Fi");
}
