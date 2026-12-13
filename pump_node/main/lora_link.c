#include "lora_link.h"
#include "pump_alert.h"

#include <stdio.h>
#include <string.h>

#include "esp_log.h"
#include "esp_task_wdt.h"
#include "esp_timer.h"
#include "freertos/FreeRTOS.h"
#include "freertos/task.h"
#include "gatt_svr.h"
#include "pump_control.h"
#include "nvs.h"
#include "pump_clock.h"
#include "pump_config.h"
#include "pump_buzz.h"
#include "pump_tanks.h"
#include "pump_battery_log.h"
#include "pump_errors.h"
#include "pump_flow.h"
#include "pump_pair.h"
#include "relay_control.h"
#include "sdkconfig.h"
#include "status_led.h"
#include "sx1278.h"
#include "tanklink_crypto.h"

#define TAG "LORA"
#define NVS_NS "tl_tank"
/* Per sensor, suffixed with the node index: link key, last seq, last packet. */
#define NVS_KEY_LINK "key"
#define NVS_KEY_SEQ "seq"
#define NVS_KEY_LAST "last"
#define LAST_REC_VER 2
/* Save at most once a minute unless the float flags changed. */
#define LAST_SAVE_MIN_US (60LL * 1000000)

#ifndef CONFIG_PUMP_TANK_PAIR_TIMEOUT_MS
#define CONFIG_PUMP_TANK_PAIR_TIMEOUT_MS 60000
#endif

#if !CONFIG_PUMP_ENABLE_LORA

esp_err_t lora_link_init(void)
{
    ESP_LOGI(TAG, "disabled");
    return ESP_OK;
}
bool lora_link_ready(void)
{
    return false;
}
esp_err_t lora_link_start_tank_pair(uint32_t timeout_ms)
{
    (void)timeout_ms;
    return ESP_ERR_NOT_SUPPORTED;
}
void lora_link_stop_tank_pair(void) {}
bool lora_link_tank_pairing_active(void)
{
    return false;
}
esp_err_t lora_link_unpair_node(uint8_t node)
{
    return pump_tanks_node_remove(node, pump_control_is_on());
}
void lora_link_on_active_changed(void) {}
void lora_link_on_beat_changed(void) {}
uint16_t lora_link_tank_stale_sec(void)
{
    return 0;
}
bool lora_link_node_status(uint8_t node, lora_node_status_t *out)
{
    (void)node;
    (void)out;
    return false;
}
bool lora_link_active_tank_full(void)
{
    return false;
}
bool lora_link_slot_full(uint8_t slot)
{
    (void)slot;
    return false;
}
bool lora_link_slot_unconfirmed_full(uint8_t slot)
{
    (void)slot;
    return false;
}
bool lora_link_active_tank_unconfirmed_full(void)
{
    return false;
}
bool lora_link_slot_awaiting(uint8_t slot)
{
    (void)slot;
    return false;
}
bool lora_link_slot_low(uint8_t slot)
{
    (void)slot;
    return false;
}
bool lora_link_slot_fresh(uint8_t slot)
{
    (void)slot;
    return false;
}
bool lora_link_slot_online(uint8_t slot)
{
    (void)slot;
    return false;
}
bool lora_link_slot_flowing(uint8_t slot)
{
    (void)slot;
    return false;
}
bool lora_link_tank_bound(void)
{
    return false;
}
bool lora_link_tank_heard(void)
{
    return false;
}
bool lora_link_tank_online(void)
{
    return false;
}
uint16_t lora_link_tank_age_sec(void)
{
    return 0xFFFF;
}
int16_t lora_link_tank_rssi_dbm(void)
{
    return 0;
}
int8_t lora_link_tank_snr_db(void)
{
    return 0;
}
const uint8_t *lora_link_tank_id(void)
{
    static const uint8_t z[TANKLINK_LORA_TANK_ID_LEN];
    return z;
}
uint8_t lora_link_tank_flags(void)
{
    return 0;
}
uint8_t lora_link_tank_raw_flags(void)
{
    return 0;
}
uint8_t lora_link_tank_battery_pct(void)
{
    return 0;
}
uint8_t lora_link_tank_fw_major(void)
{
    return 0;
}
uint8_t lora_link_tank_fw_minor(void)
{
    return 0;
}
uint8_t lora_link_tank_fw_patch(void)
{
    return 0;
}
uint8_t lora_link_tank_hw_rev(void)
{
    return 0;
}
uint8_t lora_link_tank_fault(void)
{
    return 0;
}
bool lora_link_tank_has_ble_token(void)
{
    return false;
}
const uint8_t *lora_link_tank_ble_token(void)
{
    static const uint8_t z[TANKLINK_LORA_BLE_TOKEN_LEN];
    return z;
}

#else

/* A sensor is offline after this many update intervals without a packet
 * (in halves: 5 = 2.5 intervals), and never sooner than the floor. */
#define STALE_HALF_BEATS 5
#define STALE_MIN_SEC 30

/** Radio-side state of one paired sensor, indexed like pump_tanks nodes. */
typedef struct {
    bool heard;
    bool was_online;
    bool has_key;
    bool seq_known;
    bool fresh_since_boot; /* a packet arrived since boot (not just restored) */
    bool boot_flags_known; /* boot_flags holds the last reading saved before boot */
    uint8_t boot_flags;
    bool last_pending;
    bool last_saved_once;
    int64_t last_rx_us;
    int64_t last_saved_us;
    uint8_t key[TANKLINK_LORA_KEY_LEN];          /* tags every packet */
    uint8_t token[TANKLINK_LORA_BLE_TOKEN_LEN]; /* the tank's BLE OTA token */
    uint8_t flags;
    uint8_t bat;
    uint8_t fw[3];
    uint8_t hw_rev;
    uint8_t fault;
    uint8_t last_saved_flags;
    uint16_t beat_sec; /* the interval its last STATUS said it uses, 0 = unknown */
    int16_t rssi_dbm;
    int8_t snr_db;
    uint32_t last_seq;
} node_rt_t;

