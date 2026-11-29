#include "status_led.h"

#include <algorithm>
#include <cmath>
#include <memory>

#include "esp_log.h"
#include "esp_timer.h"
#include "freertos/FreeRTOS.h"
#include "freertos/task.h"
#include "pixelengine/pixel_engine.hpp"
#include "sdkconfig.h"

#define TAG "STATUS_LED"

#if !CONFIG_PUMP_ENABLE_NEOPIXEL

extern "C" esp_err_t status_led_init(void)
{
    ESP_LOGI(TAG, "disabled");
    return ESP_OK;
}
extern "C" void status_led_set_mode(status_led_mode_t mode)
{
    (void)mode;
}
extern "C" void status_led_hold_fill(uint32_t duration_ms)
{
    (void)duration_ms;
}
extern "C" void status_led_set_hold_color(status_led_hold_color_t color)
{
    (void)color;
}
extern "C" void status_led_set_update_progress(uint8_t percent)
{
    (void)percent;
}
extern "C" void status_led_set_brightness(uint8_t percent)
{
    (void)percent;
}
extern "C" uint8_t status_led_get_brightness(void)
{
    return 70;
}
extern "C" status_led_mode_t status_led_get_mode(void)
{
    return STATUS_LED_IDLE;
}
extern "C" void status_led_set_tank_state(status_led_tank_t state)
{
    (void)state;
}
extern "C" void status_led_notify_ble_connect(void) {}
extern "C" void status_led_notify_activity(void) {}
extern "C" void status_led_show_error(uint8_t code)
{
    (void)code;
}
extern "C" void status_led_show_tank(uint8_t count, uint8_t nth)
{
    (void)count;
    (void)nth;
}

#else

#ifndef CONFIG_PUMP_NEOPIXEL_COUNT
#define CONFIG_PUMP_NEOPIXEL_COUNT 1
#endif

/* ~50 Hz — smooth enough; less RMT contention vs BLE. */
#define FRAME_MS 20
/* While idle the task sleeps; an unchanged frame is re-sent this often in
 * case one was garbled on the wire under BLE load. */
#define KEEP_ALIVE_MS 2000
/* Hold bloom after release: full to empty. */
#define HOLD_SHRINK_MS 450.0f
/* Tank display: one pulse every TANK_PULSE_S, then the zone stays lit for
 * TANK_HOLD_S. */
#define TANK_PULSE_S 0.50f
#define TANK_HOLD_S 1.20f

using pixelengine::Color;
using pixelengine::Layout;
using pixelengine::PixelEngine;

namespace {

PixelEngine s_px;
TaskHandle_t s_task = nullptr;

/* Anything that can change what the LEDs show calls this: the task sleeps
 * while nothing is moving. */
void wake_task(void)
{
    if (s_task != nullptr) {
        xTaskNotifyGive(s_task);
    }
}
volatile status_led_mode_t s_mode = STATUS_LED_BOOT;
/* Hold fill: grows from 0 at s_fill_t0_ms to 100 % after s_fill_ms. */
volatile uint32_t s_fill_t0_ms = 0;
volatile uint32_t s_fill_ms = 1;
volatile uint8_t s_ota_pct_target = 0;
volatile uint8_t s_brightness_pct = 70;
volatile status_led_tank_t s_tank_state = STATUS_LED_TANK_UNKNOWN;
volatile bool s_connect_pulse_req = false;
volatile bool s_activity_pulse_req = false;
volatile uint8_t s_error_code = 1;
volatile uint8_t s_pending_error = 0;
volatile status_led_mode_t s_mode_before_error = STATUS_LED_IDLE;
/* Tank display: set by status_led_show_tank, a new gen redraws it. */
volatile uint8_t s_tank_count = 1;
volatile uint8_t s_tank_nth = 0;
volatile uint32_t s_tank_gen = 0;
static constexpr uint32_t kHoldBlue = Color::rgb(40, 120, 255);
static constexpr uint32_t kHoldGreen = Color::rgb(30, 220, 70);
static constexpr uint32_t kHoldRed = Color::rgb(220, 40, 40);
static constexpr uint32_t kHoldAmber = Color::rgb(255, 140, 0);
volatile uint32_t s_hold_color_target = kHoldBlue;
/* Shown hold colour, blended toward the target each frame. */
uint32_t s_hold_color = kHoldBlue;
float s_hold_rgb[3] = {40.0f, 120.0f, 255.0f};
float s_hold_pct = 0.0f;
float s_ota_pct = 0.0f;
float s_bri = 0.70f;

/* Standby, the selected tank: green = ready to fill, blue = full, yellow =
 * ready and low, white = not known. Far apart in hue, so they stay distinct
 * behind the diffuser at standby level. Connect pulse = sky blue. */
static constexpr uint32_t kStandbyReady = Color::rgb(40, 220, 80);
static constexpr uint32_t kStandbyFull = Color::rgb(40, 110, 255);
static constexpr uint32_t kStandbyLow = Color::rgb(255, 190, 0);
static constexpr uint32_t kStandbyUnknown = Color::rgb(220, 225, 235);
static constexpr uint32_t kConnectPulse = Color::rgb(70, 150, 255);
/* Tanks 5-8 on the tank display (1-4 use the standby white). */
static constexpr uint32_t kTankSecond = Color::rgb(170, 60, 255);

static uint32_t standby_color(void)
{
    switch (s_tank_state) {
    case STATUS_LED_TANK_READY:
        return kStandbyReady;
    case STATUS_LED_TANK_FULL:
        return kStandbyFull;
    case STATUS_LED_TANK_LOW:
        return kStandbyLow;
    case STATUS_LED_TANK_UNKNOWN:
    default:
        return kStandbyUnknown;
    }
}

static float clamp01(float v)
{
    if (v < 0.0f) {
        return 0.0f;
    }
    if (v > 1.0f) {
        return 1.0f;
    }
    return v;
}

static float smoother01(float t)
{
    t = clamp01(t);
    return t * t * t * (t * (t * 6.0f - 15.0f) + 10.0f);
}

static float now_sec(void)
{
    return static_cast<float>(esp_timer_get_time()) * 1e-6f;
}

static uint32_t scale_bri(uint32_t c, float t)
{
    return Color::scale(c, clamp01(t) * s_bri);
}

/**
 * Button-hold feedback: a soft bloom growing out from the center. Empty, it
 * is the standby glow's lit center at the same level, so a press starts
 * without a jump; it then grows outward and brightens.
 */
class HoldBloom final : public pixelengine::Animation {
   public:
    HoldBloom(size_t led_count, const float *pct, const uint32_t *color)
        : pct_(pct), color_(color)
    {
        led_count_ = led_count;
        layout_ = Layout::Linear;
        buffer_.assign(led_count_, 0);
        center_ = (led_count_ > 0) ? (static_cast<float>(led_count_ - 1) * 0.5f) : 0.0f;
    }

