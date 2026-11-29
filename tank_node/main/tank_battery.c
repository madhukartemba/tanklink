#include "tank_battery.h"

#include "esp_adc/adc_cali.h"
#include "esp_adc/adc_cali_scheme.h"
#include "esp_adc/adc_oneshot.h"
#include "esp_log.h"
#include "sdkconfig.h"

#define TAG "TANK_BAT"

/* 1:1 divider (120k/120k) → Vpin = Vbat/2. Atten DB12 covers it. */
#define DIVIDER_RATIO 2

static adc_oneshot_unit_handle_t s_adc;
static adc_cali_handle_t s_cali;
static adc_channel_t s_chan;
static bool s_ok;

esp_err_t tank_battery_init(void)
{
    s_ok = false;
    adc_unit_t unit;
    esp_err_t err = adc_oneshot_io_to_channel(CONFIG_TANK_BAT_ADC_GPIO, &unit, &s_chan);
    if (err != ESP_OK) {
        ESP_LOGW(TAG, "GPIO%d is not an ADC pin", CONFIG_TANK_BAT_ADC_GPIO);
        return err;
    }

    adc_oneshot_unit_init_cfg_t ucfg = {
        .unit_id = unit,
    };
    err = adc_oneshot_new_unit(&ucfg, &s_adc);
    if (err != ESP_OK) {
        ESP_LOGW(TAG, "adc unit: %s", esp_err_to_name(err));
        return err;
    }
    adc_oneshot_chan_cfg_t ccfg = {
        .bitwidth = ADC_BITWIDTH_DEFAULT,
        .atten = ADC_ATTEN_DB_12,
    };
    err = adc_oneshot_config_channel(s_adc, s_chan, &ccfg);
    if (err != ESP_OK) {
        ESP_LOGW(TAG, "adc chan: %s", esp_err_to_name(err));
        return err;
    }
    /* The chip's factory calibration (eFuse): without it a reading can be
     * 100 mV off, which is many percent on a LiPo. */
    adc_cali_curve_fitting_config_t cal = {
        .unit_id = unit,
        .chan = s_chan,
        .atten = ADC_ATTEN_DB_12,
        .bitwidth = ADC_BITWIDTH_DEFAULT,
    };
    err = adc_cali_create_scheme_curve_fitting(&cal, &s_cali);
    if (err != ESP_OK) {
        ESP_LOGW(TAG, "adc calibration: %s", esp_err_to_name(err));
        return err;
    }
    s_ok = true;
    ESP_LOGI(TAG, "ADC GPIO%d ready", CONFIG_TANK_BAT_ADC_GPIO);
    return ESP_OK;
}

/*
 * Resting 1-cell LiPo voltage → state of charge, so that the percentage
 * tracks charge left rather than voltage. A steady drain then lowers the
 * percentage by about the same amount each day, whatever the pack's size,
 * which is what the app's "days left" relies on. Read at wake, before the
 * radio, so the load is small.
 */
static const struct {
    uint16_t mv;
    uint8_t pct;
} k_curve[] = {
    {3300, 1},  {3610, 5},  {3690, 10}, {3710, 15}, {3730, 20}, {3750, 25},
    {3770, 30}, {3790, 35}, {3800, 40}, {3820, 45}, {3840, 50}, {3850, 55},
    {3870, 60}, {3910, 65}, {3950, 70}, {3980, 75}, {4020, 80}, {4080, 85},
    {4110, 90}, {4150, 95}, {4200, 100},
};

static uint8_t pct_from_mv(int vbat_mv)
{
    /*
     * Absent vs empty:
     *  - under 1.5 V → 0 (open ADC / no pack): the app treats 0 as "no reading"
     *  - 1.5–3.3 V → 1 % (pack present but flat): the app shows low battery
     */
    if (vbat_mv < 1500) {
        return 0;
    }
    const size_t n = sizeof(k_curve) / sizeof(k_curve[0]);
    if (vbat_mv <= k_curve[0].mv) {
        return 1;
    }
    if (vbat_mv >= k_curve[n - 1].mv) {
        return 100;
    }
    size_t i = 1;
    while (vbat_mv > k_curve[i].mv) {
        i++;
    }
    const int lo_mv = k_curve[i - 1].mv, hi_mv = k_curve[i].mv;
    const int lo = k_curve[i - 1].pct, hi = k_curve[i].pct;
    return (uint8_t)(lo + (vbat_mv - lo_mv) * (hi - lo) / (hi_mv - lo_mv));
}

uint8_t tank_battery_percent(void)
{
    if (!s_ok) {
        return 0;
    }
    int raw = 0;
    int sum = 0;
    int n = 0;
    for (int i = 0; i < 8; i++) {
        if (adc_oneshot_read(s_adc, s_chan, &raw) == ESP_OK) {
            sum += raw;
            n++;
        }
    }
    int pin_mv = 0;
    if (n == 0 || adc_cali_raw_to_voltage(s_cali, sum / n, &pin_mv) != ESP_OK) {
        ESP_LOGW(TAG, "battery read failed");
        return 0;
    }
    const int vbat_mv = pin_mv * DIVIDER_RATIO;
    uint8_t pct = pct_from_mv(vbat_mv);
    ESP_LOGI(TAG, "vbat=%dmV pct=%u", vbat_mv, pct);
    return pct;
}