typedef struct {
    uint8_t ver;
    uint8_t tank_id[TANKLINK_LORA_TANK_ID_LEN];
    uint8_t flags;
    uint8_t bat;
    uint8_t fw[3];
    uint8_t hw_rev;
    int8_t snr_db;
    int16_t rssi_dbm;
    int64_t rx_local_unix; /* pump clock (local time) when the packet arrived */
} tank_last_rec_t;

static bool s_ready;
static bool s_pairing;
static int64_t s_pair_deadline_us;
static node_rt_t s_rt[PUMP_NODE_MAX];
static const uint8_t s_zero_token[TANKLINK_LORA_BLE_TOKEN_LEN];

static void node_key(char *buf, size_t cap, const char *base, uint8_t node)
{
    snprintf(buf, cap, "%s%u", base, (unsigned)node);
}

static void rt_reset(uint8_t node)
{
    memset(&s_rt[node], 0, sizeof(s_rt[node]));
}

static bool node_mac(uint8_t node, uint8_t mac[6])
{
    pump_tank_node_t n;
    if (!pump_tanks_node_get(node, &n)) {
        return false;
    }
    memcpy(mac, n.mac, 6);
    return true;
}

static void save_key(uint8_t node)
{
    char key[12];
    node_key(key, sizeof(key), NVS_KEY_LINK, node);
    nvs_handle_t h;
    if (nvs_open(NVS_NS, NVS_READWRITE, &h) != ESP_OK) {
        return;
    }
    esp_err_t err = s_rt[node].has_key
                        ? nvs_set_blob(h, key, s_rt[node].key, sizeof(s_rt[node].key))
                        : nvs_erase_key(h, key);
    if (err == ESP_OK || err == ESP_ERR_NVS_NOT_FOUND) {
        err = nvs_commit(h);
    }
    nvs_close(h);
    if (err != ESP_OK) {
        ESP_LOGW(TAG, "save key %u failed: %s", node, esp_err_to_name(err));
    }
}

/* Saved on every new packet so a restart still refuses old (replayed) seqs. */
static void save_seq(uint8_t node)
{
    char key[12];
    node_key(key, sizeof(key), NVS_KEY_SEQ, node);
    nvs_handle_t h;
    if (nvs_open(NVS_NS, NVS_READWRITE, &h) != ESP_OK) {
        return;
    }
    esp_err_t err = nvs_set_u32(h, key, s_rt[node].last_seq);
    if (err == ESP_OK) {
        err = nvs_commit(h);
    }
    nvs_close(h);
    if (err != ESP_OK) {
        ESP_LOGW(TAG, "save seq %u failed: %s", node, esp_err_to_name(err));
    }
}

static void load_key(uint8_t node)
{
    node_rt_t *rt = &s_rt[node];
    char key[12];
    nvs_handle_t h;
    if (nvs_open(NVS_NS, NVS_READONLY, &h) != ESP_OK) {
        return;
    }
    node_key(key, sizeof(key), NVS_KEY_LINK, node);
    size_t len = sizeof(rt->key);
    if (nvs_get_blob(h, key, rt->key, &len) == ESP_OK && len == sizeof(rt->key) &&
        tl_nonzero(rt->key, sizeof(rt->key))) {
        rt->has_key = true;
        tl_derive_ota_token(rt->key, rt->token);
    } else {
        memset(rt->key, 0, sizeof(rt->key));
    }
    node_key(key, sizeof(key), NVS_KEY_SEQ, node);
    rt->seq_known = nvs_get_u32(h, key, &rt->last_seq) == ESP_OK;
    nvs_close(h);
}

static void erase_node_keys(uint8_t node)
{
    char key[12];
    nvs_handle_t h;
    if (nvs_open(NVS_NS, NVS_READWRITE, &h) != ESP_OK) {
        return;
    }
    node_key(key, sizeof(key), NVS_KEY_LINK, node);
    (void)nvs_erase_key(h, key);
    node_key(key, sizeof(key), NVS_KEY_SEQ, node);
    (void)nvs_erase_key(h, key);
    node_key(key, sizeof(key), NVS_KEY_LAST, node);
    (void)nvs_erase_key(h, key);
    (void)nvs_commit(h);
    nvs_close(h);
}

static uint16_t node_age_sec(uint8_t node)
{
    const node_rt_t *rt = &s_rt[node];
    if (!rt->heard || rt->last_rx_us == 0) {
        return 0xFFFF;
    }
    int64_t age = (esp_timer_get_time() - rt->last_rx_us) / 1000000LL;
    if (age < 0) {
        age = 0;
    }
    if (age > 65535) {
        age = 65535;
    }
    return (uint16_t)age;
}

/*
 * How long [node] may stay silent before it counts as offline. It follows
 * the longer of the interval the sensor last reported and the one the pump
 * asks for: right after a change the sensor still sleeps its old interval
 * once (it learns the new one from the next ACK).
 */
static uint16_t node_stale_sec(uint8_t node)
{
    uint32_t beat = pump_config_tank_beat_sec();
    if (node < PUMP_NODE_MAX && s_rt[node].beat_sec > beat) {
        beat = s_rt[node].beat_sec;
    }
    const uint32_t stale = beat * STALE_HALF_BEATS / 2;
    return (uint16_t)(stale < STALE_MIN_SEC ? STALE_MIN_SEC : stale);
}