    void update() override
    {
        if (led_count_ == 0 || pct_ == nullptr || color_ == nullptr) {
            return;
        }
        const uint32_t color = *color_;
        const float x = clamp01(*pct_ / 100.0f);
        /* Brightness eases out: the press is answered at once. */
        const float p = 1.0f - (1.0f - x) * (1.0f - x);
        /* The radius eases in and out, and the edge widens quickly to about
         * two LEDs, so each LED fades in over several frames instead of
         * popping on as the edge passes it. */
        const float r = x * x * (3.0f - 2.0f * x);
        const float max_r = (led_count_ > 1) ? (static_cast<float>(led_count_ - 1) * 0.5f) : 0.5f;
        /* Fully lit out to `inner`, then a soft edge `soft` wide. 0.55 matches
         * the standby glow's center (one LED, or two for an even count). */
        const float inner = 0.55f + r * max_r;
        const float soft = 0.45f + 2.0f * std::sqrt(x);
        const float level = 0.20f + 0.70f * p;  /* 0.20 = standby glow level */
        const float floor = 0.08f * p;          /* dim strip under a grown bloom */
        for (size_t i = 0; i < led_count_; ++i) {
            const float d = std::fabs(static_cast<float>(i) - center_);
            float t = (d <= inner) ? 1.0f : clamp01(1.0f - (d - inner) / soft);
            t = t * t * (3.0f - 2.0f * t); /* smoothstep */
            buffer_[i] = scale_bri(color, floor + (level - floor) * t);
        }
    }

   private:
    const float *pct_;
    const uint32_t *color_;
    float center_ = 0.0f;
};

/**
 * OTA: solid bar for the bytes received, plus a small soft wave running left
 * to right over the whole strip, so a slow stretch still looks alive.
 */
class UpdateProgress final : public pixelengine::Animation {
   public:
    UpdateProgress(size_t led_count, const float *pct, const uint32_t *color)
        : pct_(pct), color_(color)
    {
        led_count_ = led_count;
        layout_ = Layout::Linear;
        buffer_.assign(led_count_, 0);
        t0_ = now_sec();
    }

    void update() override
    {
        if (led_count_ == 0 || pct_ == nullptr || color_ == nullptr) {
            return;
        }
        constexpr float kSweepS = 1.6f;  /* one pass across the strip */
        constexpr float kHalfWidth = 1.6f; /* LEDs either side of the crest */
        const float n = static_cast<float>(led_count_);
        const float lit = clamp01(*pct_ / 100.0f) * n;
        /* Start and end off the strip, so the crest enters and leaves smoothly. */
        const float u = std::fmod(now_sec() - t0_, kSweepS) / kSweepS;
        const float crest = -kHalfWidth + u * (n + 2.0f * kHalfWidth);
        for (size_t i = 0; i < led_count_; ++i) {
            const float x = static_cast<float>(i);
            const float fill = clamp01(lit - x);
            const float d = std::fabs(x - crest);
            float wave = 0.0f;
            if (d < kHalfWidth) {
                const float t = 1.0f - d / kHalfWidth;
                wave = t * t * (3.0f - 2.0f * t);
            }
            /* Solid where received; the wave brightens that, and shows dimly
             * on the part still to come. */
            const float bri = fill > 0.001f ? 0.50f * fill + 0.45f * wave : 0.22f * wave;
            buffer_[i] = scale_bri(*color_, bri);
        }
    }

