// SPDX-License-Identifier: LicenseRef-AGPL-3.0-only-OpenSSL
// PlayLink: implementation of the small C API in playlink_bridge.h.

#include <netinet/in.h>
#include <arpa/inet.h>

#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#include <chiaki/common.h>
#include <chiaki/log.h>
#include <chiaki/regist.h>
#include <chiaki/session.h>
#include <chiaki/discovery.h>
#include <chiaki/controller.h>
#include <chiaki/orientation.h>
#include <chiaki/time.h>
#include <pthread.h>

#include "../include/playlink_bridge.h"

// ---------- Logging ----------

typedef struct {
	PLLogCb cb;
	void *user;
} PLLogTarget;

static void log_forward(ChiakiLogLevel level, const char *msg, void *user)
{
	PLLogTarget *target = user;
	if(target && target->cb)
		target->cb((int)level, msg, target->user);
}

// ---------- Pairing ----------

struct PLRegist {
	ChiakiLog log;
	PLLogTarget log_target;
	ChiakiRegist regist;
	PLRegistCb cb;
	void *user;
	char host[256];
};

static void regist_cb(ChiakiRegistEvent *event, void *user)
{
	PLRegist *r = user;
	if(!r->cb)
		return;
	switch(event->type)
	{
		case CHIAKI_REGIST_EVENT_TYPE_FINISHED_SUCCESS:
		{
			PLRegisteredHost host;
			memset(&host, 0, sizeof(host));
			ChiakiRegisteredHost *h = event->registered_host;
			host.target = (int)h->target;
			memcpy(host.nickname, h->server_nickname, sizeof(host.nickname) - 1);
			memcpy(host.mac, h->server_mac, sizeof(host.mac));
			memcpy(host.regist_key, h->rp_regist_key, sizeof(host.regist_key));
			memcpy(host.rp_key, h->rp_key, sizeof(host.rp_key));
			host.rp_key_type = h->rp_key_type;
			r->cb(PL_REGIST_SUCCESS, &host, r->user);
			break;
		}
		case CHIAKI_REGIST_EVENT_TYPE_FINISHED_CANCELED:
			r->cb(PL_REGIST_CANCELED, NULL, r->user);
			break;
		default:
			r->cb(PL_REGIST_FAILED, NULL, r->user);
			break;
	}
}

PLRegist *pl_regist_start(const char *host, bool ps5, const uint8_t *account_id, uint32_t pin,
		PLLogCb log_cb, PLRegistCb cb, void *user)
{
	if(!host || !account_id)
		return NULL;
	PLRegist *r = calloc(1, sizeof(PLRegist));
	if(!r)
		return NULL;
	r->cb = cb;
	r->user = user;
	r->log_target.cb = log_cb;
	r->log_target.user = user;
	snprintf(r->host, sizeof(r->host), "%s", host);
	chiaki_log_init(&r->log, CHIAKI_LOG_ALL & ~CHIAKI_LOG_VERBOSE, log_forward, &r->log_target);

	ChiakiRegistInfo info;
	memset(&info, 0, sizeof(info));
	info.target = ps5 ? CHIAKI_TARGET_PS5_1 : CHIAKI_TARGET_PS4_10;
	info.host = r->host;
	info.broadcast = false;
	info.psn_online_id = NULL;
	memcpy(info.psn_account_id, account_id, CHIAKI_PSN_ACCOUNT_ID_SIZE);
	info.pin = pin;
	info.console_pin = 0;
	info.holepunch_info = NULL;
	info.rudp = NULL;

	ChiakiErrorCode err = chiaki_regist_start(&r->regist, &r->log, &info, regist_cb, r);
	if(err != CHIAKI_ERR_SUCCESS)
	{
		CHIAKI_LOGE(&r->log, "chiaki_regist_start failed: %s", chiaki_error_string(err));
		free(r);
		return NULL;
	}
	return r;
}

void pl_regist_free(PLRegist *r)
{
	if(!r)
		return;
	chiaki_regist_stop(&r->regist);
	chiaki_regist_fini(&r->regist);
	free(r);
}

// ---------- Streaming session ----------

struct PLSession {
	ChiakiLog log;
	PLLogTarget log_target;
	ChiakiSession session;
	bool session_inited;
	bool started;
	char host[256];
	PLEventCb event_cb;
	PLVideoCb video_cb;
	PLAudioHeaderCb audio_header_cb;
	PLAudioFrameCb audio_frame_cb;
	PLHapticsCb haptics_cb;
	PLDataCb data_cb;
	void *user;
	pthread_mutex_t controller_mutex;
	ChiakiControllerState controller;
	ChiakiOrientationTracker orient_tracker;
	ChiakiAccelNewZero accel_zero;
	bool motion_enabled;
};