static bool node_online(uint8_t node)
{
    if (node >= PUMP_NODE_MAX || !pump_tanks_node_get(node, NULL) || !s_rt[node].heard) {
        return false;
    }
    return node_age_sec(node) <= node_stale_sec(node);
}

/** Radio state of the selected tank's sensor, or NULL. */
static const node_rt_t *active_rt(void)
{
    const uint8_t node = pump_tanks_active_node();
    return node == PUMP_NODE_NONE ? NULL : &s_rt[node];
}

/* Needs a known time: the age is stored as the packet's clock time. */
static void save_last(uint8_t node)
{
    node_rt_t *rt = &s_rt[node];
    int64_t now_unix = 0;
    uint8_t mac[6];
    if (!rt->heard || !node_mac(node, mac) || !pump_clock_unix_now(&now_unix)) {
        return;
    }
    const int64_t age_s = (esp_timer_get_time() - rt->last_rx_us) / 1000000LL;
    tank_last_rec_t rec = {
        .ver = LAST_REC_VER,
        .flags = rt->flags,
        .bat = rt->bat,
        .fw = {rt->fw[0], rt->fw[1], rt->fw[2]},
        .hw_rev = rt->hw_rev,
        .snr_db = rt->snr_db,
        .rssi_dbm = rt->rssi_dbm,
        .rx_local_unix = now_unix - (age_s > 0 ? age_s : 0),
    };
    memcpy(rec.tank_id, mac, sizeof(rec.tank_id));
    char key[12];
    node_key(key, sizeof(key), NVS_KEY_LAST, node);
    nvs_handle_t h;
    if (nvs_open(NVS_NS, NVS_READWRITE, &h) != ESP_OK) {
        return;
    }
    esp_err_t err = nvs_set_blob(h, key, &rec, sizeof(rec));
    if (err == ESP_OK) {
        err = nvs_commit(h);
    }
    nvs_close(h);
    if (err != ESP_OK) {
        ESP_LOGW(TAG, "save last-seen failed: %s", esp_err_to_name(err));
        return;
    }
    rt->last_pending = false;
    rt->last_saved_us = esp_timer_get_time();
    rt->last_saved_once = true;
    rt->last_saved_flags = rt->flags;
}

/* After each packet: save now if the floats changed, otherwise rate-limit. */
static void note_last_changed(uint8_t node)
{
    node_rt_t *rt = &s_rt[node];
    const bool flags_changed = !rt->last_saved_once || rt->flags != rt->last_saved_flags;
    if (flags_changed || esp_timer_get_time() - rt->last_saved_us >= LAST_SAVE_MIN_US) {
        save_last(node);
    } else {
        rt->last_pending = true;
    }
}

static void poll_last_save(void)
{
    for (uint8_t n = 0; n < PUMP_NODE_MAX; n++) {
        if (s_rt[n].last_pending &&
            esp_timer_get_time() - s_rt[n].last_saved_us >= LAST_SAVE_MIN_US) {
            save_last(n);
        }
    }
}

/*
 * Restore a sensor's last packet so a restart does not show it as never
 * heard (only when the clock is known, RTC). A restored "full" still counts
 * as full while the record is inside the sensor's offline window, as if the
 * pump had not restarted. Nothing else restored starts a fill: low and ready
 * need a packet sent since boot. The floats are also kept apart (boot_flags,
 * even without a clock) so a tank that was full before the restart is not
 * filled blind once that window has passed.
 */
static void restore_last(uint8_t node)
{
    uint8_t mac[6];
    if (!node_mac(node, mac)) {
        return;
    }
    char key[12];
    node_key(key, sizeof(key), NVS_KEY_LAST, node);
    tank_last_rec_t rec;
    size_t len = sizeof(rec);
    nvs_handle_t h;
    if (nvs_open(NVS_NS, NVS_READONLY, &h) != ESP_OK) {
        return;
    }
    esp_err_t err = nvs_get_blob(h, key, &rec, &len);
    nvs_close(h);
    if (err != ESP_OK || len != sizeof(rec) || rec.ver != LAST_REC_VER ||
        memcmp(rec.tank_id, mac, sizeof(mac)) != 0) {
        return;
    }
    node_rt_t *rt = &s_rt[node];
    /* The floats as last heard, whatever their age: a full reading too old
     * to trust makes a manual start ask first and an automatic one wait (see
     * lora_link_slot_unconfirmed_full). */
    rt->boot_flags = rec.flags;
    rt->boot_flags_known = true;
    int64_t now_unix = 0;
    if (!pump_clock_unix_now(&now_unix)) {
        ESP_LOGI(TAG, "sensor %u last-seen not restored: clock unknown (flags=0x%02x)", node,
                 rec.flags);
        return;
    }
    int64_t age = now_unix - rec.rx_local_unix;
    if (age < -120) {
        /* Clock went backwards by more than a little: the record is unusable. */
        ESP_LOGW(TAG, "sensor %u last-seen in the future (%lld s); ignoring", node,
                 (long long)-age);
        return;
    }
    if (age < 0) {
        age = 0;
    }
    rt->heard = true;
    rt->last_rx_us = esp_timer_get_time() - age * 1000000LL;
    rt->flags = rec.flags;
    rt->bat = rec.bat;
    memcpy(rt->fw, rec.fw, sizeof(rt->fw));
    rt->hw_rev = rec.hw_rev;
    rt->rssi_dbm = rec.rssi_dbm;
    rt->snr_db = rec.snr_db;
    rt->last_saved_once = true;
    rt->last_saved_flags = rec.flags;
    rt->was_online = node_online(node);
    ESP_LOGI(TAG, "sensor %u last heard %lld s ago (restored, %s) flags=0x%02x", node,
             (long long)age, rt->was_online ? "online" : "stale", rec.flags);
}