   private:
    const float *pct_;
    const uint32_t *color_;
    float t0_ = 0.0f;
};

/** Short red flashes for numbered error codes (same count pattern as the tank). */
class ErrorBlink final : public pixelengine::Animation {
   public:
    ErrorBlink(size_t led_count, uint8_t code)
        : code_(code < 1 ? 1 : (code > 9 ? 9 : code))
    {
        led_count_ = led_count;
        layout_ = Layout::Linear;
        buffer_.assign(led_count_, 0);
        t0_ = now_sec();
        stage_ = Stage::PauseBefore;
    }

    bool finished() const
    {
        return stage_ == Stage::Done;
    }

    void update() override
    {
        if (led_count_ == 0) {
            stage_ = Stage::Done;
            return;
        }
        const float now = now_sec();
        const float elapsed = now - t0_;
        bool on = false;

        switch (stage_) {
        case Stage::PauseBefore:
            if (elapsed >= 0.80f) {
                stage_ = Stage::BlinkOn;
                blink_i_ = 0;
                rep_ = 0;
                t0_ = now;
            }
            break;
        case Stage::BlinkOn:
            on = true;
            if (elapsed >= 0.16f) {
                stage_ = Stage::BlinkOff;
                t0_ = now;
            }
            break;
        case Stage::BlinkOff:
            if (elapsed >= 0.70f) {
                blink_i_++;
                if (blink_i_ >= code_) {
                    rep_++;
                    if (rep_ >= 2) {
                        stage_ = Stage::Done;
                    } else {
                        stage_ = Stage::GroupPause;
                        t0_ = now;
                    }
                } else {
                    stage_ = Stage::BlinkOn;
                    t0_ = now;
                }
            }
            break;
        case Stage::GroupPause:
            if (elapsed >= 1.40f) {
                blink_i_ = 0;
                stage_ = Stage::BlinkOn;
                t0_ = now;
            }
            break;
        case Stage::Done:
            break;
        }

        const uint32_t c = on ? scale_bri(Color::Red, 0.85f) : 0;
        for (size_t i = 0; i < led_count_; ++i) {
            buffer_[i] = c;
        }
    }

   private:
    enum class Stage { PauseBefore, BlinkOn, BlinkOff, GroupPause, Done };
    uint8_t code_;
    uint8_t blink_i_ = 0;
    uint8_t rep_ = 0;
    float t0_ = 0.0f;
    Stage stage_ = Stage::PauseBefore;
};

/**
 * Standby glow: a steady dim center. A short pulse shows only when something
 * happens (a tank packet, a phone command, a button); a phone connecting
 * gives a sky-blue one, blended from and back into the standby colour. A new
 * standby colour fades in over about half a second. No pulse on a timer.
 */
class CenterIdleGlow final : public pixelengine::Animation {
   public:
    explicit CenterIdleGlow(size_t led_count)
    {
        led_count_ = led_count;
        layout_ = Layout::Linear;
        buffer_.assign(led_count_, 0);
        center_ = (led_count_ > 0) ? (static_cast<float>(led_count_ - 1) * 0.5f) : 0.0f;
    }

    void update() override
    {
        if (led_count_ == 0) {
            return;
        }

        /* Arm one-shot connect pulse without leaving standby. */
        if (s_connect_pulse_req) {
            s_connect_pulse_req = false;
            connect_t0_ = now_sec();
            connect_active_ = true;
        }
        if (s_activity_pulse_req) {
            s_activity_pulse_req = false;
            activity_t0_ = now_sec();
            activity_active_ = true;
        }

        std::fill(buffer_.begin(), buffer_.end(), 0);

        constexpr float kFloor = 0.20f;
        /* The shown standby colour eases toward the tank's colour. */
        const uint32_t target = standby_color();
        const float goal[3] = {static_cast<float>(Color::r(target)),
                               static_cast<float>(Color::g(target)),
                               static_cast<float>(Color::b(target))};
        for (int c = 0; c < 3; ++c) {
            rgb_[c] = rgb_set_ ? rgb_[c] + (goal[c] - rgb_[c]) * 0.10f : goal[c];
            if (std::fabs(goal[c] - rgb_[c]) < 0.5f) {
                rgb_[c] = goal[c]; /* arrive, so the glow can settle */
            }
        }
        rgb_set_ = true;
        const uint32_t glow = mix(rgb_, kConnectPulse, 0.0f);

        if (connect_active_) {
            constexpr float kConnDur = 0.85f;
            const float u = (now_sec() - connect_t0_) / kConnDur;
            if (u >= 1.0f) {
                connect_active_ = false;
                /* Fall through to normal standby this frame. */
            } else {
                float pulse;
                if (u < 0.35f) {
                    pulse = smoother01(u / 0.35f);
                } else {
                    pulse = 1.0f - smoother01((u - 0.35f) / 0.65f);
                }
                /* Colour follows the pulse: standby colour at both ends. */
                paint_center(mix(rgb_, kConnectPulse, pulse), kFloor + 0.70f * pulse, pulse);
                return;
            }
        }

        constexpr float kPulse = 1.0f;
        constexpr float kPeak = 0.48f;

        float pulse = 0.0f;
        if (activity_active_) {
            const float u = (now_sec() - activity_t0_) / kPulse;
            if (u >= 1.0f) {
                activity_active_ = false;
            } else if (u < 0.35f) {
                pulse = smoother01(u / 0.35f);
            } else {
                pulse = 1.0f - smoother01((u - 0.35f) / 0.65f);
            }
        }
        const float level = kFloor + (kPeak - kFloor) * pulse;
        paint_center(glow, level, pulse);
    }