static void send_controller_locked(PLSession *s)
{
	if(s->started)
		chiaki_session_set_controller_state(&s->session, &s->controller);
}

static void session_event_cb(ChiakiEvent *event, void *user)
{
	PLSession *s = user;
	if(!s->event_cb)
		return;
	switch(event->type)
	{
		case CHIAKI_EVENT_QUIT:
			s->event_cb((int)event->type, (int)event->quit.reason,
					event->quit.reason_str ? event->quit.reason_str : chiaki_quit_reason_string(event->quit.reason),
					0, 0, s->user);
			break;
		case CHIAKI_EVENT_RUMBLE:
			s->event_cb((int)event->type, 0, NULL, event->rumble.left, event->rumble.right, s->user);
			break;
		case CHIAKI_EVENT_LOGIN_PIN_REQUEST:
			s->event_cb((int)event->type, event->login_pin_request.pin_incorrect ? 1 : 0, NULL, 0, 0, s->user);
			break;
		case CHIAKI_EVENT_TRIGGER_EFFECTS:
		{
			if(!s->data_cb)
				break;
			uint8_t data[22];
			data[0] = event->trigger_effects.type_left;
			data[1] = event->trigger_effects.type_right;
			memcpy(data + 2, event->trigger_effects.left, 10);
			memcpy(data + 12, event->trigger_effects.right, 10);
			s->data_cb(PL_DATA_TRIGGER_EFFECTS, data, sizeof(data), s->user);
			break;
		}
		case CHIAKI_EVENT_LED_COLOR:
			if(s->data_cb)
				s->data_cb(PL_DATA_LED_COLOR, event->led_state, 3, s->user);
			break;
		case CHIAKI_EVENT_PLAYER_INDEX:
			if(s->data_cb)
				s->data_cb(PL_DATA_PLAYER_INDEX, &event->player_index, 1, s->user);
			break;
		case CHIAKI_EVENT_MOTION_RESET:
			pthread_mutex_lock(&s->controller_mutex);
			chiaki_orientation_tracker_init(&s->orient_tracker);
			chiaki_accel_new_zero_set_inactive(&s->accel_zero, false);
			pthread_mutex_unlock(&s->controller_mutex);
			if(s->data_cb)
				s->data_cb(PL_DATA_MOTION_RESET, NULL, 0, s->user);
			break;
		case CHIAKI_EVENT_NICKNAME_RECEIVED:
		{
			char name[sizeof(event->server_nickname) + 1];
			memcpy(name, event->server_nickname, sizeof(event->server_nickname));
			name[sizeof(event->server_nickname)] = '\0';
			s->event_cb((int)event->type, 0, name, 0, 0, s->user);
			break;
		}
		default:
			s->event_cb((int)event->type, 0, NULL, 0, 0, s->user);
			break;
	}
}

static bool session_video_cb(uint8_t *buf, size_t buf_size, int32_t frames_lost, bool frame_recovered, void *user)
{
	PLSession *s = user;
	if(!s->video_cb)
		return true;
	return s->video_cb(buf, buf_size, frames_lost, frame_recovered, s->user);
}

static void session_audio_header_cb(ChiakiAudioHeader *header, void *user)
{
	PLSession *s = user;
	if(s->audio_header_cb)
		s->audio_header_cb(header->channels, header->rate, header->frame_size, s->user);
}

static void session_audio_frame_cb(uint8_t *buf, size_t buf_size, void *user)
{
	PLSession *s = user;
	if(s->audio_frame_cb)
		s->audio_frame_cb(buf, buf_size, s->user);
}

static void session_haptics_frame_cb(uint8_t *buf, size_t buf_size, void *user)
{
	PLSession *s = user;
	const size_t frame_bytes = 2 * sizeof(int16_t);
	if(!s->haptics_cb || buf_size < frame_bytes || (buf_size % frame_bytes) != 0)
		return;
	int16_t samples[512];
	size_t count = buf_size / sizeof(int16_t);
	if(count > 512)
		count = 512;
	memcpy(samples, buf, count * sizeof(int16_t));
	s->haptics_cb(samples, count / 2, s->user);
}