static void send_ack(const tanklink_lora_status_t *pkt, const uint8_t key[TL_KEY_LEN])
{
    uint8_t buf[TANKLINK_LORA_STATUS_BEAT_LEN];
    tanklink_lora_status_t *ack = (tanklink_lora_status_t *)buf;
    memset(buf, 0, sizeof(buf));
    ack->magic0 = TANKLINK_LORA_MAGIC0;
    ack->magic1 = TANKLINK_LORA_MAGIC1;
    ack->ver = TANKLINK_LORA_VER;
    ack->type = TANKLINK_LORA_TYPE_ACK;
    ack->seq = pkt->seq;
    memcpy(ack->tank_id, pkt->tank_id, TANKLINK_LORA_TANK_ID_LEN);
    /* The interval every sensor should use from its next sleep. */
    tanklink_lora_put_beat(buf, pump_config_tank_beat_sec());
    const size_t len =
        tl_lora_seal(key, buf, TANKLINK_LORA_STATUS_BODY_LEN + TANKLINK_LORA_BEAT_LEN);
    esp_err_t err = sx1278_send(buf, len, 1500);
    if (err != ESP_OK) {
        ESP_LOGW(TAG, "ACK TX failed: %s", esp_err_to_name(err));
    }
    (void)sx1278_start_rx();
}

/*
 * The standby glow for the selected tank. Full comes first and uses the
 * same test as the start check (a restored full reading inside the offline
 * window counts). Low and ready need a packet since boot: otherwise white.
 */
static void show_tank_led(void)
{
    const uint8_t slot = pump_tanks_active();
    status_led_tank_t state = STATUS_LED_TANK_UNKNOWN;
    if (lora_link_slot_full(slot)) {
        state = STATUS_LED_TANK_FULL;
    } else if (lora_link_slot_low(slot)) {
        state = STATUS_LED_TANK_LOW;
    } else if (lora_link_slot_fresh(slot)) {
        state = STATUS_LED_TANK_READY;
    }
    status_led_set_tank_state(state);
}

/* A refused "was full, not confirmed" start is moot once the selected
 * tank reports again or another tank is selected. */
static void clear_unconfirmed_error(void)
{
    if (pump_control_last_error() == PUMP_ERR_TANK_UNCONFIRMED &&
        !lora_link_active_tank_unconfirmed_full()) {
        pump_control_clear_error();
    }
}

void lora_link_on_active_changed(void)
{
    const uint8_t node = pump_tanks_active_node();
    show_tank_led();
    /* "Tank out of range" is about the selected tank only. */
    if (pump_control_last_error() == PUMP_ERR_TANK_OFFLINE &&
        (node == PUMP_NODE_NONE || node_online(node))) {
        pump_control_clear_error();
    }
    clear_unconfirmed_error();
}

static void notify_after_packet(bool active)
{
    if (active) {
        gatt_svr_notify_tank();
    }
    gatt_svr_notify_nodes();
}

static void apply_tank_packet(uint8_t node, const tanklink_lora_status_t *pkt,
                              int16_t rssi_dbm, int8_t snr_db)
{
    const uint8_t fault = pkt->fault;
    node_rt_t *rt = &s_rt[node];
    rt->heard = true;
    rt->fresh_since_boot = true;
    rt->last_rx_us = esp_timer_get_time();
    rt->flags = pkt->flags;
    rt->bat = pkt->battery_pct;
    rt->fault = fault;
    rt->fw[0] = pkt->fw_major;
    rt->fw[1] = pkt->fw_minor;
    rt->fw[2] = pkt->fw_patch;
    rt->hw_rev = pkt->hw_rev;
    rt->rssi_dbm = rssi_dbm;
    rt->snr_db = snr_db;
    pump_battery_log_note(node, rt->bat);
    pump_alert_note_battery(node, rt->bat);
    const bool active = node == pump_tanks_active_node();
    bool full = false;
    if (active) {
        full = pump_tanks_active_is_full(pkt->flags);
        show_tank_led();
        clear_unconfirmed_error();
        /* Only the selected tank stops a fill; other tanks may well be full
         * (pump_flow stops it too for a full tank the water reaches). */
        if (full && pump_control_is_on() && pump_flow_active_full_stops()) {
            pump_control_set(false, PUMP_CAUSE_TANK_FULL);
        }
    }
    ESP_LOGI(TAG,
             "sensor %u RX type=%u flags=0x%02x bat=%u%% seq=%lu fw=%u.%u.%u%s full=%d "
             "fault=%u rssi=%d snr=%d",
             node, pkt->type, pkt->flags, pkt->battery_pct, (unsigned long)pkt->seq,
             pkt->fw_major,
             pkt->fw_minor, pkt->fw_patch, active ? " (selected)" : "", (int)full,
             fault, (int)rssi_dbm, (int)snr_db);
    note_last_changed(node);
    notify_after_packet(active);
    status_led_notify_activity();
}

/**
 * A tagged packet from a paired sensor. A new (higher) seq changes state; the
 * last seq again is a retry whose ACK got lost, so only the signal is
 * updated. Anything older is a replay and was dropped by the caller.
 */