    /** Steady glow in the tank's colour, no pulse running or asked for. */
    bool settled() const override
    {
        if (!rgb_set_ || connect_active_ || activity_active_ || s_connect_pulse_req ||
            s_activity_pulse_req) {
            return false;
        }
        const uint32_t target = standby_color();
        return rgb_[0] == Color::r(target) && rgb_[1] == Color::g(target) &&
               rgb_[2] == Color::b(target);
    }

   private:
    /** [from] blended toward [to] by [t] (0..1). */
    static uint32_t mix(const float from[3], uint32_t to, float t)
    {
        const float r = from[0] + (static_cast<float>(Color::r(to)) - from[0]) * t;
        const float g = from[1] + (static_cast<float>(Color::g(to)) - from[1]) * t;
        const float b = from[2] + (static_cast<float>(Color::b(to)) - from[2]) * t;
        return Color::rgb(static_cast<uint8_t>(r + 0.5f), static_cast<uint8_t>(g + 0.5f),
                          static_cast<uint8_t>(b + 0.5f));
    }

    float rgb_[3] = {0.0f, 0.0f, 0.0f};
    bool rgb_set_ = false;
    void paint_center(uint32_t color, float bri, float pulse)
    {
        for (size_t i = 0; i < led_count_; ++i) {
            const float d = std::fabs(static_cast<float>(i) - center_);
            float weight = 0.0f;
            if (d < 0.55f) {
                weight = 1.0f;
            } else if (d < 1.55f) {
                /* ±1 only during the bright pulse (standby / connect). */
                weight = 0.75f * pulse;
            } else if (d < 2.55f) {
                weight = 0.45f * pulse * pulse;
            }
            if (weight > 0.001f) {
                buffer_[i] = scale_bri(color, bri * weight);
            }
        }
    }

    float center_ = 0.0f;
    float connect_t0_ = 0.0f;
    bool connect_active_ = false;
    float activity_t0_ = 0.0f;
    bool activity_active_ = false;
};

/**
 * Selected tank, readable through a diffuser: the strip is split into zones,
 * one per tank of the group (tanks 1-4 white, tanks 5-8 violet, each group
 * divided by how many tanks it has). The selected zone pulses once per its
 * place in the group, then stays lit a moment; the other zones glow faintly.
 */
class TankSelect final : public pixelengine::Animation {
   public:
    TankSelect(size_t led_count, uint8_t zones, uint8_t zone, uint32_t color)
        : zones_(zones < 1 ? 1 : zones), zone_(zone), color_(color)
    {
        led_count_ = led_count;
        layout_ = Layout::Linear;
        buffer_.assign(led_count_, 0);
        t0_ = now_sec();
    }

    bool finished() const
    {
        return now_sec() - t0_ >= pulses() * TANK_PULSE_S + TANK_HOLD_S;
    }

    void update() override
    {
        if (led_count_ == 0) {
            return;
        }
        const float t = now_sec() - t0_;
        const float pulse_end = pulses() * TANK_PULSE_S;
        float lit;
        if (t < pulse_end) {
            /* Quick rise, short hold, fall, dark: easy to count. */
            const float u = std::fmod(t, TANK_PULSE_S);
            if (u < 0.06f) {
                lit = smoother01(u / 0.06f);
            } else if (u < 0.18f) {
                lit = 1.0f;
            } else {
                lit = 1.0f - smoother01((u - 0.18f) / 0.10f);
            }
        } else {
            lit = 0.65f * smoother01((t - pulse_end) / 0.15f);
        }
        const float n = static_cast<float>(led_count_);
        const float w = n / static_cast<float>(zones_); /* LEDs per zone */
        for (size_t i = 0; i < led_count_; ++i) {
            const float x0 = static_cast<float>(i);
            const int z = static_cast<int>((x0 + 0.5f) / w);
            /* An LED a zone boundary falls on stays dark: the divider. */
            bool gap = false;
            for (int k = 1; k < zones_; ++k) {
                const float edge = static_cast<float>(k) * w;
                if (edge > x0 && edge < x0 + 1.0f) {
                    gap = true;
                }
            }
            float bri = 0.0f;
            if (!gap) {
                bri = (z == zone_) ? 0.05f + 0.85f * lit : 0.05f;
            }
            buffer_[i] = scale_bri(color_, bri);
        }
    }

   private:
    int pulses() const { return zone_ + 1; }

    int zones_;
    int zone_;
    uint32_t color_;
    float t0_ = 0.0f;
};

/** Traveling soft wave — pump-on (punchy blue). */
class SoftWave final : public pixelengine::Animation {
   public:
    SoftWave(size_t led_count, uint32_t color, float wavelength, float speed_hz, float floor,
             float contrast)
        : color_(color), wavelength_(wavelength), speed_hz_(speed_hz), floor_(floor),
          contrast_(contrast)
    {
        led_count_ = led_count;
        layout_ = Layout::Linear;
        buffer_.assign(led_count_, 0);
        t0_ = now_sec();
    }