PLSession *pl_session_create(const PLSessionConfig *config,
		PLLogCb log_cb, PLEventCb event_cb, PLVideoCb video_cb,
		PLAudioHeaderCb audio_header_cb, PLAudioFrameCb audio_frame_cb,
		PLHapticsCb haptics_cb, PLDataCb data_cb,
		void *user, char *err_out, size_t err_out_size)
{
	if(err_out && err_out_size)
		err_out[0] = '\0';
	if(!config || !config->host || !config->regist_key || !config->morning || !config->account_id)
	{
		if(err_out)
			snprintf(err_out, err_out_size, "Missing console details");
		return NULL;
	}

	PLSession *s = calloc(1, sizeof(PLSession));
	if(!s)
		return NULL;
	s->event_cb = event_cb;
	s->video_cb = video_cb;
	s->audio_header_cb = audio_header_cb;
	s->audio_frame_cb = audio_frame_cb;
	s->haptics_cb = haptics_cb;
	s->data_cb = data_cb;
	s->user = user;
	pthread_mutex_init(&s->controller_mutex, NULL);
	chiaki_orientation_tracker_init(&s->orient_tracker);
	chiaki_accel_new_zero_set_inactive(&s->accel_zero, false);
	s->log_target.cb = log_cb;
	s->log_target.user = user;
	snprintf(s->host, sizeof(s->host), "%s", config->host);
	chiaki_log_init(&s->log, CHIAKI_LOG_ALL & ~CHIAKI_LOG_VERBOSE, log_forward, &s->log_target);
	chiaki_controller_state_set_idle(&s->controller);

	ChiakiConnectInfo info;
	memset(&info, 0, sizeof(info));
	info.ps5 = config->ps5;
	info.host = s->host;
	memcpy(info.regist_key, config->regist_key, sizeof(info.regist_key));
	memcpy(info.morning, config->morning, sizeof(info.morning));
	memcpy(info.psn_account_id, config->account_id, sizeof(info.psn_account_id));

	ChiakiVideoResolutionPreset res = (ChiakiVideoResolutionPreset)config->resolution_preset;
	if(res < CHIAKI_VIDEO_RESOLUTION_PRESET_360p || res > CHIAKI_VIDEO_RESOLUTION_PRESET_1080p)
		res = CHIAKI_VIDEO_RESOLUTION_PRESET_1080p;
	chiaki_connect_video_profile_preset(&info.video_profile, res,
			config->fps == 30 ? CHIAKI_VIDEO_FPS_PRESET_30 : CHIAKI_VIDEO_FPS_PRESET_60);
	if(config->bitrate > 0)
		info.video_profile.bitrate = config->bitrate;
	info.video_profile.codec = (ChiakiCodec)config->codec;
	if(!config->ps5 && info.video_profile.codec != CHIAKI_CODEC_H264)
		info.video_profile.codec = CHIAKI_CODEC_H264; // PS4 only supports H.264

	info.video_profile_auto_downgrade = true;
	info.enable_keyboard = false;
	info.enable_dualsense = config->dualsense;
	info.audio_video_disabled = CHIAKI_NONE_DISABLED;
	info.auto_regist = false;
	info.holepunch_session = NULL;
	info.rudp_sock = NULL;
	info.packet_loss_max = config->packet_loss_max > 0 ? config->packet_loss_max : 0.05;
	info.enable_idr_on_fec_failure = true;

	ChiakiErrorCode err = chiaki_session_init(&s->session, &info, &s->log);
	if(err != CHIAKI_ERR_SUCCESS)
	{
		if(err_out)
			snprintf(err_out, err_out_size, "Session init failed: %s", chiaki_error_string(err));
		pthread_mutex_destroy(&s->controller_mutex);
		free(s);
		return NULL;
	}
	s->session_inited = true;

	chiaki_session_set_event_cb(&s->session, session_event_cb, s);
	chiaki_session_set_video_sample_cb(&s->session, session_video_cb, s);
	ChiakiAudioSink sink;
	memset(&sink, 0, sizeof(sink));
	sink.user = s;
	sink.header_cb = session_audio_header_cb;
	sink.frame_cb = session_audio_frame_cb;
	chiaki_session_set_audio_sink(&s->session, &sink);
	ChiakiAudioSink haptics;
	memset(&haptics, 0, sizeof(haptics));
	haptics.user = s;
	haptics.frame_cb = session_haptics_frame_cb;
	chiaki_session_set_haptics_sink(&s->session, &haptics);
	return s;
}

int pl_session_start(PLSession *s)
{
	if(!s)
		return CHIAKI_ERR_INVALID_DATA;
	ChiakiErrorCode err = chiaki_session_start(&s->session);
	if(err == CHIAKI_ERR_SUCCESS)
		s->started = true;
	return (int)err;
}

void pl_session_stop(PLSession *s)
{
	if(s && s->started)
		chiaki_session_stop(&s->session);
}

void pl_session_free(PLSession *s)
{
	if(!s)
		return;
	if(s->started)
	{
		chiaki_session_stop(&s->session);
		chiaki_session_join(&s->session);
	}
	if(s->session_inited)
		chiaki_session_fini(&s->session);
	pthread_mutex_destroy(&s->controller_mutex);
	free(s);
}