static void handle_packet(uint8_t node, const tanklink_lora_status_t *pkt, int16_t rssi,
                          int8_t snr)
{
    node_rt_t *rt = &s_rt[node];
    if (!rt->seq_known || pkt->seq != rt->last_seq) {
        rt->last_seq = pkt->seq;
        rt->seq_known = true;
        save_seq(node);
        apply_tank_packet(node, pkt, rssi, snr);
    } else {
        rt->rssi_dbm = rssi;
        rt->snr_db = snr;
        notify_after_packet(node == pump_tanks_active_node());
    }
}

static void restore_led_after_tank_pair(void)
{
    if (status_led_get_mode() != STATUS_LED_TANK_PAIRING) {
        return;
    }
    /* Back to what was showing: the update animation if an update is running. */
    pump_control_restore_led();
}

static bool pairing_window_open(void)
{
    if (!s_pairing) {
        return false;
    }
    if (esp_timer_get_time() >= s_pair_deadline_us) {
        s_pairing = false;
        ESP_LOGI(TAG, "tank pair window closed");
        restore_led_after_tank_pair();
        gatt_svr_notify_tank();
        return false;
    }
    return true;
}

static void on_pair_packet(const uint8_t *buf, size_t n, int16_t rssi, int8_t snr)
{
    const tanklink_lora_status_t *pkt = (const tanklink_lora_status_t *)buf;
    if (n < TANKLINK_LORA_PAIR_LEN) {
        ESP_LOGW(TAG, "PAIR ignored — %u bytes", (unsigned)n);
        return;
    }
    if (!pairing_window_open()) {
        ESP_LOGW(TAG, "PAIR ignored — window closed");
        return;
    }
    /* The tank's new link key, and the tag it made with it. */
    const uint8_t *link_key = buf + TANKLINK_LORA_STATUS_BODY_LEN;
    if (!tl_nonzero(link_key, TANKLINK_LORA_KEY_LEN) || !tl_lora_verify(link_key, buf, n)) {
        ESP_LOGW(TAG, "PAIR ignored — bad tag");
        return;
    }
    uint8_t node = 0;
    bool added = false;
    const esp_err_t err = pump_tanks_node_add(pkt->tank_id, &node, &added);
    if (err == ESP_ERR_NO_MEM) {
        ESP_LOGW(TAG, "PAIR ignored — %d sensors already paired", PUMP_NODE_MAX);
        return;
    }
    if (err != ESP_OK) {
        ESP_LOGW(TAG, "PAIR ignored — %s", esp_err_to_name(err));
        return;
    }
    if (added) {
        rt_reset(node);
        erase_node_keys(node);
        pump_battery_log_clear(node);
    }
    node_rt_t *rt = &s_rt[node];
    memcpy(rt->key, link_key, TANKLINK_LORA_KEY_LEN);
    rt->has_key = true;
    tl_derive_ota_token(rt->key, rt->token);
    save_key(node);
    /* A new key starts a new seq history (the tank may have been erased). */
    rt->seq_known = false;
    s_pairing = false;
    restore_led_after_tank_pair();
    send_ack(pkt, rt->key);
    pump_buzz(PUMP_BUZZ_PAIRING);
    ESP_LOGI(TAG, "sensor %u %s %02x:%02x:%02x:%02x:%02x:%02x", node,
             added ? "paired" : "re-paired", pkt->tank_id[0], pkt->tank_id[1],
             pkt->tank_id[2], pkt->tank_id[3], pkt->tank_id[4], pkt->tank_id[5]);
    handle_packet(node, pkt, rssi, snr);
    /* A first sensor becomes the selected tank's sensor; slots may have changed. */
    lora_link_on_active_changed();
    gatt_svr_notify_tank();
    gatt_svr_notify_tanks();
    gatt_svr_notify_nodes();
}

/**
 * A tank that was paired with this pump went into pairing mode (it is leaving):
 * remove its sensor, as if it were unpaired from the app. Only the pump that
 * holds the tank's current link key can verify it, so a tank that was just
 * paired again with this same pump (which has the new key) is not removed.
 * Refused while the pump fills that tank's tank, as the app's Unpair is.
 */
static void on_unpair_packet(const uint8_t *buf, size_t n)
{
    const tanklink_lora_status_t *pkt = (const tanklink_lora_status_t *)buf;
    const int node = pump_tanks_node_find(pkt->tank_id);
    if (node < 0) {
        return; /* not ours */
    }
    node_rt_t *rt = &s_rt[node];
    if (!rt->has_key || !tl_lora_verify(rt->key, buf, n)) {
        ESP_LOGW(TAG, "UNPAIR ignored — sensor %d bad tag (re-paired with a new key?)", node);
        return;
    }
    if (rt->seq_known && pkt->seq < rt->last_seq) {
        ESP_LOGW(TAG, "UNPAIR ignored — sensor %d old seq", node);
        return;
    }
    uint8_t key[TL_KEY_LEN]; /* the removal clears the runtime state */
    memcpy(key, rt->key, sizeof(key));
    const esp_err_t err = lora_link_unpair_node((uint8_t)node);
    if (err != ESP_OK) {
        ESP_LOGW(TAG, "UNPAIR for sensor %d refused: %s", node, esp_err_to_name(err));
    } else {
        ESP_LOGI(TAG, "sensor %d left: its tank went into pairing mode", node);
        send_ack(pkt, key);
        pump_alert_raise(TL_ALERT_SENSOR_REMOVED, (uint8_t)node);
    }
    memset(key, 0, sizeof(key));
}