    void update() override
    {
        if (led_count_ == 0) {
            return;
        }
        constexpr float kTwoPi = 6.28318530718f;
        const float phase = (now_sec() - t0_) * speed_hz_ * kTwoPi;
        const float wl = (wavelength_ < 1.0f) ? 1.0f : wavelength_;
        for (size_t i = 0; i < led_count_; ++i) {
            const float x = (kTwoPi * static_cast<float>(i) / wl) - phase;
            float s = 0.5f + 0.5f * std::sinf(x);
            if (contrast_ > 1.01f) {
                s = std::pow(s, contrast_);
            }
            const float bri = floor_ + (1.0f - floor_) * s;
            buffer_[i] = scale_bri(color_, bri * 0.55f);
        }
    }

   private:
    uint32_t color_;
    float wavelength_;
    float speed_hz_;
    float floor_;
    float contrast_;
    float t0_ = 0.0f;
};

/** Soft comet bouncing left↔right on a dark strip — phone and tank pairing (blue). */
class PingPong final : public pixelengine::Animation {
   public:
    PingPong(size_t led_count, uint32_t color = Color::rgb(40, 120, 255),
             float period_s = 1.6f)
        : color_(color), period_s_(period_s)
    {
        led_count_ = led_count;
        layout_ = Layout::Linear;
        buffer_.assign(led_count_, 0);
        t0_ = now_sec();
        trail_ = std::max<size_t>(3, led_count_ / 3);
    }

    void update() override
    {
        if (led_count_ == 0) {
            return;
        }
        std::fill(buffer_.begin(), buffer_.end(), 0);
        const float span = static_cast<float>(led_count_ > 1 ? led_count_ - 1 : 1);
        const float u = std::fmod(now_sec() - t0_, period_s_) / period_s_;
        const float tri = (u < 0.5f) ? (u * 2.0f) : (2.0f - u * 2.0f);
        const float pos = smoother01(tri) * span;

        for (size_t i = 0; i < led_count_; ++i) {
            const float dist = std::fabs(static_cast<float>(i) - pos);
            float bri = 0.0f;
            if (dist < static_cast<float>(trail_)) {
                const float t = 1.0f - dist / static_cast<float>(trail_);
                bri = t * t;
            }
            buffer_[i] = bri > 0.001f ? scale_bri(color_, bri) : 0;
        }
    }

   private:
    uint32_t color_;
    float period_s_;
    float t0_ = 0.0f;
    size_t trail_ = 3;
};

/**
 * Boot: left→right fill → fade → pure green success → fade → standby.
 */
class BootLoading final : public pixelengine::Animation {
   public:
    explicit BootLoading(size_t led_count)
    {
        led_count_ = led_count;
        layout_ = Layout::Linear;
        buffer_.assign(led_count_, 0);
        is_static_ = false;
        t0_ = now_sec();
    }

    bool finished() const { return stage_ == Stage::Done; }

    void update() override
    {
        if (led_count_ == 0) {
            return;
        }
        const float now = now_sec();
        if (s_pending_error != 0 && (stage_ == Stage::Success || stage_ == Stage::SuccessFade)) {
            stage_ = Stage::Done; /* error arrived during the green: cut it */
        }
        float fill = 0.0f;
        float fade = 1.0f;
        uint32_t color = Color::rgb(170, 175, 195);
        float bri_scale = 0.38f;

        switch (stage_) {
        case Stage::Fill: {
            const float t = now - t0_;
            const float u = smoother01(std::min(1.0f, t / 1.35f));
            fill = u * static_cast<float>(led_count_);
            if (t >= 1.35f) {
                stage_ = Stage::Hold;
                t0_ = now;
                fill = static_cast<float>(led_count_);
            }
            break;
        }
        case Stage::Hold:
            fill = static_cast<float>(led_count_);
            if (now - t0_ >= 0.18f) {
                stage_ = Stage::FadeOut;
                t0_ = now;
            }
            break;
        case Stage::FadeOut: {
            fill = static_cast<float>(led_count_);
            fade = 1.0f - smoother01(std::min(1.0f, (now - t0_) / 0.4f));
            if (now - t0_ >= 0.4f) {
                /* An error found during boot is shown next: no green first. */
                stage_ = s_pending_error != 0 ? Stage::Done : Stage::Success;
                t0_ = now;
                fade = 0.0f;
            }
            break;
        }
        case Stage::Success: {
            color = Color::Green;
            bri_scale = 0.65f;
            fill = static_cast<float>(led_count_);
            const float t = now - t0_;
            const float pulse = smoother01(std::min(1.0f, t / 0.18f));
            fade = (t < 0.35f) ? pulse : 1.0f;
            if (t >= 0.55f) {
                stage_ = Stage::SuccessFade;
                t0_ = now;
            }
            break;
        }
        case Stage::SuccessFade: {
            color = Color::Green;
            bri_scale = 0.65f;
            fill = static_cast<float>(led_count_);
            fade = 1.0f - smoother01(std::min(1.0f, (now - t0_) / 0.35f));
            if (now - t0_ >= 0.35f) {
                stage_ = Stage::Done;
                fade = 0.0f;
            }
            break;
        }
        case Stage::Done:
            fill = 0.0f;
            fade = 0.0f;
            break;
        }

        for (size_t i = 0; i < led_count_; ++i) {
            float cell = fill - static_cast<float>(i);
            cell = clamp01(cell);
            buffer_[i] = scale_bri(color, cell * fade * bri_scale);
        }
    }

