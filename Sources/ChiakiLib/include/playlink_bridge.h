// PlayLink: small C API over chiaki-lib so Swift doesn't have to deal with
// chiaki's large structs, fixed-size char arrays and anonymous unions.
#ifndef PLAYLINK_BRIDGE_H
#define PLAYLINK_BRIDGE_H

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

typedef void (*PLLogCb)(int level, const char *msg, void *user);

// ---------- Pairing (registration) ----------

typedef struct {
	int target;
	char nickname[32];
	uint8_t mac[6];
	uint8_t regist_key[16];
	uint8_t rp_key[16];
	uint32_t rp_key_type;
} PLRegisteredHost;

enum {
	PL_REGIST_SUCCESS = 0,
	PL_REGIST_FAILED = 1,
	PL_REGIST_CANCELED = 2,
};

/// host is only valid for the duration of the callback.
typedef void (*PLRegistCb)(int result, const PLRegisteredHost *host, void *user);

typedef struct PLRegist PLRegist;

/// Starts pairing with the console at `host` using the 8-digit PIN shown on the TV.
/// `account_id` is the 8-byte PSN account ID. Returns NULL on failure.
PLRegist *pl_regist_start(const char *host, bool ps5, const uint8_t *account_id, uint32_t pin,
		PLLogCb log_cb, PLRegistCb cb, void *user);

/// Stops (if still running) and frees. Must not be called from inside the callback.
void pl_regist_free(PLRegist *regist);

// ---------- Streaming session ----------

typedef struct {
	const char *host;
	bool ps5;
	const uint8_t *regist_key; // 16 bytes
	const uint8_t *morning;    // 16 bytes (rp_key from pairing)
	const uint8_t *account_id; // 8 bytes
	int resolution_preset;     // 1=360p 2=540p 3=720p 4=1080p
	int fps;                   // 30 or 60
	uint32_t bitrate;          // kbps, 0 = preset default
	int codec;                 // 0=H.264 1=HEVC 2=HEVC HDR
	bool dualsense;            // advertise a DualSense (adaptive triggers, haptics)
	double packet_loss_max;    // 0 = default (0.05)
} PLSessionConfig;

/// Raw chiaki event type values are passed through (see ChiakiEventType).
/// QUIT: code = quit reason, text = reason string. RUMBLE: a = left, b = right.
/// LOGIN_PIN_REQUEST: code = 1 if the previous PIN was wrong. NICKNAME_RECEIVED: text = name.
typedef void (*PLEventCb)(int type, int code, const char *text, uint8_t a, uint8_t b, void *user);
/// Annex-B H.264/HEVC access unit. Return false if it could not be decoded (requests a new keyframe).
typedef bool (*PLVideoCb)(uint8_t *buf, size_t size, int32_t frames_lost, bool recovered, void *user);
typedef void (*PLAudioHeaderCb)(uint32_t channels, uint32_t rate, uint32_t frame_size, void *user);
/// One Opus packet.
typedef void (*PLAudioFrameCb)(uint8_t *buf, size_t size, void *user);
/// Raw DualSense haptics audio: interleaved stereo int16 samples.
typedef void (*PLHapticsCb)(const int16_t *samples, size_t frames, void *user);

enum {
	PL_DATA_TRIGGER_EFFECTS = 0, // 22 bytes: type_left, type_right, left[10], right[10]
	PL_DATA_LED_COLOR = 1,       // 3 bytes: r, g, b
	PL_DATA_PLAYER_INDEX = 2,    // 1 byte
	PL_DATA_MOTION_RESET = 3,    // 0 bytes
};
/// DualSense-related data from the console (see PL_DATA_*).
typedef void (*PLDataCb)(int kind, const uint8_t *data, size_t size, void *user);

typedef struct PLSession PLSession;

PLSession *pl_session_create(const PLSessionConfig *config,
		PLLogCb log_cb, PLEventCb event_cb, PLVideoCb video_cb,
		PLAudioHeaderCb audio_header_cb, PLAudioFrameCb audio_frame_cb,
		PLHapticsCb haptics_cb, PLDataCb data_cb,
		void *user, char *err_out, size_t err_out_size);
int pl_session_start(PLSession *session);
/// Asks the session to stop. Returns immediately.
void pl_session_stop(PLSession *session);
/// Stops, waits for the session thread and frees. Must not be called from a session callback.
void pl_session_free(PLSession *session);

void pl_session_set_controller(PLSession *session, uint32_t buttons, uint8_t l2, uint8_t r2,
		int16_t left_x, int16_t left_y, int16_t right_x, int16_t right_y);
void pl_session_set_login_pin(PLSession *session, const char *pin);
void pl_session_request_idr(PLSession *session);

/// Touchpad (x 0-1919, y 0-941). Returns a touch id (or -1).
int pl_session_touch_begin(PLSession *session, uint16_t x, uint16_t y);
void pl_session_touch_move(PLSession *session, int touch_id, uint16_t x, uint16_t y);
void pl_session_touch_end(PLSession *session, int touch_id);

/// Motion: gyro in rad/s, acceleration in g. Pass enabled=false to send neutral motion.
void pl_session_set_motion(PLSession *session, bool enabled, float gx, float gy, float gz, float ax, float ay, float az);

/// Puts the console into rest mode.
int pl_session_goto_bed(PLSession *session);

// ---------- Misc ----------

/// Sends a wake-up packet to a console in rest mode. Returns a ChiakiErrorCode (0 = success).
int pl_wakeup(const char *host, const uint8_t *regist_key, bool ps5);

const char *pl_error_string(int err);

#ifdef __cplusplus
}
#endif

#endif // PLAYLINK_BRIDGE_H