static void on_status_packet(const uint8_t *buf, size_t n, int16_t rssi, int8_t snr)
{
    const tanklink_lora_status_t *pkt = (const tanklink_lora_status_t *)buf;
    const int node = pump_tanks_node_find(pkt->tank_id);
    if (node < 0) {
        ESP_LOGW(TAG, "STATUS ignored — sensor %02x%02x not paired", pkt->tank_id[4],
                 pkt->tank_id[5]);
        return;
    }
    node_rt_t *rt = &s_rt[node];
    /* The tag covers the whole packet as sent, including fields we don't know. */
    if (!rt->has_key || !tl_lora_verify(rt->key, buf, n)) {
        ESP_LOGW(TAG, "STATUS ignored — sensor %d bad tag", node);
        return;
    }
    if (rt->seq_known && pkt->seq < rt->last_seq) {
        ESP_LOGW(TAG, "STATUS ignored — sensor %d old seq %lu < %lu", node,
                 (unsigned long)pkt->seq, (unsigned long)rt->last_seq);
        return;
    }
    send_ack(pkt, rt->key);
    const uint16_t beat = tanklink_lora_beat(buf, n);
    if (beat != rt->beat_sec) {
        ESP_LOGI(TAG, "sensor %d updates every %us", node, (unsigned)beat);
        rt->beat_sec = beat;
    }
    handle_packet((uint8_t)node, pkt, rssi, snr);
}

/** Notice sensors dropping out of range (and coming back). */
static void poll_online(void)
{
    const uint8_t active = pump_tanks_active_node();
    for (uint8_t n = 0; n < PUMP_NODE_MAX; n++) {
        if (!pump_tanks_node_get(n, NULL)) {
            continue;
        }
        node_rt_t *rt = &s_rt[n];
        const bool online = node_online(n);
        if (rt->was_online && !online) {
            rt->was_online = false;
            ESP_LOGW(TAG, "sensor %u went offline (no packet ≥%us)", n,
                     (unsigned)node_stale_sec(n));
            if (n == active) {
                show_tank_led();
                pump_control_set_error(PUMP_ERR_TANK_OFFLINE);
                pump_alert_raise(TL_ALERT_TANK_OFFLINE, pump_tanks_active());
            }
            gatt_svr_notify_nodes();
        } else if (online && !rt->was_online) {
            rt->was_online = true;
            if (n == active) {
                show_tank_led();
            }
            if (n == active && pump_control_last_error() == PUMP_ERR_TANK_OFFLINE) {
                pump_control_clear_error();
            }
        }
    }
}

/* How often the task checks the radio is still listening. */
#define RADIO_CHECK_US (30LL * 1000000)

/**
 * The SX1278 can drop out of receive on its own (a supply glitch resets it
 * to FSK standby), and the pump would then never hear a tank again. Check
 * its mode now and then, and reset and set it up again if it changed.
 */
static void check_radio(void)
{
    static int64_t s_next_check_us;
    const int64_t now = esp_timer_get_time();
    if (now < s_next_check_us) {
        return;
    }
    s_next_check_us = now + RADIO_CHECK_US;
    if (sx1278_rx_running()) {
        return;
    }
    ESP_LOGW(TAG, "radio left receive mode — resetting it");
    esp_err_t err = sx1278_recover();
    if (err == ESP_OK) {
        err = sx1278_start_rx();
    }
    if (err != ESP_OK) {
        ESP_LOGE(TAG, "radio recovery failed: %s", esp_err_to_name(err));
    }
}

static void lora_task(void *arg)
{
    (void)arg;
    uint8_t buf[64];
    /* Full-tank stops come through here: watched like the poll task. */
    const bool watched = esp_task_wdt_add(NULL) == ESP_OK;
    while (true) {
        if (watched) {
            esp_task_wdt_reset();
        }
        check_radio();
        (void)pairing_window_open();
        poll_last_save();
        poll_online();
        size_t n = 0;
        int16_t rssi = 0;
        int8_t snr = 0;
        esp_err_t err = sx1278_poll_recv_ex(buf, sizeof(buf), &n, &rssi, &snr);
        if (err == ESP_OK && n >= TANKLINK_LORA_STATUS_LEN) {
            const tanklink_lora_status_t *pkt = (const tanklink_lora_status_t *)buf;
            if (pkt->magic0 != TANKLINK_LORA_MAGIC0 ||
                pkt->magic1 != TANKLINK_LORA_MAGIC1 ||
                pkt->ver != TANKLINK_LORA_VER) {
                vTaskDelay(pdMS_TO_TICKS(15));
                continue;
            }
            if (pkt->type == TANKLINK_LORA_TYPE_PAIR) {
                on_pair_packet(buf, n, rssi, snr);
            } else if (pkt->type == TANKLINK_LORA_TYPE_STATUS) {
                on_status_packet(buf, n, rssi, snr);
            } else if (pkt->type == TANKLINK_LORA_TYPE_UNPAIR) {
                on_unpair_packet(buf, n);
            }
        } else if (err != ESP_ERR_NOT_FOUND && err != ESP_ERR_INVALID_CRC) {
            vTaskDelay(pdMS_TO_TICKS(20));
        }
        vTaskDelay(pdMS_TO_TICKS(15));
    }
}