   private:
    enum class Stage { Fill, Hold, FadeOut, Success, SuccessFade, Done };
    float t0_ = 0.0f;
    Stage stage_ = Stage::Fill;
};

/** Unpaired: slow amber whole-strip breathe with floor. */
class SoftBreathe final : public pixelengine::Animation {
   public:
    SoftBreathe(size_t led_count, uint32_t color, float period_s, float floor)
        : color_(color), period_s_(period_s), floor_(floor)
    {
        led_count_ = led_count;
        layout_ = Layout::Linear;
        buffer_.assign(led_count_, 0);
        t0_ = now_sec();
    }

    void update() override
    {
        if (led_count_ == 0) {
            return;
        }
        constexpr float kTwoPi = 6.28318530718f;
        const float phase = ((now_sec() - t0_) / period_s_) * kTwoPi;
        const float raw = 0.5f + 0.5f * std::sinf(phase - 1.57079632679f);
        const float bri = floor_ + (1.0f - floor_) * smoother01(raw);
        for (size_t i = 0; i < led_count_; ++i) {
            buffer_[i] = scale_bri(color_, bri * 0.45f);
        }
    }

   private:
    uint32_t color_;
    float period_s_;
    float floor_;
    float t0_ = 0.0f;
};

BootLoading *s_boot = nullptr;
ErrorBlink *s_error = nullptr;
TankSelect *s_tank = nullptr;
bool s_boot_hold = true;
status_led_mode_t s_applied = static_cast<status_led_mode_t>(-1);
static uint32_t s_ota_color = Color::rgb(0, 200, 220);

void apply_mode(status_led_mode_t mode)
{
    constexpr size_t kN = CONFIG_PUMP_NEOPIXEL_COUNT;
    if (mode != STATUS_LED_BOOT) {
        s_boot = nullptr;
    }

    /* Pump start/stop: brief blank — skip when leaving hold so the expand
     * eases into the next mode instead of flashing off. */
    const bool from_hold = (s_applied == STATUS_LED_HOLD_PROGRESS);
    const bool pump_edge =
        (mode == STATUS_LED_PUMP_ON) || (s_applied == STATUS_LED_PUMP_ON);
    if (pump_edge && !from_hold && mode != STATUS_LED_UPDATE_OK &&
        mode != STATUS_LED_UPDATE_ERR) {
        s_px.blank();
    }

    switch (mode) {
    case STATUS_LED_BOOT: {
        auto boot = std::make_unique<BootLoading>(kN);
        s_boot = boot.get();
        s_px.addAnimation(std::move(boot));
        break;
    }
    case STATUS_LED_UNPAIRED:
        s_px.addAnimation(std::make_unique<SoftBreathe>(kN, Color::Amber, 2.4f, 0.25f));
        break;
    case STATUS_LED_PAIRING:
        s_px.addAnimation(std::make_unique<PingPong>(kN, Color::rgb(40, 120, 255)));
        break;
    case STATUS_LED_TANK_PAIRING:
        s_px.addAnimation(std::make_unique<PingPong>(kN, Color::rgb(40, 120, 255)));
        break;
    case STATUS_LED_IDLE:
        s_px.addAnimation(std::make_unique<CenterIdleGlow>(kN));
        break;
    case STATUS_LED_PUMP_ON:
        s_px.addAnimation(std::make_unique<SoftWave>(kN, Color::Blue, 9.5f, 0.42f, 0.05f, 2.2f));
        break;
    case STATUS_LED_HOLD_PROGRESS:
        /* A fresh press from standby starts in the standby colour (the bloom's
         * empty frame then matches the glow) and blends to the hold colour.
         * A bloom still fading from the last press keeps its colour. */
        if (s_hold_pct < 1.0f) {
            const uint32_t from = (s_applied == STATUS_LED_IDLE ||
                                   s_applied == STATUS_LED_TANK_SELECT)
                                      ? standby_color()
                                      : s_hold_color_target;
            s_hold_rgb[0] = Color::r(from);
            s_hold_rgb[1] = Color::g(from);
            s_hold_rgb[2] = Color::b(from);
            s_hold_color = from;
        }
        /* Immediate, not the 1 s crossfade: the bloom must start on the press. */
        s_px.setAnimationImmediate(std::make_unique<HoldBloom>(kN, &s_hold_pct, &s_hold_color));
        break;
    case STATUS_LED_UPDATING:
        s_px.addAnimation(std::make_unique<UpdateProgress>(kN, &s_ota_pct, &s_ota_color));
        break;
    case STATUS_LED_UPDATE_OK:
        s_px.setAnimationImmediate(std::make_unique<pixelengine::SolidColor>(
            kN, Color::scale(Color::Green, std::max(0.35f, s_bri))));
        break;
    case STATUS_LED_UPDATE_ERR:
        s_px.setAnimationImmediate(std::make_unique<pixelengine::SolidColor>(
            kN, Color::scale(Color::Red, std::max(0.35f, s_bri))));
        break;
    case STATUS_LED_TANK_SELECT: {
        /* Tanks 1-4 white, 5-8 violet; each group split by its own size. */
        const uint8_t count = s_tank_count;
        const uint8_t nth = s_tank_nth < count ? s_tank_nth : 0;
        const bool second = nth >= 4;
        const uint8_t zones = second ? count - 4 : std::min<uint8_t>(count, 4);
        /* Immediate: no crossfade blurring the first pulse. */
        auto tank = std::make_unique<TankSelect>(kN, zones, nth % 4,
                                                 second ? kTankSecond : kStandbyUnknown);
        s_tank = tank.get();
        s_px.setAnimationImmediate(std::move(tank));
        break;
    }
    case STATUS_LED_ERROR: {
        auto err = std::make_unique<ErrorBlink>(kN, s_error_code);
        s_error = err.get();
        s_px.addAnimation(std::move(err));
        break;
    }
    default:
        s_px.addAnimation(std::make_unique<CenterIdleGlow>(kN));
        break;
    }
    s_applied = mode;
}

void anim_task(void *arg)
{
    (void)arg;
    status_led_mode_t last = static_cast<status_led_mode_t>(-1);
    uint32_t tank_gen = 0;
    bool boot_started = false;
    /* Fixed frame period: a plain delay after the work drifted, and the
     * engine's own frame gate then dropped every other frame now and then. */
    TickType_t wake = xTaskGetTickCount();
    while (true) {
        s_bri = static_cast<float>(s_brightness_pct) / 100.0f;

        if (s_boot_hold) {
            if (!boot_started) {
                apply_mode(STATUS_LED_BOOT);
                last = STATUS_LED_BOOT;
                boot_started = true;
            }
            if (s_boot && s_boot->finished()) {
                s_boot_hold = false;
                s_boot = nullptr;
                last = static_cast<status_led_mode_t>(-1);
                if (s_pending_error != 0) {
                    s_error_code = s_pending_error;
                    s_pending_error = 0;
                    s_mode_before_error = (s_mode == STATUS_LED_BOOT) ? STATUS_LED_IDLE : s_mode;
                    s_mode = STATUS_LED_ERROR;
                } else if (s_mode == STATUS_LED_BOOT) {
                    s_mode = STATUS_LED_IDLE;
                }
            }
        } else {
            const status_led_mode_t mode = s_mode;
            if (mode != last || (mode == STATUS_LED_TANK_SELECT && tank_gen != s_tank_gen)) {
                s_error = nullptr;
                s_tank = nullptr;
                tank_gen = s_tank_gen;
                apply_mode(mode);
                last = mode;
            }
            if (s_mode == STATUS_LED_TANK_SELECT && s_tank && s_tank->finished()) {
                s_tank = nullptr;
                s_mode = STATUS_LED_IDLE;
            }
            if (mode == STATUS_LED_ERROR && s_error && s_error->finished()) {
                s_error = nullptr;
                s_mode = s_mode_before_error;
                last = static_cast<status_led_mode_t>(-1);
            }
        }

        /* Grow with the button, timed here so every frame moves the same
         * amount; after release shrink back slowly while the next animation
         * fades in, so the bloom never snaps or freezes. */
        const bool holding = (s_mode == STATUS_LED_HOLD_PROGRESS);
        float hold_goal = 0.0f;
        if (holding) {
            const uint32_t fill_ms = s_fill_ms;
            const uint32_t since = static_cast<uint32_t>(esp_timer_get_time() / 1000) - s_fill_t0_ms;
            hold_goal = since >= fill_ms ? 100.0f
                                         : 100.0f * static_cast<float>(since) /
                                               static_cast<float>(fill_ms);
        }
        if (holding) {
            s_hold_pct += (hold_goal - s_hold_pct) * 0.35f;
        } else {
            /* Shrink at a steady pace (full to empty in HOLD_SHRINK_MS): an
             * exponential fall sweeps the first LEDs off in a few frames. */
            s_hold_pct = std::max(0.0f, s_hold_pct - 100.0f * FRAME_MS / HOLD_SHRINK_MS);
        }
        s_ota_pct += (static_cast<float>(s_ota_pct_target) - s_ota_pct) * 0.22f;

        const uint32_t hold_target = s_hold_color_target;
        const float goal_rgb[3] = {static_cast<float>(Color::r(hold_target)),
                                   static_cast<float>(Color::g(hold_target)),
                                   static_cast<float>(Color::b(hold_target))};
        for (int c = 0; c < 3; ++c) {
            s_hold_rgb[c] += (goal_rgb[c] - s_hold_rgb[c]) * 0.25f; /* ~150 ms */
        }
        s_hold_color = Color::rgb(static_cast<uint8_t>(s_hold_rgb[0] + 0.5f),
                                  static_cast<uint8_t>(s_hold_rgb[1] + 0.5f),
                                  static_cast<uint8_t>(s_hold_rgb[2] + 0.5f));

        s_px.update();
        /* Nothing moving (steady standby glow, a solid colour): sleep until a
         * setter wakes the task or the keep-alive is due. */
        if (!s_boot_hold && s_mode == last && s_hold_pct <= 0.0f && s_px.idle()) {
            const uint32_t ms = s_px.idleWaitMs();
            ulTaskNotifyTake(pdTRUE, ms == UINT32_MAX ? portMAX_DELAY : pdMS_TO_TICKS(ms));
            wake = xTaskGetTickCount();
            continue;
        }
        vTaskDelayUntil(&wake, pdMS_TO_TICKS(FRAME_MS));
    }
}

}  // namespace