void pl_session_set_controller(PLSession *s, uint32_t buttons, uint8_t l2, uint8_t r2,
		int16_t left_x, int16_t left_y, int16_t right_x, int16_t right_y)
{
	if(!s || !s->started)
		return;
	pthread_mutex_lock(&s->controller_mutex);
	s->controller.buttons = buttons;
	s->controller.l2_state = l2;
	s->controller.r2_state = r2;
	s->controller.left_x = left_x;
	s->controller.left_y = left_y;
	s->controller.right_x = right_x;
	s->controller.right_y = right_y;
	send_controller_locked(s);
	pthread_mutex_unlock(&s->controller_mutex);
}

int pl_session_touch_begin(PLSession *s, uint16_t x, uint16_t y)
{
	if(!s || !s->started)
		return -1;
	pthread_mutex_lock(&s->controller_mutex);
	int id = chiaki_controller_state_start_touch(&s->controller, x, y);
	send_controller_locked(s);
	pthread_mutex_unlock(&s->controller_mutex);
	return id;
}

void pl_session_touch_move(PLSession *s, int touch_id, uint16_t x, uint16_t y)
{
	if(!s || !s->started || touch_id < 0)
		return;
	pthread_mutex_lock(&s->controller_mutex);
	chiaki_controller_state_set_touch_pos(&s->controller, (uint8_t)touch_id, x, y);
	send_controller_locked(s);
	pthread_mutex_unlock(&s->controller_mutex);
}

void pl_session_touch_end(PLSession *s, int touch_id)
{
	if(!s || !s->started || touch_id < 0)
		return;
	pthread_mutex_lock(&s->controller_mutex);
	chiaki_controller_state_stop_touch(&s->controller, (uint8_t)touch_id);
	send_controller_locked(s);
	pthread_mutex_unlock(&s->controller_mutex);
}

void pl_session_set_motion(PLSession *s, bool enabled, float gx, float gy, float gz, float ax, float ay, float az)
{
	if(!s || !s->started)
		return;
	pthread_mutex_lock(&s->controller_mutex);
	if(enabled)
	{
		s->motion_enabled = true;
		s->controller.gyro_x = gx;
		s->controller.gyro_y = gy;
		s->controller.gyro_z = gz;
		s->controller.accel_x = ax;
		s->controller.accel_y = ay;
		s->controller.accel_z = az;
		chiaki_orientation_tracker_update(&s->orient_tracker, gx, gy, gz, ax, ay, az,
				&s->accel_zero, false, (uint32_t)chiaki_time_now_monotonic_us());
		chiaki_orientation_tracker_apply_to_controller_state(&s->orient_tracker, &s->controller);
	}
	else if(s->motion_enabled)
	{
		s->motion_enabled = false;
		s->controller.gyro_x = s->controller.gyro_y = s->controller.gyro_z = 0.0f;
		s->controller.accel_x = 0.0f;
		s->controller.accel_y = 1.0f;
		s->controller.accel_z = 0.0f;
		s->controller.orient_x = 0.0f;
		s->controller.orient_y = 0.0f;
		s->controller.orient_z = 0.0f;
		s->controller.orient_w = 1.0f;
	}
	send_controller_locked(s);
	pthread_mutex_unlock(&s->controller_mutex);
}

int pl_session_goto_bed(PLSession *s)
{
	if(!s || !s->started)
		return CHIAKI_ERR_UNINITIALIZED;
	return (int)chiaki_session_goto_bed(&s->session);
}

void pl_session_set_login_pin(PLSession *s, const char *pin)
{
	if(!s || !pin)
		return;
	chiaki_session_set_login_pin(&s->session, (const uint8_t *)pin, strlen(pin));
}

void pl_session_request_idr(PLSession *s)
{
	if(s && s->started)
		chiaki_session_request_idr(&s->session);
}

// ---------- Misc ----------

int pl_wakeup(const char *host, const uint8_t *regist_key, bool ps5)
{
	if(!host || !regist_key)
		return CHIAKI_ERR_INVALID_DATA;
	// The wake-up credential is the regist key read as a hex string (up to 8 chars, NUL-padded).
	char key[17];
	memset(key, 0, sizeof(key));
	memcpy(key, regist_key, 16);
	key[16] = '\0';
	size_t len = strlen(key);
	if(len == 0 || len > 8)
		return CHIAKI_ERR_INVALID_DATA;
	char *end = NULL;
	uint64_t credential = strtoull(key, &end, 16);
	if(!end || *end != '\0')
		return CHIAKI_ERR_INVALID_DATA;

	ChiakiLog log;
	chiaki_log_init(&log, CHIAKI_LOG_ERROR | CHIAKI_LOG_WARNING, NULL, NULL);
	return (int)chiaki_discovery_wakeup(&log, NULL, host, credential, ps5);
}

const char *pl_error_string(int err)
{
	return chiaki_error_string((ChiakiErrorCode)err);
}