esp_err_t lora_link_init(void)
{
    for (uint8_t n = 0; n < PUMP_NODE_MAX; n++) {
        rt_reset(n);
    }
    for (uint8_t n = 0; n < PUMP_NODE_MAX; n++) {
        if (!pump_tanks_node_get(n, NULL)) {
            continue;
        }
        load_key(n);
        restore_last(n);
        uint8_t mac[6];
        (void)node_mac(n, mac);
        ESP_LOGI(TAG, "sensor %u %02x:%02x:%02x:%02x:%02x:%02x ble_tok=%d", n, mac[0], mac[1],
                 mac[2], mac[3], mac[4], mac[5], (int)s_rt[n].has_key);
    }
    lora_link_on_active_changed();

    sx1278_config_t cfg = {
        .pin_sck = CONFIG_PUMP_LORA_SCK_GPIO,
        .pin_miso = CONFIG_PUMP_LORA_MISO_GPIO,
        .pin_mosi = CONFIG_PUMP_LORA_MOSI_GPIO,
        .pin_cs = CONFIG_PUMP_LORA_CS_GPIO,
        .pin_rst = CONFIG_PUMP_LORA_RST_GPIO,
        .pin_dio0 = CONFIG_PUMP_LORA_DIO0_GPIO,
        .freq_hz = (uint32_t)CONFIG_PUMP_LORA_FREQ_HZ,
    };
    esp_err_t err = sx1278_init(&cfg);
    if (err != ESP_OK) {
        ESP_LOGW(TAG, "RA-02 not ready (%s) — continuing without LoRa",
                 esp_err_to_name(err));
        s_ready = false;
        return err;
    }
    err = sx1278_start_rx();
    if (err != ESP_OK) {
        ESP_LOGW(TAG, "RX start failed: %s", esp_err_to_name(err));
        s_ready = false;
        return err;
    }
    s_ready = true;
    /* Room for a fill stopping here: the 2.4 KB history save and a notify. */
    if (xTaskCreate(lora_task, "lora_rx", 5120, NULL, 5, NULL) != pdPASS) {
        ESP_LOGW(TAG, "lora_rx task failed");
        s_ready = false;
        return ESP_ERR_NO_MEM;
    }
    show_tank_led(); /* a restored full record inside its window shows blue; the rest waits for a packet */
    ESP_LOGI(TAG, "listening for tank sensors @ %u Hz", (unsigned)CONFIG_PUMP_LORA_FREQ_HZ);
    return ESP_OK;
}

bool lora_link_ready(void)
{
    return s_ready;
}

esp_err_t lora_link_start_tank_pair(uint32_t timeout_ms)
{
    if (!s_ready) {
        return ESP_ERR_INVALID_STATE;
    }
    if (timeout_ms < 5000) {
        timeout_ms = CONFIG_PUMP_TANK_PAIR_TIMEOUT_MS;
    }
    s_pairing = true;
    s_pair_deadline_us = esp_timer_get_time() + (int64_t)timeout_ms * 1000;
    status_led_set_mode(STATUS_LED_TANK_PAIRING);
    ESP_LOGI(TAG, "tank pair window open (%u ms)", (unsigned)timeout_ms);
    pump_buzz(PUMP_BUZZ_PAIRING);
    gatt_svr_notify_tank();
    return ESP_OK;
}

void lora_link_stop_tank_pair(void)
{
    if (s_pairing) {
        s_pairing = false;
        ESP_LOGI(TAG, "tank pair window stopped");
        restore_led_after_tank_pair();
        gatt_svr_notify_tank();
    }
}

bool lora_link_tank_pairing_active(void)
{
    return pairing_window_open();
}

esp_err_t lora_link_unpair_node(uint8_t node)
{
    const esp_err_t err = pump_tanks_node_remove(node, pump_control_is_on());
    if (err != ESP_OK) {
        return err;
    }
    rt_reset(node);
    erase_node_keys(node);
    pump_battery_log_clear(node);
    ESP_LOGI(TAG, "sensor %u unpaired", node);
    lora_link_on_active_changed();
    gatt_svr_notify_tank();
    gatt_svr_notify_tanks();
    gatt_svr_notify_nodes();
    gatt_svr_notify_sched();
    return ESP_OK;
}

bool lora_link_node_status(uint8_t node, lora_node_status_t *out)
{
    if (node >= PUMP_NODE_MAX || !pump_tanks_node_get(node, NULL)) {
        return false;
    }
    if (!out) {
        return true;
    }
    const node_rt_t *rt = &s_rt[node];
    memset(out, 0, sizeof(*out));
    out->heard = rt->heard;
    out->online = node_online(node);
    out->age_sec = node_age_sec(node);
    out->raw_flags = rt->flags;
    out->battery_pct = rt->bat;
    memcpy(out->fw, rt->fw, sizeof(out->fw));
    out->hw_rev = rt->hw_rev;
    out->fault = rt->fault;
    out->rssi_dbm = rt->heard ? rt->rssi_dbm : 0;
    out->snr_db = rt->heard ? rt->snr_db : 0;
    out->has_ble_token = rt->has_key;
    out->beat_sec = rt->beat_sec;
    out->stale_sec = node_stale_sec(node);
    memcpy(out->ble_token, rt->token, sizeof(out->ble_token));
    return true;
}

bool lora_link_slot_full(uint8_t slot)
{
    const uint8_t node = pump_tanks_slot_node(slot);
    /* A reading restored after a restart counts while it is inside the
     * offline window, the same as one heard before the restart would have. */
    return node != PUMP_NODE_NONE && node_online(node) &&
           pump_tanks_slot_is_full(slot, s_rt[node].flags);
}

bool lora_link_slot_unconfirmed_full(uint8_t slot)
{
    const uint8_t node = pump_tanks_slot_node(slot);
    if (node == PUMP_NODE_NONE) {
        return false;
    }
    if (node_online(node)) {
        /* A trusted reading: lora_link_slot_full decides. */
        return false;
    }
    /* Full when it went quiet, or in a record too old (or without a clock to
     * date it) after a restart. */
    const node_rt_t *rt = &s_rt[node];
    if (rt->heard) {
        return pump_tanks_slot_is_full(slot, rt->flags);
    }
    return rt->boot_flags_known && pump_tanks_slot_is_full(slot, rt->boot_flags);
}