extern "C" esp_err_t status_led_init(void)
{
    if (!s_px.begin(CONFIG_PUMP_NEOPIXEL_COUNT, CONFIG_PUMP_NEOPIXEL_GPIO, Layout::Linear)) {
        ESP_LOGE(TAG, "PixelEngine begin failed");
        return ESP_FAIL;
    }
    /* The task paces the frames; the engine's gate only has to let them all
     * through (its ms clock can read a 20 ms period as 19). */
    s_px.setFps(2000.0f / FRAME_MS);
    s_px.setKeepAliveMs(KEEP_ALIVE_MS);

    if (xTaskCreate(anim_task, "status_led", 6144, nullptr, 4, &s_task) != pdPASS) {
        return ESP_ERR_NO_MEM;
    }

    ESP_LOGI(TAG, "PixelEngine GPIO %d count=%d (linear)", CONFIG_PUMP_NEOPIXEL_GPIO,
             CONFIG_PUMP_NEOPIXEL_COUNT);
    status_led_set_mode(STATUS_LED_BOOT);
    return ESP_OK;
}

extern "C" void status_led_set_mode(status_led_mode_t mode)
{
    s_mode = mode;
    if (mode == STATUS_LED_UPDATING) {
        s_ota_pct_target = 0;
        s_ota_pct = 0.0f;
    }
    wake_task();
}

extern "C" void status_led_hold_fill(uint32_t duration_ms)
{
    s_fill_ms = duration_ms < 1 ? 1 : duration_ms;
    s_fill_t0_ms = static_cast<uint32_t>(esp_timer_get_time() / 1000);
    wake_task();
}

extern "C" void status_led_set_hold_color(status_led_hold_color_t color)
{
    switch (color) {
    case STATUS_LED_HOLD_GREEN:
        s_hold_color_target = kHoldGreen;
        break;
    case STATUS_LED_HOLD_RED:
        s_hold_color_target = kHoldRed;
        break;
    case STATUS_LED_HOLD_AMBER:
        s_hold_color_target = kHoldAmber;
        break;
    case STATUS_LED_HOLD_BLUE:
    default:
        s_hold_color_target = kHoldBlue;
        break;
    }
    wake_task();
}

extern "C" void status_led_set_update_progress(uint8_t percent)
{
    s_ota_pct_target = percent > 100 ? 100 : percent;
    wake_task();
}

extern "C" void status_led_set_brightness(uint8_t percent)
{
    if (percent < 1) {
        percent = 1;
    }
    if (percent > 100) {
        percent = 100;
    }
    s_brightness_pct = percent;
    wake_task();
}

extern "C" uint8_t status_led_get_brightness(void)
{
    return s_brightness_pct;
}

extern "C" status_led_mode_t status_led_get_mode(void)
{
    return s_mode;
}

extern "C" void status_led_set_tank_state(status_led_tank_t state)
{
    s_tank_state = state;
    wake_task();
}

extern "C" void status_led_notify_ble_connect(void)
{
    s_connect_pulse_req = true;
    wake_task();
}

extern "C" void status_led_notify_activity(void)
{
    s_activity_pulse_req = true;
    wake_task();
}

extern "C" void status_led_show_tank(uint8_t count, uint8_t nth)
{
    const status_led_mode_t cur = s_mode;
    if (s_boot_hold || (cur != STATUS_LED_IDLE && cur != STATUS_LED_HOLD_PROGRESS &&
                        cur != STATUS_LED_TANK_SELECT)) {
        return;
    }
    s_tank_count = count;
    s_tank_nth = nth;
    s_tank_gen = s_tank_gen + 1;
    s_mode = STATUS_LED_TANK_SELECT;
    wake_task();
}

extern "C" void status_led_show_error(uint8_t code)
{
    if (code == 0) {
        code = 1;
    }
    if (code > 9) {
        code = 9;
    }
    if (s_boot_hold) {
        s_pending_error = code;
        wake_task();
        return;
    }
    const status_led_mode_t cur = s_mode;
    if (cur != STATUS_LED_ERROR && cur != STATUS_LED_UPDATING &&
        cur != STATUS_LED_HOLD_PROGRESS) {
        s_mode_before_error = cur;
    } else if (cur != STATUS_LED_ERROR) {
        s_mode_before_error = STATUS_LED_IDLE;
    }
    s_error_code = code;
    s_mode = STATUS_LED_ERROR;
    wake_task();
}

#endif /* CONFIG_PUMP_ENABLE_NEOPIXEL */