bool lora_link_active_tank_unconfirmed_full(void)
{
    return lora_link_slot_unconfirmed_full(pump_tanks_active());
}

bool lora_link_slot_awaiting(uint8_t slot)
{
    const uint8_t node = pump_tanks_slot_node(slot);
    return node != PUMP_NODE_NONE && !s_rt[node].fresh_since_boot &&
           esp_timer_get_time() < (int64_t)node_stale_sec(node) * 1000000LL;
}

bool lora_link_active_tank_full(void)
{
    return lora_link_slot_full(pump_tanks_active());
}

bool lora_link_slot_fresh(uint8_t slot)
{
    const uint8_t node = pump_tanks_slot_node(slot);
    return node != PUMP_NODE_NONE && node_online(node) && s_rt[node].seq_known &&
           s_rt[node].fresh_since_boot;
}

bool lora_link_slot_low(uint8_t slot)
{
    /* Only a reading the tank actually sent since boot: a record restored
     * from flash after a restart must not start a fill. */
    return lora_link_slot_fresh(slot) &&
           pump_tanks_slot_is_low(slot, s_rt[pump_tanks_slot_node(slot)].flags);
}

bool lora_link_slot_online(uint8_t slot)
{
    return node_online(pump_tanks_slot_node(slot));
}

bool lora_link_slot_flowing(uint8_t slot)
{
    /* Like low: only a reading sent since boot, never one restored from flash. */
    return lora_link_slot_fresh(slot) &&
           pump_tanks_slot_is_flowing(slot, s_rt[pump_tanks_slot_node(slot)].flags);
}

bool lora_link_tank_bound(void)
{
    return pump_tanks_active_node() != PUMP_NODE_NONE;
}
bool lora_link_tank_heard(void)
{
    const node_rt_t *rt = active_rt();
    return rt && rt->heard;
}
bool lora_link_tank_online(void)
{
    return node_online(pump_tanks_active_node());
}
uint16_t lora_link_tank_age_sec(void)
{
    const uint8_t node = pump_tanks_active_node();
    return node == PUMP_NODE_NONE ? 0xFFFF : node_age_sec(node);
}
uint16_t lora_link_tank_stale_sec(void)
{
    const uint8_t node = pump_tanks_active_node();
    return node == PUMP_NODE_NONE ? node_stale_sec(PUMP_NODE_MAX) : node_stale_sec(node);
}
void lora_link_on_beat_changed(void)
{
    /* Offline windows follow the interval: a longer one may bring a sensor back. */
    poll_online();
    gatt_svr_notify_tank();
    gatt_svr_notify_nodes();
}
int16_t lora_link_tank_rssi_dbm(void)
{
    const node_rt_t *rt = active_rt();
    return rt && rt->heard ? rt->rssi_dbm : 0;
}
int8_t lora_link_tank_snr_db(void)
{
    const node_rt_t *rt = active_rt();
    return rt && rt->heard ? rt->snr_db : 0;
}
const uint8_t *lora_link_tank_id(void)
{
    static uint8_t id[TANKLINK_LORA_TANK_ID_LEN];
    if (!node_mac(pump_tanks_active_node(), id)) {
        memset(id, 0, sizeof(id));
    }
    return id;
}
bool lora_link_tank_has_ble_token(void)
{
    const node_rt_t *rt = active_rt();
    return rt && rt->has_key;
}
const uint8_t *lora_link_tank_ble_token(void)
{
    const node_rt_t *rt = active_rt();
    return rt ? rt->token : s_zero_token;
}
uint8_t lora_link_tank_raw_flags(void)
{
    const node_rt_t *rt = active_rt();
    return rt ? rt->flags : 0;
}
uint8_t lora_link_tank_flags(void)
{
    /* Bit 0 is "selected tank is full" and bit 1 is "almost empty". */
    const uint8_t raw = lora_link_tank_raw_flags();
    uint8_t out = raw & (uint8_t)(TANKLINK_LORA_FLAG_BTN | TANKLINK_LORA_FLAG_PAIRING);
    if (!lora_link_tank_bound()) {
        return out;
    }
    /* The same test as the start check; a full reading too old to trust is
     * pump_flags bit 1 in the Tank payload instead. */
    if (lora_link_active_tank_full()) {
        out |= TANKLINK_LORA_FLAG_SENSOR1;
    }
    if (pump_tanks_mode() == PUMP_SENSOR_MODE_EMPTY && !(raw & TANKLINK_LORA_FLAG_SENSOR2)) {
        out |= TANKLINK_LORA_FLAG_SENSOR2;
    }
    return out;
}
uint8_t lora_link_tank_battery_pct(void)
{
    const node_rt_t *rt = active_rt();
    return rt ? rt->bat : 0;
}
uint8_t lora_link_tank_fw_major(void)
{
    const node_rt_t *rt = active_rt();
    return rt ? rt->fw[0] : 0;
}
uint8_t lora_link_tank_fw_minor(void)
{
    const node_rt_t *rt = active_rt();
    return rt ? rt->fw[1] : 0;
}
uint8_t lora_link_tank_fw_patch(void)
{
    const node_rt_t *rt = active_rt();
    return rt ? rt->fw[2] : 0;
}
uint8_t lora_link_tank_hw_rev(void)
{
    const node_rt_t *rt = active_rt();
    return rt ? rt->hw_rev : 0;
}
uint8_t lora_link_tank_fault(void)
{
    const node_rt_t *rt = active_rt();
    return rt ? rt->fault : 0;
}

#endif /* CONFIG_PUMP_ENABLE_LORA */
